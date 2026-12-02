<script lang="ts">
	import { onMount } from 'svelte';
	import { goto } from '$app/navigation';
	import SchoolIcon from '@lucide/svelte/icons/school';
	import TargetIcon from '@lucide/svelte/icons/target';
	import EmptyState from '#lib/components/app/empty-state.svelte';
	import PageToolbar from '#lib/components/app/page-toolbar.svelte';
	import StatStrip from '#lib/components/app/stat-strip.svelte';
	import StagesTable from '#lib/components/statistics/stages-table.svelte';
	import * as Select from '#lib/components/ui/select/index.js';
	import { startOfWeek } from '#lib/dates.js';
	import { starsHeld, starsSince } from '#lib/items/gains.js';
	import { practisedSince } from '#lib/items/statistics.js';
	import { statisticsHref } from '#lib/navigation.js';
	import { m } from '#lib/paraglide/messages.js';
	import type { PageProps } from './$types';

	/**
	 * A student's statistics of one classroom at a time: what they hold and
	 * what they have done this week, beside the most stars anyone holds in the
	 * classroom and on the platform, and then every stage with how they have
	 * done on it and how fast.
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

	const statistics = $derived(data.statistics);
	const stages = $derived(statistics?.topics.flatMap((topic) => topic.stages) ?? []);
	// A stage that has lost its every question is on no path, and what was earned on it is not counted.
	const attempts = $derived(
		Object.fromEntries(stages.map((stage) => [stage.id, statistics?.attempts[stage.id] ?? []]))
	);
	const week = $derived(now && startOfWeek(now));
</script>

{#if !statistics}
	<EmptyState
		icon={SchoolIcon}
		title={m.classrooms_empty_title()}
		description={m.picker_empty_student()}
	/>
{:else}
	{#if data.classrooms.length > 1}
		<PageToolbar>
			<Select.Root
				type="single"
				bind:value={
					() => statistics.classroom.id, (id) => goto(statisticsHref(id), { reset: false })
				}
			>
				<Select.Trigger class="me-auto" aria-label={m.dashboard_classroom_label()}>
					{statistics.classroom.name}
				</Select.Trigger>
				<Select.Content>
					<Select.Group>
						{#each data.classrooms as classroom (classroom.id)}
							<Select.Item value={classroom.id} label={classroom.name} />
						{/each}
					</Select.Group>
				</Select.Content>
			</Select.Root>
		</PageToolbar>
	{/if}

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
					value: statistics.records.mostStars.classroom,
					stars: true
				},
				{
					label: m.statistics_highest_platform(),
					value: statistics.records.mostStars.platform,
					stars: true
				}
			]}
		/>

		<StagesTable topics={statistics.topics} {attempts} fastest={statistics.records.fastest} />
	{/if}
{/if}
