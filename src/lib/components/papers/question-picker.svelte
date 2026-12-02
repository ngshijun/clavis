<script lang="ts">
	import { SvelteSet } from 'svelte/reactivity';
	import Segmented from '#lib/components/app/segmented.svelte';
	import SearchField from '#lib/components/app/search-field.svelte';
	import PassageIcon from '#lib/components/practice/passage-icon.svelte';
	import QuestionLine from '#lib/components/practice/question-line.svelte';
	import { Button } from '#lib/components/ui/button/index.js';
	import { Checkbox } from '#lib/components/ui/checkbox/index.js';
	import * as Dialog from '#lib/components/ui/dialog/index.js';
	import * as Select from '#lib/components/ui/select/index.js';
	import { Spinner } from '#lib/components/ui/spinner/index.js';
	import { DIFFICULTY_LABELS } from '#lib/items/kinds.js';
	import { DIFFICULTIES, type Difficulty } from '#lib/items/payload.js';
	import { itemSummary } from '#lib/items/text.js';
	import { m } from '#lib/paraglide/messages.js';
	import type { PoolQuestion, PoolTopic } from '#lib/server/papers.js';

	/**
	 * The pool, to pick a paper's questions from: every question the paper
	 * does not hold yet, topic by topic, narrowed by topic, difficulty and
	 * words. The ones ticked are added to the end of the paper.
	 *
	 * Mounted while it is needed and unmounted once it has closed.
	 *
	 * A 26px dialog with an 8px inset, so the pane of questions has 18px
	 * corners; it insets 8px in turn, which leaves 10px for a row.
	 */
	let {
		topics,
		pool,
		imageBase,
		adding,
		onadd,
		onclosed
	}: {
		topics: PoolTopic[];
		/** The pool's questions that the paper does not hold. */
		pool: PoolQuestion[];
		/** What a stored picture's path is appended to, to get its public URL. */
		imageBase: string;
		/** Whether the picked questions are on their way to the paper. */
		adding: boolean;
		/** Adds the questions picked, and answers whether they were added. */
		onadd: (ids: string[]) => Promise<boolean>;
		onclosed: () => void;
	} = $props();

	let open = $state(true);
	let topicId = $state('');
	let difficulty = $state<Difficulty | 'all'>('all');
	let query = $state('');
	const picked = new SvelteSet<string>();

	const needle = $derived(query.trim().toLowerCase());
	const shown = $derived(
		topics
			.filter((topic) => !topicId || topic.id === topicId)
			.map((topic) => ({
				topic,
				questions: pool.filter(
					(question) =>
						question.topicId === topic.id &&
						(difficulty === 'all' || question.difficulty === difficulty) &&
						(!needle || itemSummary(question.payload).toLowerCase().includes(needle))
				)
			}))
			.filter((each) => each.questions.length > 0)
	);

	const difficulties = [
		{ value: 'all' as const, label: m.picker_any_difficulty() },
		...DIFFICULTIES.map((value) => ({ value, label: DIFFICULTY_LABELS[value]() }))
	];

	async function add() {
		// In the pool's own order, whatever order they were ticked in.
		const ids = pool.filter((question) => picked.has(question.id)).map((question) => question.id);
		if (await onadd(ids)) open = false;
	}
</script>

<Dialog.Root bind:open onOpenChangeComplete={(isOpen) => !isOpen && onclosed()}>
	<Dialog.Content class="flex max-h-[calc(100svh-2rem)] flex-col gap-2 p-2 sm:max-w-2xl">
		<Dialog.Header class="px-4 pe-10 pt-4">
			<Dialog.Title>{m.picker_title()}</Dialog.Title>
		</Dialog.Header>

		<div class="flex flex-wrap items-center gap-2 px-4 py-2">
			<SearchField bind:value={query} placeholder={m.practice_search()} class="w-56" />
			<Select.Root type="single" bind:value={topicId}>
				<Select.Trigger aria-label={m.picker_topic()} class="max-w-56">
					<span class="truncate">
						{topics.find((topic) => topic.id === topicId)?.name ?? m.picker_every_topic()}
					</span>
				</Select.Trigger>
				<Select.Content>
					<Select.Group>
						<Select.Item value="" label={m.picker_every_topic()} />
						{#each topics as topic (topic.id)}
							<Select.Item value={topic.id} label={topic.name} />
						{/each}
					</Select.Group>
				</Select.Content>
			</Select.Root>
			<Segmented
				bind:value={difficulty}
				options={difficulties}
				label={m.practice_difficulty_label()}
			/>
		</div>

		<div class="flex min-h-40 flex-1 flex-col gap-3 overflow-y-auto rounded-2xl bg-background p-2">
			{#each shown as { topic, questions } (topic.id)}
				<section class="flex flex-col gap-1">
					<h3 class="px-3 pt-1 text-xs font-semibold text-muted-foreground">{topic.name}</h3>
					<ul class="flex flex-col gap-1">
						{#each questions as question, index (question.id)}
							<li>
								<label class="flex cursor-pointer items-start gap-2.5 rounded-lg bg-card px-3 py-2">
									<Checkbox
										class="mt-0.5"
										checked={picked.has(question.id)}
										onCheckedChange={(on) => {
											if (on) picked.add(question.id);
											else picked.delete(question.id);
										}}
									/>
									<QuestionLine
										position={index + 1}
										type={question.payload.type}
										difficulty={question.difficulty}
										text={itemSummary(question.payload)}
										picture={question.payload.image_path
											? imageBase + question.payload.image_path
											: undefined}
									/>
									<span class="flex shrink-0 flex-col items-end gap-1 self-stretch">
										<span class="text-xs font-semibold tabular-nums">
											{m.count_marks({ count: question.marks })}
										</span>
										{#if question.passageId}
											<PassageIcon />
										{/if}
									</span>
								</label>
							</li>
						{/each}
					</ul>
				</section>
			{:else}
				<p class="px-3 py-6 text-center text-muted-foreground">
					{pool.length === 0 ? m.picker_none_left() : m.picker_no_match()}
				</p>
			{/each}
		</div>

		<Dialog.Footer class="items-center px-4 pt-2 pb-4">
			<span class="me-auto text-sm text-muted-foreground tabular-nums">
				{m.picker_picked({ count: picked.size })}
			</span>
			<Button type="button" variant="outline" disabled={adding} onclick={() => (open = false)}>
				{m.action_cancel()}
			</Button>
			<Button disabled={adding || picked.size === 0} onclick={add}>
				{#if adding}
					<Spinner data-icon="inline-start" />
				{/if}
				{m.picker_add({ count: picked.size })}
			</Button>
		</Dialog.Footer>
	</Dialog.Content>
</Dialog.Root>
