import * as z from 'zod';
import { imagePaths } from '#lib/item-images.js';
import { MAX_LEARNING_POINT_NAME_CHARS } from '#lib/learning-points.js';
import { m } from '#lib/paraglide/messages.js';
import { passageKey, validatePassage } from '#lib/passage.js';
import { MAX_ENTRIES, MAX_IMAGE_PATH_CHARS, MAX_MARKS, MAX_PASSAGE_TITLE_CHARS } from './limits.js';
import { DIFFICULTIES, type Difficulty, type ItemPayload } from './payload.js';
import { contentKey } from './same.js';
import { validateItem } from './schema.js';

/**
 * An import, between the workbook and the database. The rows read off a
 * workbook are candidates; a plan says what importing them into one stage
 * would add. The review shows a plan, and the import makes its own plan from
 * the candidates the page posts back, so nothing the page says is taken on
 * trust: not an id, not a count.
 */

/** The largest file that is picked, with the pictures in it. */
export const MAX_PICKED_BYTES = 100 * 1024 * 1024;
/** The largest workbook that is read, once its pictures are taken out of it. */
export const MAX_WORKBOOK_BYTES = 2 * 1024 * 1024;
/** The most question rows one workbook may hold. */
export const MAX_IMPORT_QUESTIONS = 500;

type Sized = { name: string; size: number };

/** Why a file that was picked is not opened at all, or null for one that may be. */
export function pickedRefusal(file: Sized): string | null {
	if (!file.name.toLowerCase().endsWith('.xlsx')) return m.practice_import_not_xlsx();
	if (file.size > MAX_PICKED_BYTES) return m.practice_import_file_too_large();
	return null;
}

/**
 * Why a workbook is not read at all, or null for one that may be. It is asked
 * of the workbook without its pictures, which is what is sent to be read. The
 * page asks before it uploads, so a large one is refused in these words
 * rather than by the host's own limit; the server asks again.
 */
export function fileRefusal(file: Sized): string | null {
	if (!file.name.toLowerCase().endsWith('.xlsx')) return m.practice_import_not_xlsx();
	if (file.size > MAX_WORKBOOK_BYTES) return m.practice_import_too_large();
	return null;
}

/**
 * A passage of a workbook, known to its questions by its title. Its picture,
 * like a question's, is named `upload:<fingerprint>` in a review and by where
 * it is stored in what the page posts back to import.
 */
export interface CandidatePassage {
	title: string;
	body: string;
	image_path: string | null;
}

/** A question of a workbook, complete and tidied. */
export interface CandidateQuestion {
	payload: ItemPayload;
	difficulty: Difficulty;
	/** The title of the passage it joins, as `titleKey` has it; null for one that stands alone. */
	passage: string | null;
	/**
	 * The names of the learning points it is filed under, in small letters as
	 * they are stored. One the stage's topic does not have yet is made when
	 * the question is imported.
	 */
	learningPoints: string[];
	/**
	 * In a paper's workbook, where every question names its topic and its
	 * marks: the id of the pool the question is filed in, and what it is worth.
	 */
	filed?: { pool: string; marks: number };
}

export interface Candidates {
	passages: CandidatePassage[];
	/** In the order they join the stage: sheet by sheet, row by row. */
	questions: CandidateQuestion[];
}

/** A row of a workbook that is left out until it is put right. */
export interface ImportProblem {
	/** The name of the sheet, as on its tab. */
	sheet: string;
	/** The number the spreadsheet shows beside the row. */
	row: number;
	/** What to put right, in the reader's language. */
	reason: string;
}

/** What the page is shown before anything is written. */
export interface ImportReview {
	/** The rows that are ready. The page posts them back, as they are, to import them. */
	rows: Candidates;
	/** How many passages the import makes. */
	passages: number;
	/** How many rows are left out because the stage already asks the same. */
	duplicates: number;
	/** Of a paper's workbook: how many of the ready rows the pool already holds, which the paper takes as they are. */
	pooled?: number;
	/** The learning points the rows name that the stage's topic does not have yet, by name. */
	newPoints: string[];
	problems: ImportProblem[];
}

/**
 * A passage's title as it is compared: what a question's Passage cell holds is
 * the title on the Passages sheet whatever its capitals and the spaces around it.
 */
export function titleKey(title: string): string {
	return title.trim().toLowerCase();
}

/** What a stage holds already, as far as an import looks at it. */
export interface Stored {
	questions: ItemPayload[];
	passages: { id: string; title: string; body: string; image_path: string | null }[];
}

/** Where a planned question goes: under a passage the import makes, under a stored one, or on its own. */
export type PlannedPlace = { created: number } | { stored: string } | null;

export interface ImportPlan {
	/** The passages to make, in the order they join the stage. */
	passages: { title: string; body: string; image_path: string | null }[];
	/** The questions to add. `created` is a place in `passages`, `stored` a passage's id. */
	questions: {
		payload: ItemPayload;
		difficulty: Difficulty;
		place: PlannedPlace;
		learningPoints: string[];
		/** What it is worth, where the workbook says. */
		marks?: number;
	}[];
	/** How many candidates are left out because the stage, or an earlier row, asks the same. */
	duplicates: number;
	/** The candidates the plan is made of, as they were given, to be posted back for the import. */
	kept: Candidates;
}

