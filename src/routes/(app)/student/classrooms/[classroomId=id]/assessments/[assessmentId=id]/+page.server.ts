import { error, fail } from '@sveltejs/kit';
import { sittingState } from '#lib/items/papers.js';
import { classroomPath } from '#lib/navigation.js';
import { m } from '#lib/paraglide/messages.js';
import { resolvePath } from '#lib/paths.js';
import {
	listOwnAssessments,
	reviewAssessment,
	saveAssessmentAnswers,
	sitAssessment,
	startAssessment,
	submitAssessment
} from '#lib/server/assessments.js';
import { unexpected } from '#lib/server/forms.js';
import { postedAnswers, questionImageBase } from '#lib/server/run.js';
import { signedIn } from '#lib/server/session.js';
import type { Actions, PageServerLoad } from './$types';

/**
 * An assessment a student was given in one of their classrooms, wherever
 * their one sitting of it stands: to start, being sat, handed in and waiting
 * for its results, or read back once they are released. The database hands a
 * student their own assessments, never a right answer, and nothing of how
 * they did until then.
 */
export const load: PageServerLoad = async ({ locals, params }) => {
	const { supabase } = locals;
	const user = signedIn(locals);
	const assessment = (await listOwnAssessments(supabase, [params.classroomId])).find(
		(each) => each.id === params.assessmentId
	);
	if (!assessment) error(404, 'Assessment not found');

	const state = sittingState({ startedAt: assessment.startedAt, submittedAt: assessment.doneAt });
	const [sitting, review] = await Promise.all([
		state === 'sitting' ? sitAssessment(supabase, assessment.id) : null,
		state === 'handed-in' && assessment.released
			? reviewAssessment(supabase, assessment.id, user.id)
			: null
	]);

	return {
		assessment,
		sitting,
		// Only what a student is shown: never the right answers.
		review: review && { run: review.run, answers: review.answers, marked: review.marked },
		imageBase: questionImageBase(supabase),
		back: resolvePath(classroomPath('student', params.classroomId)),
		title: assessment.title,
		// The run's frame holds itself to the width a question reads well at.
		wide: true
	};
};

export const actions: Actions = {
	/** Starts the sitting, and with it the paper's clock. */
	start: async ({ locals, params }) => {
		try {
			await startAssessment(locals.supabase, params.assessmentId);
		} catch (cause) {
			return unexpected(cause);
		}
	},

	/** Keeps the answers given so far. Refused once the sitting takes no more. */
	save: async ({ request, locals, params }) => {
		const answers = await postedAnswers(request);
		if (!answers) return fail(400, { message: m.error_unexpected() });
		try {
			const kept = await saveAssessmentAnswers(locals.supabase, params.assessmentId, answers);
			if (!kept) return fail(409, { message: m.sit_closed() });
		} catch (cause) {
			return unexpected(cause);
		}
	},

	/** Hands the sitting in. How it was marked is not answered: that waits for the results. */
	submit: async ({ request, locals, params }) => {
		const answers = await postedAnswers(request);
		if (!answers) return fail(400, { message: m.error_unexpected() });
		try {
			await submitAssessment(locals.supabase, params.assessmentId, answers);
		} catch (cause) {
			return unexpected(cause);
		}
	}
};
