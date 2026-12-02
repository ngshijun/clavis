import { readAssessment } from '#lib/server/staff.js';
import type { PageServerLoad } from './$types';

/** One assessment of a classroom, for a manager to read. */
export const load: PageServerLoad = ({ locals, params }) =>
	readAssessment(locals.supabase, params.classroomId, params.assessmentId);
