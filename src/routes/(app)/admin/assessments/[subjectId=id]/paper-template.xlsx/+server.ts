import { paperWorkbook } from '#lib/items/sheets.js';
import { listPoolTopics } from '#lib/server/papers.js';
import { writeTemplate } from '#lib/server/workbook.js';
import type { RequestHandler } from './$types';

/**
 * The empty workbook the upload of a paper starts from: the import's, with a
 * Topic and Marks on every question. It is written for the subject, whose
 * topics a Topic cell is picked from. Like the pages around it, only an admin
 * reaches it: the role guard goes by the route.
 */
export const GET: RequestHandler = async ({ locals, params }) => {
	const topics = await listPoolTopics(locals.supabase, params.subjectId);
	const workbook = await writeTemplate(paperWorkbook(topics));
	return new Response(new Uint8Array(workbook), {
		headers: {
			'content-type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
			'content-disposition': 'attachment; filename="clavis-paper-upload.xlsx"',
			// The topics are the subject's as they are now.
			'cache-control': 'no-store'
		}
	});
};
