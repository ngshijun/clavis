import { fail } from '@sveltejs/kit';
import * as z from 'zod';
import { TEACHER_MARKS } from '#lib/items/payload.js';
import { m } from '#lib/paraglide/messages.js';
import { formValues, unexpected } from '#lib/server/forms.js';
import { markPracticeAnswer } from '#lib/server/run.js';
import { readSession } from '#lib/server/staff.js';
import type { Actions, PageServerLoad } from './$types';

/** One finished practice session of a student of the classroom, as the student was shown it marked. */
export const load: PageServerLoad = ({ locals, params }) =>
	readSession(locals.supabase, 'teacher', params);

const markSchema = z.object({
	questionId: z.guid(),
	marks: z.coerce.number().pipe(z.literal(TEACHER_MARKS))
});

export const actions: Actions = {
	/** Marks one answer of the session, or marks it again. */
	mark: async ({ request, locals, params }) => {
		const parsed = markSchema.safeParse(formValues(await request.formData()));
		if (!parsed.success) return fail(400, { message: m.error_unexpected() });

		try {
			await markPracticeAnswer(
				locals.supabase,
				params.sessionId,
				parsed.data.questionId,
				parsed.data.marks
			);
		} catch (cause) {
			return unexpected(cause);
		}
	}
};
