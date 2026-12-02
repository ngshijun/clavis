<script lang="ts">
	import { untrack } from 'svelte';
	import { SvelteSet } from 'svelte/reactivity';
	import { enhance } from '$app/forms';
	import FormRefusal from '#lib/components/app/form-refusal.svelte';
	import { settleForm, type FieldErrors } from '#lib/components/rows/feedback.js';
	import { Button } from '#lib/components/ui/button/index.js';
	import { Checkbox } from '#lib/components/ui/checkbox/index.js';
	import * as Dialog from '#lib/components/ui/dialog/index.js';
	import * as Field from '#lib/components/ui/field/index.js';
	import { Input } from '#lib/components/ui/input/index.js';
	import * as InputGroup from '#lib/components/ui/input-group/index.js';
	import { Spinner } from '#lib/components/ui/spinner/index.js';
	import { DIFFICULTY_LABELS } from '#lib/items/kinds.js';
	import {
		DEFAULT_MIX,
		drawable,
		isMix,
		MAX_PAPER_MINUTES,
		MAX_PAPER_QUESTIONS,
		MAX_PAPER_TITLE_CHARS,
		MIN_PAPER_MINUTES,
		shareOut
	} from '#lib/items/papers.js';
	import { DIFFICULTIES } from '#lib/items/payload.js';
	import { m } from '#lib/paraglide/messages.js';
	import type { PoolTopic } from '#lib/server/papers.js';

	/**
	 * A paper to be drawn from the pool: the topics it covers, how many
	 * questions, how they are shared between the difficulties, and how long it
	 * allows. As the choices change it says how many questions each difficulty
	 * gets and how many the pool has, so a short pool is no surprise. It posts
	 * to the page's `generate` action, which goes to the new paper.
	 *
	 * Mounted while it is needed and unmounted once it has closed.
	 *
	 * A 26px dialog with an 8px inset, so the pane of topics has 18px corners;
	 * it insets 8px in turn, which leaves 10px for a row.
	 */
	let { topics, onclosed }: { topics: PoolTopic[]; onclosed: () => void } = $props();

	let open = $state(true);
	let submitting = $state(false);
	let errors = $state<FieldErrors>({});
	let refusal = $state<string | null>(null);

	// It starts from every topic that has a question to give, as the dialog was opened.
	const ticked = new SvelteSet(
		untrack(() => topics.filter((topic) => topic.questionCount > 0).map((topic) => topic.id))
	);
	let count = $state(20);
	let mix = $state({ ...DEFAULT_MIX });

	/** How many questions the ticked topics' pools hold of each difficulty. */
	const available = $derived(
		Object.fromEntries(
			DIFFICULTIES.map((difficulty) => [
				difficulty,
				topics
					.filter((topic) => ticked.has(topic.id))
					.reduce((sum, topic) => sum + topic.counts[difficulty], 0)
			])
		) as Record<(typeof DIFFICULTIES)[number], number>
	);
	const valid = $derived(isMix(mix));
	const wanted = $derived(valid ? shareOut(count || 0, mix) : undefined);
	const drawn = $derived(drawable(count || 0, available));
</script>

