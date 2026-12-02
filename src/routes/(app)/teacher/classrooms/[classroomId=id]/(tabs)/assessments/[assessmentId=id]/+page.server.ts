import { fail, redirect } from '@sveltejs/kit';
import { classroomPath } from '#lib/navigation.js';
import { m } from '#lib/paraglide/messages.js';
import { resolvePath } from '#lib/paths.js';
import { deleteAssessment, releaseAssessment } from '#lib/server/assessments.js';
import { unexpected } from '#lib/server/forms.js';
import { readAssessment } from '#lib/server/staff.js';
import type { Actions, PageServerLoad } from './$types';

/** One assessment of a classroom, with every student it was given to. */
export const load: PageServerLoad = ({ locals, params }) =>
	readAssessment(locals.supabase, params.classroomId, params.assessmentId);

export const actions: Actions = {
	/** Releases the results: from then on its students read how they did. */
	release: async ({ locals, params }) => {
		try {
			await releaseAssessment(locals.supabase, params.assessmentId);
		} catch (cause) {
			return unexpected(cause);
		}
	},

	/** Deletes the assessment, and with it every sitting of it and their marks. */
	delete: async ({ locals, params }) => {
		try {
			const deleted = await deleteAssessment(
				locals.supabase,
				params.classroomId,
				params.assessmentId
			);
			if (!deleted) return fail(404, { message: m.error_unexpected() });
		} catch (cause) {
			return unexpected(cause);
		}
		redirect(303, resolvePath(classroomPath('teacher', params.classroomId)));
	}
};
