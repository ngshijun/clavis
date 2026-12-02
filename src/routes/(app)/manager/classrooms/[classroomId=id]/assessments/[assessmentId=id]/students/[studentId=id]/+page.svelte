<script lang="ts">
	import Sitting from '#lib/components/staff/sitting.svelte';
	import type { PageProps } from './$types';

	let { data }: PageProps = $props();
</script>

<Sitting role="manager" {data} />
