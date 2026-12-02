<script lang="ts">
	import { enhance } from '$app/forms';
	import EllipsisIcon from '@lucide/svelte/icons/ellipsis';
	import LockIcon from '@lucide/svelte/icons/lock';
	import RefreshCwIcon from '@lucide/svelte/icons/refresh-cw';
	import SendIcon from '@lucide/svelte/icons/send';
	import Trash2Icon from '@lucide/svelte/icons/trash-2';
	import XIcon from '@lucide/svelte/icons/x';
	import { toast } from 'svelte-sonner';
	import Day from '#lib/components/app/day.svelte';
	import IconButton from '#lib/components/app/icon-button.svelte';
	import ListCard from '#lib/components/app/list-card.svelte';
	import ListRow from '#lib/components/app/list-row.svelte';
	import RecordHeader from '#lib/components/app/record-header.svelte';
	import DueBadge from '#lib/components/assignments/due-badge.svelte';
	import AssignPaperDialog from '#lib/components/papers/assign-paper-dialog.svelte';
	import PaperQuestion from '#lib/components/papers/paper-question.svelte';
	import { settle } from '#lib/components/rows/feedback.js';
	import { setRunner } from '#lib/components/runner/context.js';
	import PassageView from '#lib/components/runner/passage-view.svelte';
	import * as Alert from '#lib/components/ui/alert/index.js';
	import * as AlertDialog from '#lib/components/ui/alert-dialog/index.js';
	import { Badge } from '#lib/components/ui/badge/index.js';
	import { Button } from '#lib/components/ui/button/index.js';
	import * as DropdownMenu from '#lib/components/ui/dropdown-menu/index.js';
	import { Spinner } from '#lib/components/ui/spinner/index.js';
	import { postAction } from '#lib/form-actions.js';
	import { assessmentPath, type StaffRole } from '#lib/navigation.js';
	import { m } from '#lib/paraglide/messages.js';
	import { resolvePath } from '#lib/paths.js';
	import type { Classroom } from '#lib/server/classrooms.js';
	import type { PaperRead } from '#lib/server/staff.js';

	/**
	 * One paper as a classroom's staff read it: how much it holds, where it
	 * has been given out in the classroom, and every question with its right
	 * answer. A teacher gives it out from here. A paper drawn for the
	 * classroom can have a question swapped for another like it, or taken out,
	 * and can be deleted, until it is given out; a ready-made one is read as
	 * it is. The page it is on answers a teacher with the form actions
	 * `assign`, `swap`, `remove` and `delete`.
	 */
	let { role, data }: { role: StaffRole; data: PaperRead & { classroom: Classroom } } = $props();

	const paper = $derived(data.paper);
	setRunner({ imageUrl: (path) => (path ? paper.imageBase + path : undefined), key: true });

	const marks = $derived(paper.questions.reduce((sum, question) => sum + question.marks, 0));
	const own = $derived(paper.classroomId !== null);
	const teaches = $derived(role === 'teacher');
	/** Whether the paper can still be changed: the classroom's own, and not given out. */
	const open = $derived(teaches && own && !paper.givenOut);
	const assignable = $derived(teaches && paper.questions.length > 0 && data.students.length > 0);
	const topicName = (id: string) => data.topics.find((topic) => topic.id === id)?.name;

	let assigning = $state(false);
	let confirming = $state(false);
	let deleting = $state(false);
	/** The question a change is on its way for. */
	let changing = $state<string>();

	async function change(action: 'swap' | 'remove', questionId: string) {
		if (changing) return;
		changing = questionId;
		try {
			const form = new FormData();
			form.set('questionId', questionId);
			await settle(await postAction(`?/${action}`, form));
		} finally {
			changing = undefined;
		}
	}
</script>

