<script lang="ts">
	import type { Snippet } from 'svelte';
	import FormattedText from '#lib/components/formatted/formatted-text.svelte';
	import DifficultyMeter from '#lib/components/practice/difficulty-meter.svelte';
	import { KIND_ICONS } from '#lib/components/practice/kind-icons.js';
	import { answerOf } from '#lib/components/runner/answers/index.js';
	import { getRunner } from '#lib/components/runner/context.js';
	import { number, picture as frame } from '#lib/components/runner/styles.js';
	import * as Card from '#lib/components/ui/card/index.js';
	import { keyOf } from '#lib/items/key.js';
	import { ITEM_KINDS } from '#lib/items/kinds.js';
	import { serveItem } from '#lib/items/serve.js';
	import { m } from '#lib/paraglide/messages.js';
	import type { PaperQuestion } from '#lib/server/papers.js';
	import { cn } from '#lib/utils.js';

	/**
	 * One question of a paper as its staff read it before it is sat: what it
	 * asks, drawn as a student will get it, with its right answer filled in.
	 * Its head says its place in the paper, its type and difficulty, and what
	 * it is worth. It is drawn inside a runner, which says where pictures are.
	 */
	let {
		question,
		topic,
		actions
	}: {
		question: PaperQuestion;
		/** The name of the topic the question is filed under. */
		topic: string | undefined;
		/** What can be done to the question, at the end of its head. */
		actions?: Snippet;
	} = $props();

	const runner = getRunner();
	const item = $derived(serveItem(question.payload));
	const key = $derived(keyOf(question.payload));
	const Answer = $derived(answerOf(item.type));
	const Icon = $derived(KIND_ICONS[item.type]);
	// Label a Picture draws its picture itself, with the parts' numbers on it.
	const picture = $derived(
		item.type === 'label_picture' ? undefined : runner.imageUrl(item.image_path)
	);
</script>

<Card.Root class="gap-4 p-4">
	<div class="flex flex-wrap items-center gap-x-3 gap-y-1 px-1">
		<span class={cn(number, 'size-7 bg-primary text-sm text-primary-foreground')}>
			{question.number}
		</span>
		<span class="flex min-w-0 items-center gap-1.5 text-sm text-muted-foreground">
			<Icon class="size-4 shrink-0" aria-hidden="true" />
			<span class="truncate"
				>{[ITEM_KINDS[item.type].label(), topic].filter(Boolean).join(' · ')}</span
			>
		</span>
		<DifficultyMeter difficulty={question.difficulty} />
		<span class="ms-auto text-sm font-semibold tabular-nums">
			{m.count_marks({ count: question.marks })}
		</span>
		{@render actions?.()}
	</div>
	<div class="flex flex-col gap-4">
		{#if item.question}
			<FormattedText html={item.question} class="px-2 text-xl leading-snug font-medium" />
		{/if}
		{#if picture}
			<img src={picture} alt="" class={cn(frame.large, 'self-start rounded-lg border bg-card')} />
		{/if}
		<div class="flex flex-col gap-2">
			<!-- What a teacher marks against is a model, not the one answer that is right. -->
			<span class="px-2 text-xs font-bold tracking-wide text-muted-foreground uppercase">
				{item.type === 'short_answer' && item.marking === 'teacher'
					? m.run_model_answer()
					: m.run_correct_answer()}
			</span>
			<Answer
				{item}
				answer={key.answer}
				readonly
				mark={{ correct: 1, total: 1, right: key.parts }}
			/>
		</div>
	</div>
</Card.Root>
