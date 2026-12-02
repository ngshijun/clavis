import { readPapers } from '#lib/server/staff.js';
import type { PageServerLoad } from './$types';

/** The papers a classroom can be given, for a manager to read. */
export const load: PageServerLoad = async ({ locals, parent }) =>
	readPapers(locals.supabase, (await parent()).classroom);
