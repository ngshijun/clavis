<script lang="ts">
	import StageBuilder from '#lib/components/practice/stage-builder.svelte';
	import { practiceStagePath } from '#lib/navigation.js';
	import { resolvePath } from '#lib/paths.js';
	import type { PageProps } from './$types';

	/** One practice stage: its questions and the builder. */
	let { data, params }: PageProps = $props();
</script>

<StageBuilder
	stage={data.stage}
	name={data.stage.name}
	here={resolvePath(practiceStagePath(params.subjectId, params.stageId))}
/>
