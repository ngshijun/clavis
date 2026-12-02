import { fail, redirect } from '@sveltejs/kit';
import * as z from 'zod';
import { isMix, MAX_PAPER_QUESTIONS } from '#lib/items/papers.js';
import { classroomPaperPath } from '#lib/navigation.js';
import { m } from '#lib/paraglide/messages.js';
import { resolvePath } from '#lib/paths.js';
import { formValues, unexpected } from '#lib/server/forms.js';
import { generatePaper, paperSchema } from '#lib/server/papers.js';
import { readPapers } from '#lib/server/staff.js';
import type { Actions, PageServerLoad } from './$types';

/** The papers a classroom can be given, with what having another drawn takes. */
export const load: PageServerLoad = async ({ locals, parent }) =>
	readPapers(locals.supabase, (await parent()).classroom);

const share = z.coerce.number().int().min(0).max(100);
const generateSchema = paperSchema.extend({
	topicIds: z.array(z.guid()).min(1),
	count: z.coerce.number().int().min(1).max(MAX_PAPER_QUESTIONS),
	low: share,
	medium: share,
	high: share
});

export const actions: Actions = {
	/**
	 * Has a paper drawn from the pool for the classroom and goes to it. The
	 * database checks the rest: that the caller teaches the classroom and
	 * that the topics are of its subject.
	 */
	generate: async ({ request, locals, params }) => {
		const form = await request.formData();
		const parsed = generateSchema.safeParse({
			...formValues(form),
			topicIds: form.getAll('topicId')
		});
		if (!parsed.success) {
			const { title, durationMinutes } = z.flattenError(parsed.error).fieldErrors;
			// What the dialog's own fields cannot be wrong about is not something to put right in it.
			if (!title && !durationMinutes) return fail(400, { message: m.error_unexpected() });
			return fail(400, { errors: { title, durationMinutes } });
		}
		const { topicIds, count, low, medium, high, ...paper } = parsed.data;
		const mix = { low, medium, high };
		if (!isMix(mix)) return fail(400, { message: m.generate_mix_invalid() });

		let id: string | null;
		try {
			id = await generatePaper(locals.supabase, params.classroomId, {
				...paper,
				topicIds,
				count,
				mix
			});
		} catch (cause) {
			return unexpected(cause);
		}
		if (!id) return fail(409, { message: m.generate_pool_empty() });
		redirect(303, resolvePath(classroomPaperPath('teacher', params.classroomId, id)));
	}
};
