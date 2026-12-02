import { error } from '@sveltejs/kit';
import { assessmentTrail } from '#lib/navigation.js';
import { getStage } from '#lib/server/practice.js';
import { builderActions } from '#lib/server/stage-builder.js';
import type { Actions, PageServerLoad } from './$types';

/**
 * One topic's pool: its questions and the builder. A pool is built as a
 * practice stage is, and is named by its topic.
 */
export const load: PageServerLoad = async ({ locals, params }) => {
	const pool = await getStage(locals.supabase, params.subjectId, params.stageId, 'pool');
	if (!pool) error(404, 'Pool not found');

	return {
		pool,
		trail: assessmentTrail({ ...pool.subject, grade: pool.grade }),
		title: pool.topic.name,
		wide: true
	};
};

export const actions: Actions = builderActions('pool');
