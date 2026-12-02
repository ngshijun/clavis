import { readPaper } from '#lib/server/staff.js';
import type { PageServerLoad } from './$types';

/** One paper a classroom can be given, for a manager to read. */
export const load: PageServerLoad = async ({ locals, params, parent }) =>
	readPaper(locals.supabase, (await parent()).classroom, params.paperId);
