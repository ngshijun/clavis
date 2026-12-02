<script lang="ts">
	import Papers from '#lib/components/staff/papers.svelte';
	import type { PageProps } from './$types';

	let { data }: PageProps = $props();
</script>

<Papers role="manager" {data} />
