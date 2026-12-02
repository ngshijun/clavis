<script lang="ts">
	import type { Snippet } from 'svelte';
	import FileTextIcon from '@lucide/svelte/icons/file-text';
	import ListRow from '#lib/components/app/list-row.svelte';
	import { m } from '#lib/paraglide/messages.js';

	/**
	 * One paper in a list: its title, how much it holds and how long it
	 * allows, and what the page has to say of it at the end. The whole row
	 * leads to the paper when it is given an address.
	 */
	let {
		paper,
		href,
		detail: more,
		tail
	}: {
		paper: { title: string; questionCount: number; marks: number; durationMinutes: number };
		href?: string;
		/** What follows the paper's size on the row's second line. */
		detail?: Snippet;
		/** What the row ends in. */
		tail?: Snippet;
	} = $props();
</script>

<ListRow title={paper.title} {href} {tail}>
	{#snippet lead()}
		<span
			class="flex size-9 shrink-0 items-center justify-center rounded-full bg-accent text-accent-foreground"
		>
			<FileTextIcon class="size-4.5" aria-hidden="true" />
		</span>
	{/snippet}
	{#snippet detail()}
		{m.count_questions({ count: paper.questionCount })} ·
		{m.count_marks({ count: paper.marks })} ·
		{m.count_minutes({ count: paper.durationMinutes })}
		{#if more}
			· {@render more()}
		{/if}
	{/snippet}
</ListRow>
