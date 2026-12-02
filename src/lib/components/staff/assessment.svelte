<script lang="ts">
	import { enhance } from '$app/forms';
	import EllipsisIcon from '@lucide/svelte/icons/ellipsis';
	import FileTextIcon from '@lucide/svelte/icons/file-text';
	import Trash2Icon from '@lucide/svelte/icons/trash-2';
	import { toast } from 'svelte-sonner';
	import Day from '#lib/components/app/day.svelte';
	import IconButton from '#lib/components/app/icon-button.svelte';
	import ListCard from '#lib/components/app/list-card.svelte';
	import PersonRow from '#lib/components/app/person-row.svelte';
	import RecordHeader from '#lib/components/app/record-header.svelte';
	import StatStrip from '#lib/components/app/stat-strip.svelte';
	import { settle } from '#lib/components/rows/feedback.js';
	import { TO_MARK } from '#lib/components/runner/review.svelte';
	import * as AlertDialog from '#lib/components/ui/alert-dialog/index.js';
	import { Badge } from '#lib/components/ui/badge/index.js';
	import { Button } from '#lib/components/ui/button/index.js';
	import * as DropdownMenu from '#lib/components/ui/dropdown-menu/index.js';
	import { Spinner } from '#lib/components/ui/spinner/index.js';
	import { isLate } from '#lib/items/assignments.js';
	import { sittingState } from '#lib/items/papers.js';
	import { markFigure } from '#lib/items/run.js';
	import { classroomPaperPath, sittingPath, type StaffRole } from '#lib/navigation.js';
	import { m } from '#lib/paraglide/messages.js';
	import { resolvePath } from '#lib/paths.js';
	import type { Classroom } from '#lib/server/classrooms.js';
	import type { AssessmentRead } from '#lib/server/staff.js';

	/**
	 * One assessment as the classroom's staff follow it: the paper, how many
	 * have handed it in and how much waits to be marked, and every student it
	 * was given to. A student who has handed in leads to their sitting, where
	 * it is read and marked. A teacher releases the results, which is when the
	 * students are shown how they did, and can delete the assessment; the
	 * page it is on answers with the form actions `release` and `delete`.
	 */
	let { role, data }: { role: StaffRole; data: AssessmentRead & { classroom: Classroom } } =
		$props();

	const assessment = $derived(data.assessment);
	const paper = $derived(assessment.paper);
	const teaches = $derived(role === 'teacher');

	const handedIn = $derived(data.rows.filter((row) => row.submittedAt));
	const toMark = $derived(handedIn.reduce((sum, row) => sum + row.toMark, 0));

	let releasing = $state(false);
	let confirmingRelease = $state(false);
	let confirming = $state(false);
	let deleting = $state(false);
</script>

