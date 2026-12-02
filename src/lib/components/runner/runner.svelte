<script lang="ts">
	import type { Snippet } from 'svelte';
	import type { Attachment } from 'svelte/attachments';
	import * as AlertDialog from '#lib/components/ui/alert-dialog/index.js';
	import { Button } from '#lib/components/ui/button/index.js';
	import * as Card from '#lib/components/ui/card/index.js';
	import { Progress } from '#lib/components/ui/progress/index.js';
	import { Spinner } from '#lib/components/ui/spinner/index.js';
	import PassageView from './passage-view.svelte';
	import { stepsOf, type Answers, type Dealt } from '#lib/items/run.js';
	import { isAnswered } from '#lib/items/served.js';
	import { m } from '#lib/paraglide/messages.js';
	import { cn } from '#lib/utils.js';
	import { getRunner } from './context.js';
	import QuestionView from './question-view.svelte';
	import RunShell from './run-shell.svelte';
	import { hint, note, tile, tiles } from './styles.js';

	/**
	 * A stage or a paper being answered: one question at a time, forwards and
	 * back or straight to any by its number, until the pupil finishes. Nothing
	 * is marked on the way; the answers and the tips come when the whole of it
	 * is done. A paper's questions each say what they are worth, and its rail
	 * is headed by the time that is left.
	 */
	let {
		run,
		answers = $bindable(),
		finishing,
		onfinish,
		lead,
		finish: finishLabel = m.run_finish(),
		after = m.run_answers_after(),
		sure
	}: {
		run: Dealt;
		/** Bound: the answer to each question, by its id. */
		answers: Answers;
		/** Whether the answers are on their way to be marked. */
		finishing: boolean;
		onfinish: () => void;
		/** What heads the rail: a paper's clock. */
		lead?: Snippet;
		/** What the button that ends the run says. */
		finish?: string;
		/** What the foot of the page says comes after the last question. */
		after?: string;
		/**
		 * What the pupil is asked before the run ends, even with every question
		 * answered: for a run that cannot be taken again. Left out, only a run
		 * with a question unanswered asks.
		 */
		sure?: { title: string; description: string };
	} = $props();

	const runner = getRunner();
	const steps = $derived(stepsOf(run));
	let at = $state(0);
	const step = $derived(steps[at]);
	const last = $derived(at === steps.length - 1);

	const answered = (id: string) => isAnswered(answers[id] ?? {});
	const unanswered = $derived(steps.filter(({ question }) => !answered(question.id)).length);
	let confirming = $state(false);

	/** Brings the number of the question being answered to the middle of its row, where the row scrolls. */
	const centre: Attachment<HTMLElement> = (tile) => {
		const row = tile.parentElement;
		if (!row) return;
		const along = tile.getBoundingClientRect().left - row.getBoundingClientRect().left;
		row.scrollTo({ left: row.scrollLeft + along - (row.clientWidth - tile.offsetWidth) / 2 });
	};

	function finish() {
		if (unanswered > 0 || sure) confirming = true;
		else onfinish();
	}
</script>

<RunShell label={m.run_rail_progress()} wide={step.passage !== null}>
	{#snippet rail()}
		{@render lead?.()}
		<Card.Root class="gap-3 p-4">
			<div class="flex items-baseline justify-between gap-4 {note}">
				<span class="font-semibold text-foreground tabular-nums" aria-live="polite">
					{m.run_question_of({ n: step.question.number, total: run.total })}
				</span>
				<span class="shrink-0 tabular-nums">
					{m.run_answered({ count: steps.length - unanswered })}
				</span>
			</div>
			<Progress
				value={steps.length - unanswered}
				max={steps.length}
				class="h-1.5"
				aria-hidden="true"
			/>
			<!-- Above the question the numbers are one row that scrolls sideways, so the question stays near the top. -->
			<div
				class={cn(
					tiles,
					'@max-3xl:-m-1 @max-3xl:flex @max-3xl:[scrollbar-width:none] @max-3xl:overflow-x-auto @max-3xl:p-1'
				)}
			>
				{#each steps as { question }, index (question.id)}
					{@const done = answered(question.id)}
					<Button
						variant={index === at ? 'default' : done ? 'secondary' : 'outline'}
						aria-current={index === at ? 'step' : undefined}
						aria-label={done
							? m.run_tile_answered({ n: question.number })
							: m.run_tile({ n: question.number })}
						class={cn(
							tile,
							'@max-3xl:w-10 @max-3xl:shrink-0',
							index !== at && done && 'bg-accent text-accent-foreground'
						)}
						onclick={() => (at = index)}
						{@attach index === at && centre}
					>
						{question.number}
					</Button>
				{/each}
			</div>
			<span class="{note} @max-3xl:hidden">{m.run_map_hint()}</span>
		</Card.Root>
	{/snippet}

	<!--
		On a page wide enough a passage stands beside its question, as tall as the
		window allows, so the pupil reads and answers without scrolling between
		the two. Otherwise it stands above the question, in a box that scrolls.
	-->
	<Card.Root class={cn('grid items-start gap-4 p-4', step.passage && '@7xl/run:grid-cols-2')}>
		<!-- Made again for each question, so an answer area starts from that question's answer. -->
		{#key step.question.id}
			{#if step.passage}
				<PassageView
					title={step.passage.title}
					body={step.passage.body}
					imageUrl={runner.imageUrl(step.passage.image_path)}
					class="@7xl/run:max-h-[calc(100svh-13rem-var(--pinned-toolbar,0px))]"
				/>
			{/if}
			<div class="flex flex-col gap-2">
				{#if step.question.marks !== undefined}
					<span class="px-2 text-xs font-bold tracking-wide text-muted-foreground uppercase">
						{m.count_marks({ count: step.question.marks })}
					</span>
				{/if}
				<QuestionView
					item={step.question.item}
					bind:answer={
						() => answers[step.question.id] ?? {},
						(answer) => (answers = { ...answers, [step.question.id]: answer })
					}
				/>
			</div>
		{/key}
	</Card.Root>

	{#snippet footer()}
		<span class="{hint} me-auto max-sm:hidden">{after}</span>
		{#if at > 0}
			<Button variant="outline" size="lg" class="text-base" onclick={() => (at -= 1)}>
				{m.run_previous()}
			</Button>
		{/if}
		{#if last}
			<Button size="lg" class="text-base" disabled={finishing} onclick={finish}>
				{#if finishing}
					<Spinner data-icon="inline-start" />
				{/if}
				{finishLabel}
			</Button>
		{:else}
			<Button size="lg" class="text-base" onclick={() => (at += 1)}>{m.run_next()}</Button>
		{/if}
	{/snippet}
</RunShell>

<AlertDialog.Root bind:open={confirming}>
	<AlertDialog.Content>
		<AlertDialog.Header>
			<AlertDialog.Title>
				{unanswered > 0 || !sure ? m.run_unanswered_title({ count: unanswered }) : sure.title}
			</AlertDialog.Title>
			<AlertDialog.Description>
				{#if unanswered > 0}
					{m.run_unanswered_description()}
				{/if}
				{sure?.description}
			</AlertDialog.Description>
		</AlertDialog.Header>
		<AlertDialog.Footer>
			<AlertDialog.Cancel>{m.run_keep_answering()}</AlertDialog.Cancel>
			<AlertDialog.Action onclick={onfinish}>{finishLabel}</AlertDialog.Action>
		</AlertDialog.Footer>
	</AlertDialog.Content>
</AlertDialog.Root>
