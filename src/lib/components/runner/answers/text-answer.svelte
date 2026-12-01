<script lang="ts">
	import { Input } from '#lib/components/ui/input/index.js';
	import { Textarea } from '#lib/components/ui/textarea/index.js';
	import { plainText } from '#lib/formatted-text.js';
	import { MAX_WRITTEN_CHARS } from '#lib/items/limits.js';
	import type { ItemResponse, ServedShortAnswer } from '#lib/items/served.js';
	import { m } from '#lib/paraglide/messages.js';
	import { cn } from '#lib/utils.js';
	import { field, marked, written } from '../styles.js';
	import MarkIcon from '../mark-icon.svelte';
	import { wholeVerdict, type AnswerMark } from '../marks.js';

	/**
	 * A Short Answer question: one box to type into. An answer that is marked
	 * against a key is a word or a phrase, on one line; one a teacher marks is
	 * written out, in a box that grows with it.
	 */
	let {
		item,
		answer = $bindable(),
		readonly = false,
		mark
	}: {
		item: ServedShortAnswer;
		answer: ItemResponse;
		readonly?: boolean;
		/** Set on an answer that was marked, to show the marks on it. */
		mark?: AnswerMark;
	} = $props();

	const verdict = $derived(wholeVerdict(mark));
	const label = $derived(plainText(item.question ?? '') || m.item_answer_placeholder());
</script>

<div class={['flex gap-2', item.marking === 'teacher' ? 'items-start' : 'items-center']}>
	{#if item.marking === 'teacher'}
		<Textarea
			aria-label={label}
			placeholder={readonly ? undefined : m.item_answer_placeholder()}
			autocomplete="off"
			maxlength={MAX_WRITTEN_CHARS}
			{readonly}
			class={cn(written, !readonly && 'min-h-28', verdict && marked[verdict])}
			bind:value={
				() => answer.text_answer ?? '', (text) => (answer = text ? { text_answer: text } : {})
			}
		/>
	{:else}
		<Input
			aria-label={label}
			placeholder={m.item_answer_placeholder()}
			autocomplete="off"
			autocapitalize="off"
			spellcheck={false}
			{readonly}
			class={cn(field, verdict && marked[verdict])}
			bind:value={
				() => answer.text_answer ?? '', (text) => (answer = text ? { text_answer: text } : {})
			}
		/>
	{/if}
	{#if verdict}
		<MarkIcon {verdict} class={item.marking === 'teacher' ? 'mt-3' : undefined} />
	{/if}
</div>