{#snippet actions()}
	<Button
		variant="outline"
		href={resolvePath(classroomPaperPath(role, data.classroom.id, paper.id))}
	>
		<FileTextIcon data-icon="inline-start" />
		{m.assessment_view_paper()}
	</Button>
	{#if teaches}
		{#if !assessment.releasedAt}
			<Button disabled={handedIn.length === 0} onclick={() => (confirmingRelease = true)}>
				{m.assessment_release()}
			</Button>
		{/if}
		<DropdownMenu.Root>
			<DropdownMenu.Trigger>
				{#snippet child({ props })}
					<IconButton variant="outline" size="icon" label={m.action_more()} {...props}>
						<EllipsisIcon />
					</IconButton>
				{/snippet}
			</DropdownMenu.Trigger>
			<DropdownMenu.Content align="end">
				<DropdownMenu.Group>
					<DropdownMenu.Item variant="destructive" onSelect={() => (confirming = true)}>
						<Trash2Icon />
						{m.menu_delete()}
					</DropdownMenu.Item>
				</DropdownMenu.Group>
			</DropdownMenu.Content>
		</DropdownMenu.Root>
	{/if}
{/snippet}

<RecordHeader name={paper.title} {actions}>
	{#snippet detail()}
		{m.count_questions({ count: paper.questionCount })} ·
		{m.count_marks({ count: paper.marks })} ·
		{m.count_minutes({ count: paper.durationMinutes })} ·
		<Day
			at={assessment.assignedAt}
			say={(day) =>
				assessment.assignedBy
					? m.assignment_assigned_by({ day, name: assessment.assignedBy })
					: m.assignment_assigned({ day })}
		/>
	{/snippet}
</RecordHeader>

<StatStrip
	stats={[
		{ label: m.assessment_handed_in(), value: handedIn.length, of: data.rows.length },
		{ label: m.marking_title(), value: toMark },
		{ label: m.assignment_stat_due(), day: assessment.dueAt ?? undefined },
		{ label: m.assessment_results(), day: assessment.releasedAt ?? undefined }
	]}
/>

<ListCard label={m.section_students()}>
	{#each data.rows as each (each.id)}
		{@const state = sittingState(each)}
		<PersonRow
			name={each.name}
			href={state === 'handed-in'
				? `${resolvePath(sittingPath(role, data.classroom.id, assessment.id, each.id))}${each.toMark > 0 ? `#${TO_MARK}` : ''}`
				: undefined}
			holdsChevron
		>
			{#snippet detail()}
				{#if each.submittedAt}
					<Day at={each.submittedAt} time say={(day) => m.assessment_handed_in_on({ day })} />
				{:else if each.startedAt}
					<Day at={each.startedAt} time say={(day) => m.assessment_started_on({ day })} />
				{:else}
					{m.assessment_not_started()}
				{/if}
			{/snippet}
			{#snippet tail()}
				{#if each.submittedAt && isLate(each.submittedAt, assessment.dueAt)}
					<Badge variant="outline">{m.assignment_late()}</Badge>
				{/if}
				{#if each.toMark > 0}
					<Badge class="bg-accent text-accent-foreground">
						{m.marking_answers({ count: each.toMark })}
					</Badge>
				{/if}
				{#if each.score}
					<span class="w-16 text-end font-semibold tabular-nums">
						<span class="sr-only">
							{m.stars_score({ marks: markFigure(each.score.marks), total: each.score.total })}
						</span>
						<span aria-hidden="true">{markFigure(each.score.marks)}/{each.score.total}</span>
					</span>
				{:else}
					<span class="w-16 text-end text-muted-foreground" aria-hidden="true">—</span>
				{/if}
			{/snippet}
		</PersonRow>
	{/each}
</ListCard>

{#if teaches}
	<AlertDialog.Root bind:open={confirmingRelease}>
		<AlertDialog.Content>
			<AlertDialog.Header>
				<AlertDialog.Title>{m.assessment_release_title()}</AlertDialog.Title>
				<AlertDialog.Description>
					{toMark > 0
						? m.assessment_release_unmarked({ count: toMark })
						: m.assessment_release_description()}
				</AlertDialog.Description>
			</AlertDialog.Header>
			<form
				method="POST"
				action="?/release"
				use:enhance={() => {
					releasing = true;
					return async ({ result }) => {
						try {
							if (await settle(result)) toast.success(m.assessment_released_toast());
						} finally {
							releasing = false;
							confirmingRelease = false;
						}
					};
				}}
			>
				<AlertDialog.Footer>
					<AlertDialog.Cancel type="button" disabled={releasing}>
						{m.action_cancel()}
					</AlertDialog.Cancel>
					<Button type="submit" disabled={releasing}>
						{#if releasing}
							<Spinner data-icon="inline-start" />
						{/if}
						{m.assessment_release()}
					</Button>
				</AlertDialog.Footer>
			</form>
		</AlertDialog.Content>
	</AlertDialog.Root>

	<AlertDialog.Root bind:open={confirming}>
		<!-- It opens with the focus on Cancel, as every alert does: a delete is never one Return away. -->
		<AlertDialog.Content>
			<AlertDialog.Header>
				<AlertDialog.Title>{m.assessment_delete_title()}</AlertDialog.Title>
				<AlertDialog.Description>
					{m.assessment_delete_description({ paper: paper.title })}
				</AlertDialog.Description>
			</AlertDialog.Header>
			<form
				method="POST"
				action="?/delete"
				use:enhance={() => {
					deleting = true;
					return async ({ result }) => {
						try {
							if (result.type === 'redirect') {
								toast.success(m.assessment_deleted({ paper: paper.title }));
							}
							// Deleted, it leads back to the classroom's overview, where it is no longer listed.
							await settle(result);
						} finally {
							deleting = false;
							confirming = false;
						}
					};
				}}
			>
				<AlertDialog.Footer>
					<AlertDialog.Cancel type="button" disabled={deleting}>
						{m.action_cancel()}
					</AlertDialog.Cancel>
					<!-- Asked for by name and confirmed here, so the plain default button rather than a red one. -->
					<Button type="submit" disabled={deleting}>
						{#if deleting}
							<Spinner data-icon="inline-start" />
						{/if}
						{m.action_delete()}
					</Button>
				</AlertDialog.Footer>
			</form>
		</AlertDialog.Content>
	</AlertDialog.Root>
{/if}
