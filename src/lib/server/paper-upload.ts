import { error, fail, type Actions, type RequestEvent } from '@sveltejs/kit';
import * as z from 'zod';
import { imagePaths } from '#lib/item-images.js';
import {
	checkCandidates,
	newPoints,
	type Candidates,
	type ImportReview
} from '#lib/items/import.js';
import { planPaperImport } from '#lib/items/paper-import.js';
import { MAX_PAPER_QUESTIONS } from '#lib/items/papers.js';
import { paperWorkbook } from '#lib/items/sheets.js';
import { m } from '#lib/paraglide/messages.js';
import { unexpected } from '#lib/server/forms.js';
import { readPicture } from '#lib/server/images.js';
import {
	getPaperOutline,
	importPaperRows,
	listPoolTopics,
	type PaperOutline,
	type PoolTopic
} from '#lib/server/papers.js';
import { discardImportPictures, storeImportPicture } from '#lib/server/practice.js';
import {
	freePictures,
	pictureMarksSchema,
	readStored,
	type StoredStage
} from '#lib/server/stage-import.js';
import { readWorkbook } from '#lib/server/workbook.js';

/**
 * Uploading a workbook as the questions of a platform paper, in the two
 * steps of an import into a stage: the workbook is read and what it would
 * add is shown, then it is added. Every question of the workbook names its
 * topic, so it goes into that topic's pool, and onto the paper.
 *
 * Only an admin reaches the paper's page, and the database lets only an
 * admin add to a pool or to a platform paper.
 */

/** The address of a platform paper's page names its subject and the paper. */
type UploadEvent = RequestEvent<{ subjectId: string; paperId: string }>;

/** How many times an upload is planned before it gives up on pools that keep changing under it. */
const UPLOAD_ATTEMPTS = 3;

/** The paper that is uploaded to, and the topics of its subject with their pools. */
async function target({
	locals,
	params
}: UploadEvent): Promise<{ paper: PaperOutline; topics: PoolTopic[] }> {
	const [paper, topics] = await Promise.all([
		getPaperOutline(locals.supabase, params.paperId),
		listPoolTopics(locals.supabase, params.subjectId)
	]);
	if (!paper || paper.subjectId !== params.subjectId) error(404, 'Paper not found');
	return { paper, topics };
}

/** What each of the pools named holds now. One that is no pool of the subject is not found. */
async function storedIn(
	{ locals, params }: UploadEvent,
	pools: Iterable<string>
): Promise<Map<string, StoredStage>> {
	const read = await Promise.all(
		Array.from(new Set(pools), async (pool) => {
			const stored = await readStored(locals.supabase, params.subjectId, pool, 'pool');
			if (!stored) error(404, 'Pool not found');
			return [pool, stored] as const;
		})
	);
	return new Map(read);
}

/** The pools the questions of a workbook are filed in. */
const poolsOf = (candidates: Candidates) =>
	candidates.questions.flatMap((question) => question.filed?.pool ?? []);

/** Whether a paper that holds `held` questions has room for `more`. */
const fits = (held: string[], more: number) => held.length + more <= MAX_PAPER_QUESTIONS;

