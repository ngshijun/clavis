import { ownPractice } from '#lib/server/run.js';
import { signedIn } from '#lib/server/session.js';
import { classroomRecords } from '#lib/server/statistics.js';
import type { PageServerLoad } from './$types';

/**
 * A student's statistics of one of their classrooms: the one the address
 * names, or their first. With the stages and every time they have finished
 * one there come the records of the classroom's subject, which are figures
 * about the other students and never their sessions. Null for a student in
 * no classroom.
 */
export const load: PageServerLoad = async ({ locals, parent, url }) => {
	const { supabase } = locals;
	const user = signedIn(locals);
	const { classrooms } = await parent();
	const classroom =
		classrooms.find((each) => each.id === url.searchParams.get('classroom')) ?? classrooms.at(0);
	if (!classroom) return { statistics: null };

	const [practice, records] = await Promise.all([
		ownPractice(supabase, classroom.id, user.id),
		classroomRecords(supabase, classroom.id)
	]);
	return { statistics: { classroom, ...practice, records } };
};
