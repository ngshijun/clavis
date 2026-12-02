import { error, fail, redirect } from '@sveltejs/kit';
import * as z from 'zod';
import { MAX_PAPER_QUESTIONS } from '#lib/items/papers.js';
import { assessmentSubjectPath, assessmentTrail } from '#lib/navigation.js';
import { m } from '#lib/paraglide/messages.js';
import { resolvePath } from '#lib/paths.js';
import { formValues, unexpected } from '#lib/server/forms.js';
import { uploadActions } from '#lib/server/paper-upload.js';
import {
	deletePaper,
	getPaper,
	getPaperSubject,
	getPoolQuestions,
	listPoolTopics,
	paperSchema,
	setPaperQuestions,
	updatePaper
} from '#lib/server/papers.js';
import type { Actions, PageServerLoad } from './$types';

/**
 * One platform paper: its questions in order, and the pool they are picked
 * from or uploaded into. Only an admin reaches the page, and the database lets only an admin
 * change a platform paper, and nobody once it has been given out.
 */
export const load: PageServerLoad = async ({ locals, params }) => {
	const [subject, paper, topics] = await Promise.all([
		getPaperSubject(locals.supabase, params.subjectId),
		getPaper(locals.supabase, params.paperId),
		listPoolTopics(locals.supabase, params.subjectId)
	]);
	if (!subject || !paper || paper.classroomId !== null || paper.subjectId !== subject.id) {
		error(404, 'Paper not found');
	}

	return {
		paper,
		topics,
		pool: await getPoolQuestions(locals.supabase, topics),
		trail: assessmentTrail(subject),
		title: paper.title
	};
};

const questionsSchema = z.object({ ids: z.array(z.guid()).max(MAX_PAPER_QUESTIONS) });

/** Makes the paper's questions the ones posted, in that order. */
async function setQuestions(locals: App.Locals, paperId: string, form: FormData) {
	const parsed = questionsSchema.safeParse({ ids: form.getAll('ids') });
	if (!parsed.success) return fail(400, { message: m.error_unexpected() });
	try {
		const set = await setPaperQuestions(locals.supabase, paperId, parsed.data.ids);
		if (!set) return fail(409, { message: m.paper_given_out_note() });
	} catch (cause) {
		return unexpected(cause);
	}
}

export const actions: Actions = {
	/** A workbook uploaded as the paper's questions: review, picture, import and discard. */
	...uploadActions,

	/** The paper's title and time limit. */
	save: async ({ request, locals, params }) => {
		const parsed = paperSchema.safeParse(formValues(await request.formData()));
		if (!parsed.success) {
			return fail(400, { errors: z.flattenError(parsed.error).fieldErrors });
		}
		try {
			const updated = await updatePaper(locals.supabase, params.paperId, parsed.data);
			if (!updated) return fail(409, { message: m.paper_given_out_note() });
		} catch (cause) {
			return unexpected(cause);
		}
	},

	/** The paper's questions after some were picked or one was taken out. */
	questions: async ({ request, locals, params }) =>
		setQuestions(locals, params.paperId, await request.formData()),

	/** The paper's questions in the order a drag left them in. */
	reorder: async ({ request, locals, params }) =>
		setQuestions(locals, params.paperId, await request.formData()),

	delete: async ({ locals, params }) => {
		try {
			const deleted = await deletePaper(locals.supabase, params.paperId);
			if (!deleted) return fail(409, { message: m.paper_given_out_note() });
		} catch (cause) {
			return unexpected(cause);
		}
		redirect(303, resolvePath(assessmentSubjectPath(params.subjectId)));
	}
};