export const uploadActions = {
	/**
	 * The first step: reads the workbook and answers with what uploading it
	 * would add to the pools and to the paper, and which rows need fixing
	 * first. Nothing is written. The pictures are the page's part, as in an
	 * import into a stage.
	 */
	review: async (event) => {
		const form = await event.request.formData();
		const file = form.get('file');
		let marks: z.infer<typeof pictureMarksSchema>;
		try {
			marks = pictureMarksSchema.parse(JSON.parse(String(form.get('pictures'))));
		} catch {
			return fail(400, { message: m.error_unexpected() });
		}
		if (!(file instanceof File)) return fail(400, { message: m.error_unexpected() });

		const { paper, topics } = await target(event);
		if (paper.givenOut) return fail(409, { message: m.paper_given_out_note() });
		const read = await readWorkbook(file, new Map(Object.entries(marks)), paperWorkbook(topics));
		if (!read.ok) return fail(400, { message: read.message });

		const stored = await storedIn(event, poolsOf(read.candidates));
		const plan = planPaperImport(read.candidates, stored, paper.held);
		if (!fits(paper.held, plan.order.length)) {
			return fail(400, { message: m.paper_upload_too_many({ max: MAX_PAPER_QUESTIONS }) });
		}
		const review: ImportReview = {
			rows: plan.kept,
			passages: plan.pools.reduce((sum, each) => sum + each.plan.passages.length, 0),
			duplicates: plan.duplicates,
			pooled: plan.pooled,
			newPoints: [
				...new Set(
					plan.pools.flatMap(({ pool, plan: gained }) =>
						newPoints(gained.kept.questions, stored.get(pool)?.learningPoints ?? [])
					)
				)
			],
			problems: read.problems
		};
		return { review };
	},

	/**
	 * Between the two steps: stores one picture of the workbook in the pool
	 * its row is filed in, which the page names, and answers with where.
	 */
	picture: async ({ request, locals, params }) => {
		const form = await request.formData();
		const pool = z.guid().safeParse(form.get('pool'));
		const picture = await readPicture(form.get('file'));
		if (!pool.success || !picture) return fail(400, { message: m.image_invalid() });
		try {
			const topics = await listPoolTopics(locals.supabase, params.subjectId);
			if (!topics.some((topic) => topic.poolId === pool.data)) {
				return fail(400, { message: m.error_unexpected() });
			}
			return { path: await storeImportPicture(locals.supabase, pool.data, picture) };
		} catch (cause) {
			return unexpected(cause);
		}
	},

	/**
	 * The second step: adds the rows the review found ready, which the page
	 * posts back with each picture named by where it was stored. They are
	 * checked again as if never seen, and what they add is worked out again
	 * from the pools and the paper as they are now. Answers with how many
	 * questions the paper gained.
	 *
	 * The database adds them only if every pool is still as it was read, and
	 * all of it is done again from the reading if one is not.
	 */
	import: async (event) => {
		let posted: unknown;
		try {
			posted = JSON.parse(String((await event.request.formData()).get('rows')));
		} catch {
			return fail(400, { message: m.practice_import_stale() });
		}
		// Read once for the pools the rows name, which says where their pictures may be.
		const named = checkCandidates(posted, () => true);
		if (!named || named.questions.some((question) => !question.filed)) {
			return fail(400, { message: m.practice_import_stale() });
		}

		for (let attempt = 0; attempt < UPLOAD_ATTEMPTS; attempt += 1) {
			const { paper, topics } = await target(event);
			if (paper.givenOut) return fail(409, { message: m.paper_given_out_note() });
			const pools = new Set(poolsOf(named));
			if (![...pools].every((pool) => topics.some((topic) => topic.poolId === pool))) {
				return fail(400, { message: m.practice_import_stale() });
			}

			const stored = await storedIn(event, pools);
			const free = Array.from(stored, ([pool, here]) => freePictures(pool, here));
			// The database refuses a row whose picture is stored for another pool than its own.
			const candidates = checkCandidates(posted, (path) => free.some((mine) => mine(path)));
			if (!candidates) return fail(400, { message: m.practice_import_stale() });

			const plan = planPaperImport(candidates, stored, paper.held);
			if (!fits(paper.held, plan.order.length)) {
				return fail(400, { message: m.paper_upload_too_many({ max: MAX_PAPER_QUESTIONS }) });
			}
			try {
				const added = await importPaperRows(
					event.locals.supabase,
					event.params.paperId,
					plan,
					new Map(Array.from(stored, ([pool, here]) => [pool, here.seen])),
					imagePaths(candidates)
				);
				if (added !== null) return { added };
			} catch (cause) {
				console.error(cause);
				return fail(500, { message: m.practice_import_failed() });
			}
		}
		return fail(409, { message: m.practice_import_failed() });
	},

	/**
	 * Removes the pictures stored for an upload that was then not made. The
	 * page names them, and only those in a pool of the subject that no row of
	 * that pool names are removed.
	 */
	discard: async (event) => {
		const paths = (await event.request.formData()).getAll('paths').map(String);
		const topics = await listPoolTopics(event.locals.supabase, event.params.subjectId);
		// A picture's path names its stage: stages/<id>/<file>.
		const pools = topics
			.map((topic) => topic.poolId)
			.filter((pool) => paths.some((path) => path.split('/')[1] === pool));
		const stored = await storedIn(event, pools);
		const free = Array.from(stored, ([pool, here]) => freePictures(pool, here));
		await discardImportPictures(
			event.locals.supabase,
			paths.filter((path) => free.some((mine) => mine(path)))
		);
	}
} satisfies Actions<{ subjectId: string; paperId: string }>;
