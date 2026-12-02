<script lang="ts">
	import { onMount } from 'svelte';
	import TargetIcon from '@lucide/svelte/icons/target';
	import EmptyState from '#lib/components/app/empty-state.svelte';
	import StatStrip from '#lib/components/app/stat-strip.svelte';
	import StagesTable from '#lib/components/statistics/stages-table.svelte';
	import { startOfWeek } from '#lib/dates.js';
	import { starsHeld, starsSince } from '#lib/items/gains.js';
	import { practisedSince } from '#lib/items/statistics.js';
	import { m } from '#lib/paraglide/messages.js';
	import type { PageProps } from './$types';

	/**
	 * A student's statistics of a classroom: what they hold and what they
	 * have done this week, beside the most stars anyone holds in the classroom
	 * and on the platform, and then every stage with how they have done on it
	 * and how fast.
	 */
	let { data }: PageProps = $props();

	/**
	 * This week is told by the reader's own clock, which the server does not
	 * have: it is worked out once the page is in their browser.
	 */
	let now = $state<Date>();
	onMount(() => {
		now = new Date();
	});

	const stages = $derived(data.topics.flatMap((topic) => topic.stages));
	// A stage that has lost its every question is on no path, and what was earned on it is not counted.
	const attempts = $derived(
		Object.fromEntries(stages.map((stage) => [stage.id, data.attempts[stage.id] ?? []]))
	);
	const week = $derived(now && startOfWeek(now));
</script>

{#if stages.length === 0}
	<EmptyState
		icon={TargetIcon}
		title={m.practice_none_title()}
		description={m.practice_none_description()}
	/>
{:else}
	<StatStrip
		stats={[
			{
				label: m.home_total_stars(),
				value: starsHeld(attempts),
				of: stages.length * 3,
				stars: true
			},
			{
				label: m.statistics_stars_this_week(),
				value: week === undefined ? null : starsSince(attempts, week),
				stars: true
			},
			{
				label: m.statistics_practised_this_week(),
				value: week === undefined ? null : practisedSince(attempts, week)
			},
			{
				label: m.statistics_highest_classroom(),
				value: data.records.mostStars.classroom,
				stars: true
			},
			{
				label: m.statistics_highest_platform(),
				value: data.records.mostStars.platform,
				stars: true
			}
		]}
	/>

	<StagesTable topics={data.topics} {attempts} fastest={data.records.fastest} />
{/if}
