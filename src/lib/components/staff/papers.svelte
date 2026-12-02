<script lang="ts">
	import FileTextIcon from '@lucide/svelte/icons/file-text';
	import PlusIcon from '@lucide/svelte/icons/plus';
	import EmptyState from '#lib/components/app/empty-state.svelte';
	import ListCard from '#lib/components/app/list-card.svelte';
	import PageToolbar from '#lib/components/app/page-toolbar.svelte';
	import GenerateDialog from '#lib/components/papers/generate-dialog.svelte';
	import PaperRow from '#lib/components/papers/paper-row.svelte';
	import { Badge } from '#lib/components/ui/badge/index.js';
	import { Button } from '#lib/components/ui/button/index.js';
	import { classroomPaperPath, type StaffRole } from '#lib/navigation.js';
	import { m } from '#lib/paraglide/messages.js';
	import { resolvePath } from '#lib/paths.js';
	import type { Classroom } from '#lib/server/classrooms.js';
	import type { PaperSummary } from '#lib/server/papers.js';
	import type { PapersRead } from '#lib/server/staff.js';

	/**
	 * The papers a classroom can be given: the ones drawn from the pool for
	 * it, then the ready-made ones of its subject. A paper is opened to be
	 * read and given out. A teacher has another drawn from here, and the page
	 * it is on answers with the form action `generate`; a manager reads.
	 */
	let { role, data }: { role: StaffRole; data: PapersRead & { classroom: Classroom } } = $props();

	// Only a teacher has a paper drawn, and with nothing in the pool there is nothing to draw.
	const drawable = $derived(
		role === 'teacher' && data.topics.some((topic) => topic.questionCount > 0)
	);
	let generating = $state(false);

	const own = $derived(data.papers.filter((paper) => !paper.platform));
	const platform = $derived(data.papers.filter((paper) => paper.platform));
</script>

{#snippet generate()}
	<Button onclick={() => (generating = true)}>
		<PlusIcon data-icon="inline-start" />
		{m.paper_new()}
	</Button>
{/snippet}

{#snippet list(title: string, papers: PaperSummary[])}
	{#if papers.length > 0}
		<ListCard {title} count={papers.length}>
			{#each papers as paper (paper.id)}
				<PaperRow {paper} href={resolvePath(classroomPaperPath(role, data.classroom.id, paper.id))}>
					{#snippet tail()}
						{#if paper.givenOut > 0}
							<Badge variant="secondary">{m.paper_given_out()}</Badge>
						{/if}
					{/snippet}
				</PaperRow>
			{/each}
		</ListCard>
	{/if}
{/snippet}

{#if drawable}
	<PageToolbar>{@render generate()}</PageToolbar>
{/if}

{#if data.papers.length === 0}
	<EmptyState
		icon={FileTextIcon}
		title={m.papers_none_title()}
		description={drawable
			? m.papers_none_teacher()
			: role === 'teacher'
				? m.papers_none_pool()
				: m.papers_none_manager()}
	>
		{#if drawable}
			{@render generate()}
		{/if}
	</EmptyState>
{:else}
	<!-- Two titled lists, so the gap of sections between them rather than the page's own. -->
	<div class="flex flex-col gap-6">
		{@render list(m.papers_own(), own)}
		{@render list(m.papers_platform(), platform)}
	</div>
{/if}

{#if generating}
	<GenerateDialog topics={data.topics} onclosed={() => (generating = false)} />
{/if}
