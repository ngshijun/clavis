import { readSitting } from '#lib/server/staff.js';
import type { PageServerLoad } from './$types';

/** One student's sitting of an assessment, for a manager to read. */
export const load: PageServerLoad = ({ locals, params }) =>
	readSitting(locals.supabase, 'manager', params);
