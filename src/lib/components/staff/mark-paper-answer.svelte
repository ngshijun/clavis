<script lang="ts">
	import MinusIcon from '@lucide/svelte/icons/minus';
	import PlusIcon from '@lucide/svelte/icons/plus';
	import IconButton from '#lib/components/app/icon-button.svelte';
	import { settle } from '#lib/components/rows/feedback.js';
	import { Button } from '#lib/components/ui/button/index.js';
	import { Spinner } from '#lib/components/ui/spinner/index.js';
	import { postAction } from '#lib/form-actions.js';
	import { markFigure } from '#lib/items/run.js';
	import { m } from '#lib/paraglide/messages.js';

	/**
	 * The marks a teacher gives an answer on a paper: any half mark up to what
	 * the question is worth, stepped to and then given. Giving them again
	 * replaces them. The page it is on answers with the form action `mark`.
	 */
	let {
		questionId,
		outOf,
		marks
	}: {
		questionId: string;
		/** What the question is worth. */
		outOf: number;
		/** The marks the answer has; null for one that waits. */
		marks: number | null;
	} = $props();

	// It starts from the marks on record and follows them when they change.
	let chosen = $derived(marks ?? 0);
	let giving = $state(false);

	const step = (by: number) => (chosen = Math.min(outOf, Math.max(0, chosen + by)));

	async function give() {
		if (giving) return;
		giving = true;
		const body = new FormData();
		body.set('questionId', questionId);
		body.set('marks', String(chosen));
		try {
			await settle(await postAction('?/mark', body));
		} finally {
			giving = false;
		}
	}
</script>

<div class="flex flex-wrap items-center gap-3 rounded-lg border bg-card px-3 py-2">
	<span class="me-auto font-semibold">{m.mark_label()}</span>
	<span class="flex items-center gap-1">
		<IconButton
			variant="outline"
			label={m.mark_less()}
			disabled={chosen <= 0}
			onclick={() => step(-0.5)}
		>
			<MinusIcon />
		</IconButton>
		<output
			class="min-w-28 text-center text-lg font-semibold whitespace-nowrap tabular-nums"
			aria-live="polite"
		>
			{m.stars_score({ marks: markFigure(chosen), total: outOf })}
		</output>
		<IconButton
			variant="outline"
			label={m.mark_more()}
			disabled={chosen >= outOf}
			onclick={() => step(0.5)}
		>
			<PlusIcon />
		</IconButton>
	</span>
	<!-- Marks already given are given again only once they have been changed. -->
	<Button disabled={giving || chosen === marks} onclick={give}>
		{#if giving}
			<Spinner data-icon="inline-start" />
		{/if}
		{marks === null ? m.mark_give() : m.mark_change()}
	</Button>
</div>
