<script lang="ts">
	import { enhance } from '$app/forms';
	import ClockIcon from '@lucide/svelte/icons/clock';
	import FileTextIcon from '@lucide/svelte/icons/file-text';
	import BackButton from '#lib/components/app/back-button.svelte';
	import Day from '#lib/components/app/day.svelte';
	import EmptyState from '#lib/components/app/empty-state.svelte';
	import DueBadge from '#lib/components/assignments/due-badge.svelte';
	import { settle } from '#lib/components/rows/feedback.js';
	import { setRunner } from '#lib/components/runner/context.js';
	import Review from '#lib/components/runner/review.svelte';
	import Sit from '#lib/components/runner/sit.svelte';
	import * as AlertDialog from '#lib/components/ui/alert-dialog/index.js';
	import { Button } from '#lib/components/ui/button/index.js';
	import * as Card from '#lib/components/ui/card/index.js';
	import { Spinner } from '#lib/components/ui/spinner/index.js';
	import { m } from '#lib/paraglide/messages.js';
	import type { PageProps } from './$types';

	/**
	 * An assessment as its student meets it. Before it is started the page
	 * says what the paper holds and how long it allows, and that it is sat
	 * once; started, the page is the paper and its clock; handed in, it waits
	 * for the teacher to release the results, and then shows how each
	 * question was marked, with its tip and never its right answer.
	 */
	let { data }: PageProps = $props();

	const assessment = $derived(data.assessment);
	setRunner({ imageUrl: (path) => (path ? data.imageBase + path : undefined) });

	let confirming = $state(false);
	let starting = $state(false);
</script>

{#if data.sitting}
	<Sit
		run={data.sitting.run}
		kept={data.sitting.answers}
		millisecondsLeft={data.sitting.millisecondsLeft}
		imageBase={data.imageBase}
	/>
{:else if data.review}
	<Review paper run={data.review.run} answers={data.review.answers} marked={data.review.marked}>
		{#snippet lead()}
			{#if assessment.doneAt}
				<Card.Root class="p-4">
					<Day
						at={assessment.doneAt}
						time
						say={(day) => m.assessment_handed_in_on({ day })}
						class="px-2 font-semibold"
					/>
				</Card.Root>
			{/if}
		{/snippet}
		{#snippet actions()}
			<BackButton size="lg" href={data.back} label={m.sit_back()} />
		{/snippet}
	</Review>
{:else if assessment.doneAt}
	<EmptyState
		icon={ClockIcon}
		title={m.sit_handed_in_title()}
		description={m.sit_handed_in_description()}
	>
		<Button size="lg" href={data.back}>{m.sit_back()}</Button>
	</EmptyState>
{:else}
	<!-- Held to the width a notice reads well at, in the middle of the page. -->
	<Card.Root class="mx-auto w-full max-w-lg gap-5 rounded-3xl p-6">
		<div class="flex items-start gap-3">
			<span
				class="flex size-11 shrink-0 items-center justify-center rounded-full bg-accent text-accent-foreground"
			>
				<FileTextIcon class="size-5.5" aria-hidden="true" />
			</span>
			<div class="grid min-w-0 gap-1">
				<h2 class="text-xl leading-snug font-semibold wrap-break-word">{assessment.title}</h2>
				<p class="text-muted-foreground">
					{m.count_questions({ count: assessment.questionCount })} ·
					{m.count_marks({ count: assessment.marks })} ·
					{m.count_minutes({ count: assessment.durationMinutes })}
				</p>
			</div>
		</div>
		{#if assessment.dueAt}
			<span><DueBadge dueAt={assessment.dueAt} /></span>
		{/if}
		<ul class="flex list-disc flex-col gap-1.5 ps-5 text-lg">
			<li>{m.sit_rule_clock({ count: assessment.durationMinutes })}</li>
			<li>{m.sit_rule_once()}</li>
			<li>{m.sit_rule_results()}</li>
		</ul>
		<div class="flex justify-end gap-2">
			<Button size="lg" variant="outline" href={data.back}>{m.action_back()}</Button>
			<Button size="lg" onclick={() => (confirming = true)}>{m.sit_start()}</Button>
		</div>
	</Card.Root>

	<AlertDialog.Root bind:open={confirming}>
		<AlertDialog.Content>
			<AlertDialog.Header>
				<AlertDialog.Title>{m.sit_start_title()}</AlertDialog.Title>
				<AlertDialog.Description>
					{m.sit_start_description({ count: assessment.durationMinutes })}
				</AlertDialog.Description>
			</AlertDialog.Header>
			<form
				method="POST"
				action="?/start"
				use:enhance={() => {
					starting = true;
					return async ({ result }) => {
						try {
							// Started, the page reads the sitting again and is the paper.
							await settle(result);
						} finally {
							starting = false;
							confirming = false;
						}
					};
				}}
			>
				<AlertDialog.Footer>
					<AlertDialog.Cancel type="button" disabled={starting}>
						{m.action_cancel()}
					</AlertDialog.Cancel>
					<Button type="submit" disabled={starting}>
						{#if starting}
							<Spinner data-icon="inline-start" />
						{/if}
						{m.sit_start()}
					</Button>
				</AlertDialog.Footer>
			</form>
		</AlertDialog.Content>
	</AlertDialog.Root>
{/if}