{#snippet actions()}
	{#if assignable}
		<Button onclick={() => (assigning = true)}>
			<SendIcon data-icon="inline-start" />
			{m.assignment_assign()}
		</Button>
	{/if}
	{#if open}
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
		{m.count_questions({ count: paper.questions.length })} ·
		{m.count_marks({ count: marks })} ·
		{m.count_minutes({ count: paper.durationMinutes })}
	{/snippet}
</RecordHeader>

{#if data.assessments.length > 0}
	<ListCard title={m.paper_given_out()} count={data.assessments.length}>
		{#each data.assessments as assessment (assessment.id)}
			{@const done = assessment.sittings.filter((sitting) => sitting.submittedAt).length}
			<ListRow
				title={m.assessment_handed_in_of({ done, count: assessment.sittings.length })}
				href={resolvePath(assessmentPath(role, data.classroom.id, assessment.id))}
			>
				{#snippet detail()}
					<Day at={assessment.assignedAt} say={(day) => m.assignment_assigned({ day })} />
				{/snippet}
				{#snippet tail()}
					{#if assessment.releasedAt}
						<Badge variant="secondary">{m.assessment_released()}</Badge>
					{:else if assessment.dueAt && done < assessment.sittings.length}
						<DueBadge dueAt={assessment.dueAt} />
					{/if}
				{/snippet}
			</ListRow>
		{/each}
	</ListCard>
{:else if own && paper.givenOut}
	<Alert.Root>
		<LockIcon />
		<Alert.Title>{m.paper_given_out()}</Alert.Title>
		<Alert.Description>{m.paper_given_out_note()}</Alert.Description>
	</Alert.Root>
{/if}

<!-- Held to the width a question reads well at, in the middle of a wider page. -->
<div class="mx-auto flex w-full max-w-3xl flex-col gap-4">
	{#each paper.questions as question, index (question.id)}
		{@const passage = question.passageId ? paper.passages[question.passageId] : undefined}
		<!-- A passage stands before the first of its questions, which are sat together. -->
		{#if passage && paper.questions[index - 1]?.passageId !== passage.id}
			<PassageView
				title={passage.title}
				body={passage.body}
				imageUrl={passage.imagePath ? paper.imageBase + passage.imagePath : undefined}
			/>
		{/if}
		<PaperQuestion {question} topic={topicName(question.topicId)}>
			{#snippet actions()}
				{#if open}
					<span class="flex items-center">
						<IconButton
							variant="ghost"
							label={m.paper_swap_question()}
							disabled={changing !== undefined}
							onclick={() => change('swap', question.id)}
						>
							{#if changing === question.id}
								<Spinner />
							{:else}
								<RefreshCwIcon />
							{/if}
						</IconButton>
						<IconButton
							variant="ghost"
							label={m.paper_remove_question()}
							disabled={changing !== undefined || paper.questions.length === 1}
							onclick={() => change('remove', question.id)}
						>
							<XIcon />
						</IconButton>
					</span>
				{/if}
			{/snippet}
		</PaperQuestion>
	{/each}
</div>

{#if assigning}
	<AssignPaperDialog
		paper={{
			id: paper.id,
			title: paper.title,
			questionCount: paper.questions.length,
			marks,
			minutes: paper.durationMinutes
		}}
		students={data.students}
		onclosed={() => (assigning = false)}
	/>
{/if}

{#if open}
	<AlertDialog.Root bind:open={confirming}>
		<!-- It opens with the focus on Cancel, as every alert does: a delete is never one Return away. -->
		<AlertDialog.Content>
			<AlertDialog.Header>
				<AlertDialog.Title>{m.row_delete_title({ name: paper.title })}</AlertDialog.Title>
				<AlertDialog.Description>{m.paper_delete_description()}</AlertDialog.Description>
			</AlertDialog.Header>
			<form
				method="POST"
				action="?/delete"
				use:enhance={() => {
					deleting = true;
					return async ({ result }) => {
						try {
							if (result.type === 'redirect') {
								toast.success(m.paper_deleted({ name: paper.title }));
							}
							// Deleted, it leads back to the classroom's papers, where it is no longer listed.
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
