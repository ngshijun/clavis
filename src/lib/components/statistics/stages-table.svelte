<script lang="ts">
	import { SvelteSet } from 'svelte/reactivity';
	import ArrowDownIcon from '@lucide/svelte/icons/arrow-down';
	import ArrowUpIcon from '@lucide/svelte/icons/arrow-up';
	import ArrowUpDownIcon from '@lucide/svelte/icons/arrow-up-down';
	import ChevronRightIcon from '@lucide/svelte/icons/chevron-right';
	import Star from '#lib/components/runner/star.svelte';
	import StarsRow from '#lib/components/runner/stars.svelte';
	import { Badge } from '#lib/components/ui/badge/index.js';
	import { Button } from '#lib/components/ui/button/index.js';
	import * as Card from '#lib/components/ui/card/index.js';
	import * as Table from '#lib/components/ui/table/index.js';
	import { markFigure } from '#lib/items/run.js';
	import {
		sortedBy,
		stageFiguresOf,
		timeFigure,
		type StageFigures
	} from '#lib/items/statistics.js';
	import { m } from '#lib/paraglide/messages.js';
	import type { Stage, TopicStages } from '#lib/server/practice.js';
	import type { Attempt } from '#lib/server/run.js';
	import type { Best } from '#lib/server/statistics.js';
	import { cn } from '#lib/utils.js';

	/**
	 * A student's stages in a table, topic by topic: on each, the stars of
	 * their best, how often they have done it, what the latest scored, and
	 * the fastest time, theirs beside the classroom's and the platform's.
	 *
	 * A subject has many stages, so a topic starts closed, as a row that says
	 * what its stages come to, and opens when pressed. Pressing a column's
	 * heading orders the stages inside each topic by it: once from the
	 * smallest, again from the largest, and a third time back to the order
	 * they are met in. The topics keep their own order.
	 */
	let {
		topics,
		attempts,
		fastest
	}: {
		topics: TopicStages[];
		/** The student's finished sessions, by the stage's id, the latest first. */
		attempts: Record<string, Attempt[]>;
		/** The fastest time on each stage among the others, by the stage's id. */
		fastest: Record<string, Best>;
	} = $props();

	interface Row {
		stage: Stage;
		/** The stage's place in its topic, from 1. */
		number: number;
		figures: StageFigures;
		others: Best | undefined;
	}

	/** What each column orders the stages by. */
	const columns = {
		stars: (row: Row) => row.figures.stars,
		attempts: (row: Row) => row.figures.attempts,
		// By the share of the marks, since two stages need not have as many.
		latest: (row: Row) => row.figures.latest && row.figures.latest.marks / row.figures.latest.total,
		own: (row: Row) => row.figures.fastest,
		classroom: (row: Row) => row.others?.classroom ?? null,
		platform: (row: Row) => row.others?.platform ?? null
	};
	type Column = keyof typeof columns;

	let sort = $state<{ column: Column; descending: boolean }>();

	function sortBy(column: Column) {
		if (sort?.column !== column) sort = { column, descending: false };
		else sort = sort.descending ? undefined : { column, descending: true };
	}

	/** The topics that are open, by their id. */
	const open = new SvelteSet<string>();

	function toggle(topicId: string) {
		if (!open.delete(topicId)) open.add(topicId);
	}

	const groups = $derived(
		topics.map((topic) => {
			const rows = topic.stages.map((stage, index): Row => ({
				stage,
				number: index + 1,
				figures: stageFiguresOf(attempts[stage.id] ?? []),
				others: fastest[stage.id]
			}));
			return {
				topic,
				rows: sort ? sortedBy(rows, columns[sort.column], sort.descending) : rows,
				stars: rows.reduce((sum, row) => sum + (row.figures.stars ?? 0), 0),
				attempts: rows.reduce((sum, row) => sum + (row.figures.attempts ?? 0), 0)
			};
		})
	);
</script>

