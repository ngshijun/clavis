<script lang="ts" module>
	/** The address, on a marked run, of the first answer that waits for a teacher. */
	export const TO_MARK = 'to-mark';
</script>

<script lang="ts">
	import type { Component, Snippet } from 'svelte';
	import CheckIcon from '@lucide/svelte/icons/check';
	import ClockIcon from '@lucide/svelte/icons/clock';
	import ContrastIcon from '@lucide/svelte/icons/contrast';
	import LightbulbIcon from '@lucide/svelte/icons/lightbulb';
	import MinusIcon from '@lucide/svelte/icons/minus';
	import PencilLineIcon from '@lucide/svelte/icons/pencil-line';
	import XIcon from '@lucide/svelte/icons/x';
	import Segmented from '#lib/components/app/segmented.svelte';
	import FormattedText from '#lib/components/formatted/formatted-text.svelte';
	import { Button } from '#lib/components/ui/button/index.js';
	import * as Card from '#lib/components/ui/card/index.js';
	import PassageView from './passage-view.svelte';
	import {
		markFigure,
		stepsOf,
		type Answers,
		type Dealt,
		type Marked,
		type RunQuestion
	} from '#lib/items/run.js';
	import type { AnswerKey } from '#lib/items/key.js';
	import { isAnswered } from '#lib/items/served.js';
	import { starsOf, starTargets } from '#lib/items/stars.js';
	import { m } from '#lib/paraglide/messages.js';
	import { cn } from '#lib/utils.js';
	import { getRunner } from './context.js';
	import { markOf, shownOn, type Mark } from './marks.js';
	import QuestionView from './question-view.svelte';
	import RunShell from './run-shell.svelte';
	import StarsRow from './stars.svelte';
	import { note, number, tile, tiles } from './styles.js';

	/**
	 * A finished stage, marked. A rail holds the stars the run earned, the
	 * score, how the questions fell, and every question's number to go to it by; beside it is every
	 * question with the answer that was given, how it and each part of it was
	 * marked and, where it fell short, the tip. The right answer to a question
	 * got wrong is never shown to the pupil. A teacher reading the run is
	 * shown it, under each answer that fell short of the whole mark.
	 *
	 * An answer a teacher marks waits until one has. It is then marked on this
	 * page, by whoever the page lets: see `marker`.
	 *
	 * A paper is read back the same way, without the stars: it is marked out
	 * of what each question is worth, and practice alone earns stars.
	 */
	let {
		run,
		answers,
		marked,
		paper = false,
		rightAnswers,
		marker,
		lead,
		actions
	}: {
		run: Dealt;
		answers: Answers;
		marked: Marked;
		/** Whether what was marked is an assessment paper rather than a practice stage. */
		paper?: boolean;
		/** The right answer to each question, by its id, when the reader may see them. */
		rightAnswers?: Record<string, AnswerKey>;
		/**
		 * What an answer a teacher marks is marked with, for a reader who may
		 * mark it. It is given the question and the share of its marks the answer has now.
		 */
		marker?: Snippet<[question: RunQuestion, marks: number | null]>;
		/** What heads the rail, when the page has to say whose run this is. */
		lead?: Snippet;
		/** What can be done next, drawn under the score. */
		actions: Snippet;
	} = $props();

	const runner = getRunner();

	/** How each mark is said: in a word, a symbol and a colour, never the colour alone. */
	const MARKS: Record<Mark, { label: () => string; icon: Component; tint: string; solid: string }> =
		{
			right: {
				label: m.run_mark_full,
				icon: CheckIcon,
				tint: 'bg-success/10 text-success',
				solid: 'bg-success text-success-foreground'
			},
			part: {
				label: m.run_mark_partly,
				icon: ContrastIcon,
				tint: 'bg-warning/10 text-warning',
				solid: 'bg-warning text-warning-foreground'
			},
			wrong: {
				label: m.run_mark_none,
				icon: XIcon,
				tint: 'bg-destructive/10 text-destructive',
				solid: 'bg-destructive text-destructive-foreground'
			},
			none: {
				label: m.run_mark_unanswered,
				icon: MinusIcon,
				tint: 'bg-muted text-muted-foreground',
				solid: 'bg-muted-foreground text-card'
			},
			// It is the teacher's to do, and the pupil's to wait for.
			waiting: {
				label: runner.theirs ? m.run_mark_to_mark : m.run_mark_waiting,
				icon: runner.theirs ? PencilLineIcon : ClockIcon,
				tint: 'bg-accent text-accent-foreground',
				solid: 'bg-primary text-primary-foreground'
			}
		};

	// Every question that was marked, with the answer given to it. One that
	// came into the stage after the run was dealt is not among them.
	const results = $derived(
		stepsOf(run).flatMap(({ question }) => {
			const result = marked.questions.find((each) => each.question_id === question.id);
			if (!result) return [];
			const given = answers[question.id] ?? {};
			return [{ asked: question, given, result, mark: markOf(result, isAnswered(given)) }];
		})
	);
	const resultOf = (id: string) => results.find((each) => each.asked.id === id);
	const count = (mark: Mark) => results.filter((each) => each.mark === mark).length;
	// The four marks are always told, and waiting only while an answer waits.
	const kinds = $derived(
		(Object.keys(MARKS) as Mark[]).filter((mark) => mark !== 'waiting' || count(mark) > 0)
	);
	/** Whether a teacher marks the answers to a question. */
	const byTeacher = ({ item }: RunQuestion) =>
		item.type === 'short_answer' && item.marking === 'teacher';

	// Which questions are listed: all of them, or only those short of the whole mark.
	let show = $state<'all' | 'review'>('all');
	const toReview = $derived(results.length - count('right'));
	const listed = (id: string) => {
		const result = resultOf(id);
		return result !== undefined && (show === 'all' || result.mark !== 'right');
	};

	const earned = $derived(starsOf(marked.marks, marked.total));
	/** How many marks short of the next star the run fell; nothing to say with all three. */
	const toNext = $derived(
		earned === 3
			? undefined
			: Math.round((starTargets(marked.total)[earned] - marked.marks) * 100) / 100
	);

	/**
	 * The first answer that waits is at an address of its own, so that a list
	 * of what is to be marked can open the run at it.
	 */
	const firstWaiting = $derived(results.find((each) => each.mark === 'waiting')?.asked.id);
	const anchor = (id: string) => (id === firstWaiting ? TO_MARK : `question-${id}`);
	const goTo = (id: string) =>
		document.getElementById(anchor(id))?.scrollIntoView({ behavior: 'smooth', block: 'start' });
