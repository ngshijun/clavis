import { fail, redirect } from '@sveltejs/kit';
import * as z from 'zod';
import { classroomPapersPath } from '#lib/navigation.js';
import { m } from '#lib/paraglide/messages.js';
import { resolvePath } from '#lib/paths.js';
import { assignPaperAction } from '#lib/server/assessments.js';
import { formValues, unexpected } from '#lib/server/forms.js';
import { deletePaper, removePaperQuestion, swapPaperQuestion } from '#lib/server/papers.js';
import { readPaper } from '#lib/server/staff.js';
import type { Actions, PageServerLoad } from './$types';

/** One paper the classroom can be given, with its questions and the students to give it to. */
export const load: PageServerLoad = async ({ locals, params, parent }) =>
	readPaper(locals.supabase, (await parent()).classroom, params.paperId);

const questionSchema = z.object({ questionId: z.guid() });

/**
 * The database lets only a teacher of a paper's classroom change it, and
 * nobody once it has been given out, so the actions check what was posted
 * and leave who may post it to the database.
 */
export const actions: Actions = {
	assign: assignPaperAction,

	/** Swaps one question for another of its topic that the paper does not hold. */
	swap: async ({ request, locals, params }) => {
		const parsed = questionSchema.safeParse(formValues(await request.formData()));
		if (!parsed.success) return fail(400, { message: m.error_unexpected() });
		try {
			const change = await swapPaperQuestion(
				locals.supabase,
				params.paperId,
				parsed.data.questionId
			);
			if (change === 'given-out') return fail(409, { message: m.paper_given_out_note() });
			if (change === 'none-left') return fail(409, { message: m.paper_swap_none() });
		} catch (cause) {
			return unexpected(cause);
		}
	},

	/** Takes one question out of the paper. */
	remove: async ({ request, locals, params }) => {
		const parsed = questionSchema.safeParse(formValues(await request.formData()));
		if (!parsed.success) return fail(400, { message: m.error_unexpected() });
		try {
			const removed = await removePaperQuestion(
				locals.supabase,
				params.paperId,
				parsed.data.questionId
			);
			if (!removed) return fail(409, { message: m.paper_given_out_note() });
		} catch (cause) {
			return unexpected(cause);
		}
	},

	delete: async ({ locals, params }) => {
		try {
			const deleted = await deletePaper(locals.supabase, params.paperId);
			if (!deleted) return fail(409, { message: m.paper_given_out_note() });
		} catch (cause) {
			return unexpected(cause);
		}
		redirect(303, resolvePath(classroomPapersPath('teacher', params.classroomId)));
	}
};