<Dialog.Root bind:open onOpenChangeComplete={(isOpen) => !isOpen && onclosed()}>
	<Dialog.Content class="max-h-[calc(100svh-2rem)] gap-2 overflow-y-auto p-2 sm:max-w-lg">
		<Dialog.Header class="px-4 pe-10 pt-4">
			<Dialog.Title>{m.paper_new_title()}</Dialog.Title>
			<Dialog.Description>{m.generate_description()}</Dialog.Description>
		</Dialog.Header>

		<form
			method="POST"
			action="?/generate"
			use:enhance={() => {
				submitting = true;
				return async ({ result }) => {
					// Drawn, the page goes to the new paper and the dialog with it.
					const refused = await settleForm(result);
					submitting = false;
					if (refused) ({ errors, message: refusal } = refused);
				};
			}}
		>
			{#each ticked as topicId (topicId)}
				<input type="hidden" name="topicId" value={topicId} />
			{/each}

			<Field.FieldGroup class="px-4 py-2">
				<FormRefusal message={refusal} />

				<Field.Field data-invalid={errors.title ? true : undefined}>
					<Field.FieldLabel for="generate-title">{m.paper_title_label()}</Field.FieldLabel>
					<Input
						id="generate-title"
						name="title"
						maxlength={MAX_PAPER_TITLE_CHARS}
						autocomplete="off"
						required
						aria-invalid={errors.title ? true : undefined}
					/>
					<Field.FieldError errors={errors.title?.map((message) => ({ message }))} />
				</Field.Field>

				<Field.FieldSet>
					<Field.FieldLegend variant="label">{m.generate_topics()}</Field.FieldLegend>
					<ul
						class="-mx-2 flex max-h-56 flex-col gap-1 overflow-y-auto rounded-2xl bg-background p-2"
					>
						{#each topics as topic (topic.id)}
							{@const empty = topic.questionCount === 0}
							<li>
								<label
									class={[
										'flex min-h-11 items-center gap-3 rounded-lg bg-card px-3 py-2',
										empty ? 'text-muted-foreground' : 'cursor-pointer'
									]}
								>
									<Checkbox
										disabled={empty}
										checked={ticked.has(topic.id)}
										onCheckedChange={(on) => {
											if (on) ticked.add(topic.id);
											else ticked.delete(topic.id);
										}}
									/>
									<span class="min-w-0 flex-1 truncate font-medium">{topic.name}</span>
									<span class="shrink-0 text-xs text-muted-foreground tabular-nums">
										{empty
											? m.practice_no_questions()
											: m.count_questions({ count: topic.questionCount })}
									</span>
								</label>
							</li>
						{/each}
					</ul>
				</Field.FieldSet>

				<div class="flex flex-wrap gap-x-6 gap-y-5">
					<Field.Field class="w-auto" data-invalid={errors.count ? true : undefined}>
						<Field.FieldLabel for="generate-count">{m.generate_count()}</Field.FieldLabel>
						<Input
							id="generate-count"
							name="count"
							type="number"
							inputmode="numeric"
							min={1}
							max={MAX_PAPER_QUESTIONS}
							required
							class="w-24"
							bind:value={count}
							aria-invalid={errors.count ? true : undefined}
						/>
					</Field.Field>
					<Field.Field class="w-auto" data-invalid={errors.durationMinutes ? true : undefined}>
						<Field.FieldLabel for="generate-duration">{m.paper_duration_label()}</Field.FieldLabel>
						<Input
							id="generate-duration"
							name="durationMinutes"
							type="number"
							inputmode="numeric"
							value={60}
							min={MIN_PAPER_MINUTES}
							max={MAX_PAPER_MINUTES}
							step={5}
							required
							class="w-24"
							aria-invalid={errors.durationMinutes ? true : undefined}
						/>
						<Field.FieldError errors={errors.durationMinutes?.map((message) => ({ message }))} />
					</Field.Field>
				</div>

				<Field.FieldSet data-invalid={valid ? undefined : true}>
					<Field.FieldLegend variant="label">{m.practice_difficulty_label()}</Field.FieldLegend>
					<div class="grid grid-cols-3 gap-3">
						{#each DIFFICULTIES as difficulty (difficulty)}
							<div class="flex flex-col gap-1.5">
								<InputGroup.Root>
									<InputGroup.Input
										name={difficulty}
										type="number"
										inputmode="numeric"
										min={0}
										max={100}
										required
										aria-label={DIFFICULTY_LABELS[difficulty]()}
										aria-invalid={valid ? undefined : true}
										bind:value={mix[difficulty]}
									/>
									<InputGroup.Addon align="inline-end">%</InputGroup.Addon>
								</InputGroup.Root>
								<span class="grid px-1 text-xs leading-snug text-muted-foreground">
									<span class="font-medium text-foreground">{DIFFICULTY_LABELS[difficulty]()}</span>
									{#if wanted}
										<span class={[wanted[difficulty] > available[difficulty] && 'text-warning']}>
											{m.generate_share({
												wanted: wanted[difficulty],
												available: available[difficulty]
											})}
										</span>
									{/if}
								</span>
							</div>
						{/each}
					</div>
					{#if !valid}
						<Field.FieldError>{m.generate_mix_invalid()}</Field.FieldError>
					{:else if drawn < (count || 0)}
						<Field.FieldDescription>{m.generate_short({ count: drawn })}</Field.FieldDescription>
					{/if}
				</Field.FieldSet>
			</Field.FieldGroup>

			<Dialog.Footer class="px-4 pt-2 pb-4">
				<Button
					type="button"
					variant="outline"
					disabled={submitting}
					onclick={() => (open = false)}
				>
					{m.action_cancel()}
				</Button>
				<Button type="submit" disabled={submitting || !valid || drawn === 0}>
					{#if submitting}
						<Spinner data-icon="inline-start" />
					{/if}
					{m.generate_submit()}
				</Button>
			</Dialog.Footer>
		</form>
	</Dialog.Content>
</Dialog.Root>
