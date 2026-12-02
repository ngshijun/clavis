import { error } from '@sveltejs/kit';
import { stageTrail } from '#lib/navigation.js';
import { getStage } from '#lib/server/practice.js';
import { builderActions } from '#lib/server/stage-builder.js';
import type { Actions, PageServerLoad } from './$types';

/**
 * One stage's questions and the builder.
 *
 * The load does not read the address's query: which question is open is the
 * page's own business, so opening another one fetches nothing.
 */
export const load: PageServerLoad = async ({ locals, params }) => {
	const stage = await getStage(locals.supabase, params.subjectId, params.stageId, 'practice');
	if (!stage) error(404, 'Stage not found');

	return { stage, trail: stageTrail(stage), title: stage.name, wide: true };
};

export const actions: Actions = builderActions('practice');