</script>

{#snippet question(asked: RunQuestion)}
	{@const entry = resultOf(asked.id)}
	{#if entry && listed(asked.id)}
		{@const { given, result, mark } = entry}
		{@const { label, icon: Icon, tint, solid } = MARKS[mark]}
		<Card.Root id={anchor(asked.id)} class="scroll-mt-4 gap-4 p-4">
			<div class="flex flex-wrap items-center gap-2 px-1">
				<span class={cn(number, 'size-7 text-sm', solid)}>{asked.number}</span>
				<span
					class={cn(
						'inline-flex h-7 items-center gap-1.5 rounded-full ps-2 pe-3 text-sm font-bold',
						tint
					)}
				>
					<Icon class="size-4" strokeWidth={3} aria-hidden="true" />
					<!-- A question of one part is not so many of so many right. -->
					{#if mark === 'part' && result.total > 1}
						{m.run_mark_part({ correct: result.correct, total: result.total })}
					{:else}
						{label()}
					{/if}
				</span>
				{#if result.marks !== null}
					<span class="ms-auto text-sm font-semibold text-secondary-foreground tabular-nums">
						{#if result.out_of === undefined}
							{m.run_question_marks({ marks: markFigure(result.marks) })}
						{:else}
							{m.stars_score({
								marks: markFigure(result.marks * result.out_of),
								total: result.out_of
							})}
						{/if}
					</span>
				{/if}
			</div>
			<!--
				An answer that earned the whole mark is itself the right one. A teacher's
				question has no one right answer: its model answer is what it is marked against,
				and stays beside whatever mark was given.
			-->
			<QuestionView
				item={asked.item}
				answer={given}
				readonly
				mark={shownOn(result, mark)}
				right={mark === 'right' && !byTeacher(asked) ? undefined : rightAnswers?.[asked.id]}
			/>
			{#if marker && byTeacher(asked) && mark !== 'none'}
				{@render marker(asked, result.marks)}
			{/if}
			{#each result.tips as tip (tip)}
				<div class="flex gap-2.5 rounded-lg bg-background px-3 py-2.5 text-lg">
					<LightbulbIcon class="mt-1 size-5 shrink-0 text-warning" aria-hidden="true" />
					<div class="flex min-w-0 flex-col">
						<span class="font-semibold">{m.run_tip()}</span>
						<FormattedText html={tip} />
					</div>
				</div>
			{/each}
		</Card.Root>
	{/if}
{/snippet}

<RunShell label={runner.theirs ? m.run_their_marks() : m.run_rail_marks()}>
	{#snippet rail()}
		{@render lead?.()}
		<Card.Root class="gap-3 p-4">
			{#if !paper}
				<StarsRow count={earned} class="gap-1 px-1.5 [&_svg]:size-9 [&_svg]:stroke-[1.5]" />
			{/if}
			<div class="flex flex-wrap items-baseline gap-x-2 px-2">
				<span class="text-3xl leading-none font-extrabold tracking-tight text-primary tabular-nums">
					{markFigure(marked.marks)}
				</span>
				<span class="text-sm font-semibold text-secondary-foreground">
					{m.run_score_of({ total: marked.total })}
				</span>
			</div>
			{#if !paper && toNext !== undefined}
				<p class="px-2 text-muted-foreground">{m.stars_next({ count: toNext })}</p>
			{/if}
			<div class="flex h-2.5 gap-0.5" aria-hidden="true">
				{#each kinds as mark (mark)}
					{#if count(mark) > 0}
						<span
							class={cn('min-w-2.5 rounded-full', MARKS[mark].solid)}
							style:flex-grow={count(mark)}
						></span>
					{/if}
				{/each}
			</div>
			<ul class="flex flex-col gap-1.5 px-2 text-sm">
				{#each kinds as mark (mark)}
					<li class="flex items-center gap-1.5">
						<span class={cn('size-2 shrink-0 rounded-full', MARKS[mark].solid)}></span>
						<span class="min-w-0 truncate">{MARKS[mark].label()}</span>
						<span class="ms-auto font-bold tabular-nums">{count(mark)}</span>
					</li>
				{/each}
			</ul>
		</Card.Root>

		<Card.Root class="gap-3 p-4">
			<span class="px-2 text-xs font-semibold">{m.run_questions()}</span>
			<!-- Above the questions the numbers are one row that scrolls sideways, as they are while answering. -->
			<div
				class={cn(
					tiles,
					'@max-3xl:-m-1 @max-3xl:flex @max-3xl:[scrollbar-width:none] @max-3xl:overflow-x-auto @max-3xl:p-1'
				)}
			>
				{#each results as { asked, mark } (asked.id)}
					{@const { label, icon: Icon, tint, solid } = MARKS[mark]}
					<Button
						variant="ghost"
						aria-label={m.run_tile_marked({ n: asked.number, mark: label() })}
						disabled={!listed(asked.id)}
						class={cn(tile, tint, 'hover:brightness-95 @max-3xl:w-10 @max-3xl:shrink-0')}
						onclick={() => goTo(asked.id)}
					>
						{asked.number}
						<span
							class={cn(
								'absolute -end-1 -top-1 flex size-4 items-center justify-center rounded-full ring-2 ring-card',
								solid
							)}
						>
							<Icon class="size-2.5" strokeWidth={4} aria-hidden="true" />
						</span>
					</Button>
				{/each}
			</div>
			<span class="{note} @max-3xl:hidden">{m.run_map_hint()}</span>
			<!-- With nothing to review, or everything, there is nothing to choose between. -->
			{#if toReview > 0 && toReview < results.length}
				<Segmented
					label={m.run_show()}
					class="w-full *:flex-1"
					options={[
						{ value: 'all', label: m.run_show_all({ count: results.length }) },
						{ value: 'review', label: m.run_show_review({ count: toReview }) }
					]}
					bind:value={show}
				/>
			{/if}
		</Card.Root>

		<div class="flex flex-wrap gap-2 *:flex-1">
			{@render actions()}
		</div>
	{/snippet}

	{#each run.entries as entry (entry.id)}
		{#if entry.kind === 'question'}
			{@render question(entry)}
		{:else if entry.questions.some((asked) => listed(asked.id))}
			<PassageView
				title={entry.title}
				body={entry.body}
				imageUrl={runner.imageUrl(entry.image_path)}
			/>
			{#each entry.questions as asked (asked.id)}
				{@render question(asked)}
			{/each}
		{/if}
	{/each}
</RunShell>
