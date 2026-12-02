<script lang="ts">
	import Paper from '#lib/components/staff/paper.svelte';
	import type { PageProps } from './$types';

	let { data }: PageProps = $props();
</script>

<Paper role="manager" {data} />
