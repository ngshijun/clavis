<script lang="ts">
	import Assessment from '#lib/components/staff/assessment.svelte';
	import type { PageProps } from './$types';

	let { data }: PageProps = $props();
</script>

<Assessment role="teacher" {data} />