{#snippet none()}
	<span class="text-muted-foreground">—</span>
{/snippet}

{#snippet time(seconds: number | null | undefined)}
	{#if seconds == null}{@render none()}{:else}{timeFigure(seconds)}{/if}
{/snippet}

{#snippet heading(column: Column, label: string, start = false)}
	{@const sorted = sort?.column === column ? sort : undefined}
	<Table.Head
		scope="col"
		class={start ? undefined : 'text-end'}
		aria-sort={sorted ? (sorted.descending ? 'descending' : 'ascending') : 'none'}
	>
		<!-- Pulled out by its own padding, so its words stand in line with the figures under them. -->
		<Button
			variant="ghost"
			size="sm"
			class={start ? '-ms-3' : '-me-2'}
			onclick={() => sortBy(column)}
		>
			{label}
			{#if !sorted}
				<ArrowUpDownIcon data-icon="inline-end" class="text-muted-foreground" />
			{:else if sorted.descending}
				<ArrowDownIcon data-icon="inline-end" />
			{:else}
				<ArrowUpIcon data-icon="inline-end" />
			{/if}
		</Button>
	</Table.Head>
{/snippet}

<!-- A 22px card with an 8px inset, as a list's card is. -->
<Card.Root class="gap-1 rounded-3xl p-2">
	<Table.Root>
		<Table.Header>
			<Table.Row class="border-b-0! hover:bg-transparent">
				<Table.Head colspan={4} class="h-auto" />
				<Table.Head colspan={3} scope="colgroup" class="h-auto pt-2 pb-0 text-center">
					<span class="block border-b pb-1.5 text-muted-foreground">{m.statistics_fastest()}</span>
				</Table.Head>
			</Table.Row>
			<Table.Row class="hover:bg-transparent">
				<Table.Head scope="col">{m.assignment_stage_label()}</Table.Head>
				{@render heading('stars', m.progress_stat_stars(), true)}
				{@render heading('attempts', m.statistics_attempts())}
				{@render heading('latest', m.statistics_latest())}
				{@render heading('own', m.statistics_you())}
				{@render heading('classroom', m.dashboard_classroom_label())}
				{@render heading('platform', m.statistics_platform())}
			</Table.Row>
		</Table.Header>
		<Table.Body>
			{#each groups as { topic, rows, stars, attempts: done } (topic.id)}
				{@const expanded = open.has(topic.id)}
				<!-- The whole row opens the topic; the button in it is what the keyboard and a screen reader meet. -->
				<Table.Row class="cursor-pointer" onclick={() => toggle(topic.id)}>
					<Table.Cell class="whitespace-normal">
						<button
							type="button"
							aria-expanded={expanded}
							class="flex min-w-48 items-center gap-3 rounded-sm text-start font-semibold outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50"
						>
							<ChevronRightIcon
								class={cn(
									'size-4 shrink-0 text-muted-foreground transition-transform motion-reduce:transition-none',
									expanded && 'rotate-90'
								)}
								aria-hidden="true"
							/>
							{topic.name}
						</button>
					</Table.Cell>
					<Table.Cell>
						<span class="inline-flex items-center gap-1 tabular-nums">
							<span class="font-semibold">{stars}</span>
							<Star earned class="size-4" />
							<span class="text-muted-foreground">{m.count_of({ count: rows.length * 3 })}</span>
						</span>
					</Table.Cell>
					<Table.Cell class="text-end tabular-nums">
						{#if done > 0}{done}{:else}{@render none()}{/if}
					</Table.Cell>
					<Table.Cell colspan={4} />
				</Table.Row>
				{#if expanded}
					{#each rows as { stage, number, figures, others } (stage.id)}
						<Table.Row>
							<!-- In by the chevron and the space after it, so a stage stands under its topic's name. -->
							<Table.Cell class="whitespace-normal">
								<span class="flex min-w-48 items-center gap-3 ps-7">
									<span
										class="flex size-7 shrink-0 items-center justify-center rounded-full bg-accent text-xs font-bold text-accent-foreground tabular-nums"
									>
										{number}
									</span>
									<span class="font-medium">{stage.name}</span>
								</span>
							</Table.Cell>
							<Table.Cell>
								<StarsRow count={figures.stars ?? 0} class="align-middle [&_svg]:size-5" />
							</Table.Cell>
							<Table.Cell class="text-end tabular-nums">
								{#if figures.attempts}{figures.attempts}{:else}{@render none()}{/if}
							</Table.Cell>
							<Table.Cell class="text-end font-semibold tabular-nums">
								{#if figures.latest}
									{markFigure(figures.latest.marks)}/{figures.latest.total}
								{:else}
									{@render none()}
								{/if}
							</Table.Cell>
							<Table.Cell class="text-end tabular-nums">
								<!-- Their own time is the classroom's fastest: it stands on gold, as a star does. -->
								{#if figures.fastest !== null && figures.fastest === others?.classroom}
									<Badge class="-me-2 bg-star/30 text-sm font-semibold text-foreground">
										{timeFigure(figures.fastest)}
										<span class="sr-only">{m.statistics_classroom_fastest()}</span>
									</Badge>
								{:else}
									{@render time(figures.fastest)}
								{/if}
							</Table.Cell>
							<Table.Cell class="text-end tabular-nums"
								>{@render time(others?.classroom)}</Table.Cell
							>
							<Table.Cell class="text-end tabular-nums">{@render time(others?.platform)}</Table.Cell
							>
						</Table.Row>
					{/each}
				{/if}
			{/each}
		</Table.Body>
	</Table.Root>
</Card.Root>
