import { error, fail, redirect } from '@sveltejs/kit';
import * as z from 'zod';
import { assessmentsGradeHref, platformPaperPath } from '#lib/navigation.js';
import { resolvePath } from '#lib/paths.js';
import { formValues, unexpected } from '#lib/server/forms.js';
import {
	createPaper,
	getPaperSubject,
	listPoolTopics,
	listSubjectPapers,
	paperSchema
} from '#lib/server/papers.js';
import type { Actions, PageServerLoad } from './$types';

/**
 * One subject's assessments: its platform papers, and its pool topic by
 * topic. Only an admin reaches the page, and the database lets only an admin
 * make a platform paper.
 */
export const load: PageServerLoad = async ({ locals, params }) => {
	const [subject, papers, topics] = await Promise.all([
		getPaperSubject(locals.supabase, params.subjectId),
		listSubjectPapers(locals.supabase, params.subjectId),
		listPoolTopics(locals.supabase, params.subjectId)
	]);
	if (!subject) error(404, 'Subject not found');

	return {
		papers,
		topics,
		// The grade level is a crumb of its own, and leads back to the subjects it was chosen from.
		trail: [{ label: subject.grade.name, href: assessmentsGradeHref(subject.grade.id) }],
		title: subject.name
	};
};

export const actions: Actions = {
	/** Makes an empty paper and goes to it, where its questions are picked. */
	save: async ({ request, locals, params }) => {
		const parsed = paperSchema.safeParse(formValues(await request.formData()));
		if (!parsed.success) {
			return fail(400, { errors: z.flattenError(parsed.error).fieldErrors });
		}

		let id: string;
		try {
			id = await createPaper(locals.supabase, { subjectId: params.subjectId, ...parsed.data });
		} catch (cause) {
			return unexpected(cause);
		}
		redirect(303, resolvePath(platformPaperPath(params.subjectId, id)));
	}
};
