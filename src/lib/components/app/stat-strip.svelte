<script lang="ts" module>
	/**
	 * One of a strip's figures: a number, perhaps out of a total, or the day
	 * something happened, with perhaps a line under it that says more. A number
	 * that cannot be told yet is null. A number of stars has a star after it.
	 */
	export type Stat = { label: string; note?: string } & (
		{ value: number | null; of?: number; stars?: boolean } | { day: string | undefined }
	);
</script>

<script lang="ts">
	import Star from '#lib/components/runner/star.svelte';
	import * as Card from '#lib/components/ui/card/index.js';
	import { m } from '#lib/paraglide/messages.js';
	import { cn } from '#lib/utils.js';
	import Day from './day.svelte';

	/**
	 * A page's headline numbers as one strip: a single card divided into equal
	 * segments, so the row spans the page whatever the count. Each number sits in
	 * a fixed place under its name, and a zero is a quiet zero, never a message.
	 * A day that never came, and a number that cannot be told yet, is a dash.
	 */
	let { stats }: { stats: Stat[] } = $props();
</script>

<!--
	The hairlines between the segments are the gaps of the grid, showing what is under it. On a
	phone the segments stand two to a row, and an odd one out takes the whole of the last row.
-->
<Card.Root class="py-0">
	<dl class="grid grid-cols-2 gap-px bg-border sm:auto-cols-fr sm:grid-flow-col sm:grid-cols-none">
		{#each stats as stat (stat.label)}
			{@const quiet = 'day' in stat ? !stat.day : !stat.value}
			<div class="flex flex-col gap-1 bg-card px-4 py-4 max-sm:last:odd:col-span-2 sm:px-6 sm:py-5">
				<dt class="text-sm text-muted-foreground">{stat.label}</dt>
				<dd class={cn('text-3xl font-semibold tabular-nums', quiet && 'text-muted-foreground')}>
					{#if 'day' in stat}
						{#if stat.day}
							<Day at={stat.day} class="inline-block first-letter:uppercase" />
						{:else}
							—
						{/if}
					{:else}
						{stat.value ?? '—'}
						{#if stat.stars && stat.value !== null}
							<Star earned class="mb-1 inline-block size-6 align-middle" />
						{/if}
						{#if stat.of !== undefined}
							<span class="text-base font-medium text-muted-foreground">
								{m.count_of({ count: stat.of })}
							</span>
						{/if}
					{/if}
				</dd>
				{#if stat.note}
					<dd class="text-xs text-muted-foreground">{stat.note}</dd>
				{/if}
			</div>
		{/each}
	</dl>
</Card.Root>
