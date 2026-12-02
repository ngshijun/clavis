<script lang="ts">
	import { resolve } from '$app/paths';
	import ListTreeIcon from '@lucide/svelte/icons/list-tree';
	import PlusIcon from '@lucide/svelte/icons/plus';
	import EmptyState from '#lib/components/app/empty-state.svelte';
	import ListCard from '#lib/components/app/list-card.svelte';
	import ListRow from '#lib/components/app/list-row.svelte';
	import PageToolbar from '#lib/components/app/page-toolbar.svelte';
	import PaperFormDialog from '#lib/components/papers/paper-form-dialog.svelte';
	import PaperRow from '#lib/components/papers/paper-row.svelte';
	import DifficultyMeter from '#lib/components/practice/difficulty-meter.svelte';
	import { Badge } from '#lib/components/ui/badge/index.js';
	import { Button } from '#lib/components/ui/button/index.js';
	import { DIFFICULTIES } from '#lib/items/payload.js';
	import { platformPaperPath, poolPath } from '#lib/navigation.js';
	import { m } from '#lib/paraglide/messages.js';
	import { resolvePath } from '#lib/paths.js';
	import type { PageProps } from './$types';

	/**
	 * A subject's assessments: the papers an admin has put together for it,
	 * and the pool they are picked from, topic by topic. A paper is made here
	 * and its questions picked on its own page; a topic's pool is opened for
	 * its questions.
	 */
	let { data, params }: PageProps = $props();

	let creating = $state(false);
</script>

{#if data.topics.length === 0}
	<EmptyState
		icon={ListTreeIcon}
		title={m.practice_no_topics_title()}
		description={m.pool_no_topics_description()}
	>
		<Button href={resolve('admin/curriculum')}>{m.curriculum_go_to()}</Button>
	</EmptyState>
{:else}
	<PageToolbar>
		<Button onclick={() => (creating = true)}>
			<PlusIcon data-icon="inline-start" />
			{m.paper_new()}
		</Button>
	</PageToolbar>

	<!-- Two titled lists, so the gap of sections between them rather than the page's own. -->
	<div class="flex flex-col gap-6">
		{#if data.papers.length > 0}
			<ListCard title={m.papers_title()} count={data.papers.length}>
				{#each data.papers as paper (paper.id)}
					<PaperRow {paper} href={resolvePath(platformPaperPath(params.subjectId, paper.id))}>
						{#snippet tail()}
							{#if paper.givenOut > 0}
								<Badge variant="secondary">{m.paper_given_out()}</Badge>
							{/if}
						{/snippet}
					</PaperRow>
				{/each}
			</ListCard>
		{/if}

		<ListCard title={m.pool_title()}>
			{#each data.topics as topic (topic.id)}
				<ListRow title={topic.name} href={resolvePath(poolPath(params.subjectId, topic.poolId))}>
					{#snippet tail()}
						{#if topic.questionCount > 0}
							<span class="flex gap-3 text-xs text-muted-foreground tabular-nums">
								{#each DIFFICULTIES as difficulty (difficulty)}
									<span class="inline-flex items-end gap-1 leading-none">
										<DifficultyMeter {difficulty} />
										{topic.counts[difficulty]}
									</span>
								{/each}
							</span>
							<span class="w-28 text-end font-medium tabular-nums">
								{m.count_questions({ count: topic.questionCount })}
							</span>
						{:else}
							<span class="text-muted-foreground">{m.practice_no_questions()}</span>
						{/if}
					{/snippet}
				</ListRow>
			{/each}
		</ListCard>
	</div>
{/if}

{#if creating}
	<PaperFormDialog paper={null} onclosed={() => (creating = false)} />
{/if}
