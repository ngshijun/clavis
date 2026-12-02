import { fail } from '@sveltejs/kit';
import * as z from 'zod';
import { MAX_MARKS } from '#lib/items/limits.js';
import { m } from '#lib/paraglide/messages.js';
import { markAssessmentAnswer } from '#lib/server/assessments.js';
import { formValues, unexpected } from '#lib/server/forms.js';
import { readSitting } from '#lib/server/staff.js';
import type { Actions, PageServerLoad } from './$types';

/** One student's sitting of an assessment, handed in, to read and to mark. */
export const load: PageServerLoad = ({ locals, params }) =>
	readSitting(locals.supabase, 'teacher', params);

const markSchema = z.object({
	questionId: z.guid(),
	// Any half mark; the database holds it to what the question is worth.
	marks: z.coerce.number().min(0).max(MAX_MARKS).multipleOf(0.5)
});

export const actions: Actions = {
	/** Marks one answer of the sitting, or marks it again. */
	mark: async ({ request, locals, params }) => {
		const parsed = markSchema.safeParse(formValues(await request.formData()));
		if (!parsed.success) return fail(400, { message: m.error_unexpected() });

		try {
			await markAssessmentAnswer(
				locals.supabase,
				{ ...params, questionId: parsed.data.questionId },
				parsed.data.marks
			);
		} catch (cause) {
			return unexpected(cause);
		}
	}
};