/**
 * What importing `candidates` into a stage adds. A question the stage already
 * holds is left out, and so is the repeat of an earlier row. A passage is made
 * only if a question that is added joins it, and a passage that reads the same
 * as a stored one is not made again: its questions go under the stored one,
 * which is what lets a file be fixed and imported a second time. A picture
 * that only a row left out names is named by nothing in the plan.
 */
export function planImport(candidates: Candidates, stored: Stored): ImportPlan {
	const seen = new Set(stored.questions.map(contentKey));
	const fresh = candidates.questions.filter((question) => {
		const key = contentKey(question.payload);
		if (seen.has(key)) return false;
		seen.add(key);
		return true;
	});

	const joined = candidates.passages.filter((passage) =>
		fresh.some((question) => question.passage === titleKey(passage.title))
	);
	const passages: ImportPlan['passages'] = [];
	const places = new Map<string, PlannedPlace>();
	for (const passage of joined) {
		const key = passageKey(passage);
		const match = stored.passages.find((each) => passageKey(each) === key);
		if (match) {
			places.set(titleKey(passage.title), { stored: match.id });
		} else {
			places.set(titleKey(passage.title), { created: passages.length });
			passages.push({ title: passage.title, body: passage.body, image_path: passage.image_path });
		}
	}

	return {
		passages,
		questions: fresh.map(({ payload, difficulty, passage, learningPoints, filed }) => {
			const place = passage === null ? null : places.get(passage);
			if (place === undefined) throw new Error(`No passage of the import has the title ${passage}`);
			return { payload, difficulty, place, learningPoints, ...(filed && { marks: filed.marks }) };
		}),
		duplicates: candidates.questions.length - fresh.length,
		kept: { passages: joined, questions: fresh }
	};
}

/**
 * The learning points `questions` are filed under that are none of the
 * `offered` names, in the order the questions first name them.
 */
export function newPoints(questions: CandidateQuestion[], offered: string[]): string[] {
	const named = new Set(questions.flatMap((question) => question.learningPoints));
	return [...named].filter((name) => !offered.includes(name));
}

const postedSchema = z.object({
	passages: z
		.array(
			z.object({
				title: z.string(),
				body: z.string(),
				image_path: z.string().max(MAX_IMAGE_PATH_CHARS).nullable()
			})
		)
		.max(MAX_IMPORT_QUESTIONS),
	questions: z
		.array(
			z.object({
				payload: z.unknown(),
				difficulty: z.enum(DIFFICULTIES),
				passage: z.string().max(MAX_PASSAGE_TITLE_CHARS).nullable(),
				learningPoints: z
					.array(z.string().trim().toLowerCase().min(1).max(MAX_LEARNING_POINT_NAME_CHARS))
					.max(MAX_ENTRIES),
				filed: z.object({ pool: z.guid(), marks: z.int().min(1).max(MAX_MARKS) }).optional()
			})
		)
		.max(MAX_IMPORT_QUESTIONS)
});

/**
 * The candidates a page posted back, checked as if they had never been seen:
 * every question and passage is complete, every picture one names is `free`
 * to be a new row's and is named by that row alone, no two passages share a
 * title and every question's passage is among them. Null for anything else,
 * which a review of ours cannot have produced. A learning point is named, so
 * one the stage's topic does not have is not refused: the review showed it
 * as new.
 */
export function checkCandidates(
	posted: unknown,
	free: (path: string) => boolean
): Candidates | null {
	const parsed = postedSchema.safeParse(posted);
	if (!parsed.success) return null;

	// A stored picture belongs to one row, so a row may name only pictures no row before it has.
	const claimed = new Set<string>();
	const own = (row: unknown) => {
		const paths = imagePaths(row);
		if (!paths.every((path) => free(path) && !claimed.has(path))) return false;
		for (const path of paths) claimed.add(path);
		return true;
	};

	const passages: CandidatePassage[] = [];
	const known = (title: string) => passages.some((each) => titleKey(each.title) === title);
	for (const passage of parsed.data.passages) {
		const checked = validatePassage(passage);
		if (!checked.ok || !own(checked.content)) return null;
		if (known(titleKey(checked.content.title))) return null;
		passages.push(checked.content);
	}

	const questions: CandidateQuestion[] = [];
	for (const question of parsed.data.questions) {
		const checked = validateItem(question.payload);
		const passage = question.passage === null ? null : titleKey(question.passage);
		if (!checked.ok || !own(checked.payload)) return null;
		if (passage !== null && !known(passage)) return null;
		questions.push({
			payload: checked.payload,
			difficulty: question.difficulty,
			passage,
			learningPoints: [...new Set(question.learningPoints)],
			...(question.filed && { filed: question.filed })
		});
	}
	return { passages, questions };
}
