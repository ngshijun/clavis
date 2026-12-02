import { ownPractice } from '#lib/server/run.js';
import { signedIn } from '#lib/server/session.js';
import { classroomRecords } from '#lib/server/statistics.js';
import type { PageServerLoad } from './$types';

/**
 * A student's statistics of a classroom: its stages with every time they
 * have finished one here, and the records of the classroom's subject, which
 * are figures about the other students and never their sessions.
 */
export const load: PageServerLoad = async ({ locals, params }) => {
	const { supabase } = locals;
	const [practice, records] = await Promise.all([
		ownPractice(supabase, params.classroomId, signedIn(locals).id),
		classroomRecords(supabase, params.classroomId)
	]);
	return { ...practice, records };
};
