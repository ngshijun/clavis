import { error, fail } from '@sveltejs/kit';
import * as z from 'zod';
import { classroomPracticePath } from '#lib/navigation.js';
import { m } from '#lib/paraglide/messages.js';
import { resolvePath } from '#lib/paths.js';
import { unexpected } from '#lib/server/forms.js';
import {
	findStage,
	postedAnswers,
	questionImageBase,
	servePracticeStage,
	submitPracticeSession
} from '#lib/server/run.js';
import type { Actions, PageServerLoad } from './$types';

/**
 * A stage for a student to practise in one of their classrooms. The database
 * deals it only to a student of the classroom and only a stage of the
 * classroom's subject.
 *
 * Every load deals the stage afresh and starts its clock, so finishing must
 * not load again: the page posts its answers, with the id of the run it was
 * given, and keeps that run. No session is recorded until then.
 */
export const load: PageServerLoad = async ({ locals, params }) => {
	const stage = await findStage(locals.supabase, params.classroomId, params.stageId);
	if (!stage) error(404, 'Stage not found');

	const { run, runId } = await servePracticeStage(locals.supabase, params.classroomId, stage.id);
	if (run.total === 0) error(404, 'Stage not found');

	const practice = resolvePath(classroomPracticePath('student', params.classroomId));
	return {
		run,
		runId,
		imageBase: questionImageBase(locals.supabase),
		practice,
		// A topic has no page of its own: it is a section of the classroom's practice.
		trail: [{ label: stage.topic.name, href: `${practice}#${stage.topic.id}` }],
		title: stage.name,
		// The run's frame holds itself to the width a question reads well at.
		wide: true
	};
};

export const actions: Actions = {
	/** Records the finished run as a practice session and answers with how it was marked. */
	submit: async ({ request, locals, params, url }) => {
		// The run is named in the action's address, beside the answers it posts.
		const runId = z.guid().safeParse(url.searchParams.get('run'));
		const answers = await postedAnswers(request);
		if (!runId.success || !answers) return fail(400, { message: m.error_unexpected() });

		try {
			return {
				marked: await submitPracticeSession(
					locals.supabase,
					params.classroomId,
					params.stageId,
					runId.data,
					answers
				)
			};
		} catch (cause) {
			return unexpected(cause);
		}
	}
};
