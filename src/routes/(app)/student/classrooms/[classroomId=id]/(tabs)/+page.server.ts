import { listOwnAssessments } from '#lib/server/assessments.js';
import { listOwnAssignments } from '#lib/server/assignments.js';
import { ownPractice } from '#lib/server/run.js';
import { signedIn } from '#lib/server/session.js';
import type { PageServerLoad } from './$types';

/**
 * What the student has been assigned in a classroom, stages to practise and
 * papers to sit, with the stages and every time they have finished each of
 * them here.
 */
export const load: PageServerLoad = async ({ locals, params }) => {
	const user = signedIn(locals);
	const [practice, assignments, assessments] = await Promise.all([
		ownPractice(locals.supabase, params.classroomId, user.id),
		listOwnAssignments(locals.supabase, user.id, [params.classroomId]),
		listOwnAssessments(locals.supabase, [params.classroomId])
	]);
	return { ...practice, assignments, assessments };
};
