<script lang="ts">
	import StageBuilder from '#lib/components/practice/stage-builder.svelte';
	import { poolPath } from '#lib/navigation.js';
	import { resolvePath } from '#lib/paths.js';
	import type { PageProps } from './$types';

	/** One topic's assessment pool: its questions and the builder. */
	let { data, params }: PageProps = $props();
</script>

<StageBuilder
	stage={data.pool}
	name={data.pool.topic.name}
	here={resolvePath(poolPath(params.subjectId, params.stageId))}
/>
