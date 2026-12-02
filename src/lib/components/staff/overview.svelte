<script lang="ts">
	import ClipboardListIcon from '@lucide/svelte/icons/clipboard-list';
	import PlusIcon from '@lucide/svelte/icons/plus';
	import Day from '#lib/components/app/day.svelte';
	import EmptyState from '#lib/components/app/empty-state.svelte';
	import ListCard from '#lib/components/app/list-card.svelte';
	import PageToolbar from '#lib/components/app/page-toolbar.svelte';
	import PersonRow from '#lib/components/app/person-row.svelte';
	import AssignDialog from '#lib/components/assignments/assign-dialog.svelte';
	import DueBadge from '#lib/components/assignments/due-badge.svelte';
	import WorkRow from '#lib/components/assignments/work-row.svelte';
	import PaperRow from '#lib/components/papers/paper-row.svelte';
	import { TO_MARK } from '#lib/components/runner/review.svelte';
	import { stopsOf } from '#lib/components/runner/stage-path.svelte';
	import { Badge } from '#lib/components/ui/badge/index.js';
	import { Button } from '#lib/components/ui/button/index.js';
	import { Progress } from '#lib/components/ui/progress/index.js';
	import { byDue } from '#lib/items/assignments.js';
	import { workOf } from '#lib/items/work.js';
	import {
		assessmentPath,
		assignmentPath,
		sessionPath,
		sittingPath,
		type StaffRole
	} from '#lib/navigation.js';
	import { m } from '#lib/paraglide/messages.js';
	import { resolvePath } from '#lib/paths.js';
	import type { Classroom } from '#lib/server/classrooms.js';
	import type { OverviewRead } from '#lib/server/staff.js';

	/**
	 * A classroom's first page for its staff: what waits there for a
	 * teacher's mark, then what has been assigned, stages to practise and
	 * papers to sit, and how far each has got. One is in progress until every
	 * student it was given to has done it. A teacher assigns more practice from
	 * here, and gives a paper out from the paper itself; a manager reads it.
	 * The page it is on answers a teacher with the form action `assign`.
	 */
	let { role, data }: { role: StaffRole; data: OverviewRead & { classroom: Classroom } } = $props();

	// Only a teacher assigns, and with no student to give it to, or no stage to give, there is nothing to assign.
	const assignable = $derived(
		role === 'teacher' && data.students.length > 0 && data.topics.length > 0
	);
	let assigning = $state(false);

	const work = $derived([
		...workOf(data.assignments, stopsOf(data.topics)).map(({ assignment, stop }) => ({
			kind: 'practice' as const,
			assignment,
			stop,
			done: assignment.students.filter((student) => student.doneAt).length,
			count: assignment.students.length
		})),
		...data.assessments.map((assignment) => ({
			kind: 'paper' as const,
			assignment,
			done: assignment.sittings.filter((sitting) => sitting.submittedAt).length,
			count: assignment.sittings.length
		}))
	]);

	/** The sittings that hold an answer a teacher has yet to mark, the longest handed in first. */
	const sittingsToMark = $derived(
		data.assessments
			.flatMap((assessment) =>
				assessment.sittings.flatMap((sitting) => {
					const student = data.students.find((each) => each.id === sitting.studentId);
					return sitting.toMark > 0 && sitting.submittedAt && student
						? [{ assessment, student, toMark: sitting.toMark, submittedAt: sitting.submittedAt }]
						: [];
				})
			)
			.sort((a, b) => Date.parse(a.submittedAt) - Date.parse(b.submittedAt))
	);
	const toMark = $derived(data.toMark.length + sittingsToMark.length);
	const open = $derived(
		work.filter((each) => each.done < each.count).sort((a, b) => byDue(a.assignment, b.assignment))
	);
	const finished = $derived(work.filter((each) => each.done === each.count));
</script>

{#snippet row(each: (typeof work)[number])}
	{@const { assignment, done, count } = each}
	{#snippet detail()}
		<Day at={assignment.assignedAt} say={(day) => m.assignment_assigned({ day })} />
	{/snippet}
	{#snippet tail()}
		{#if each.kind === 'paper' && each.assignment.releasedAt}
			<Badge variant="secondary">{m.assessment_released()}</Badge>
		{:else if done === count}
			<Badge variant="secondary">{m.assignment_everyone_done()}</Badge>
		{:else if assignment.dueAt}
			<DueBadge dueAt={assignment.dueAt} />
		{/if}
		<Progress value={done} max={count} class="h-2 w-20" aria-hidden="true" />
		<span class="w-24 text-end text-muted-foreground tabular-nums">
			{m.assignment_done_of({ done, count })}
		</span>
	{/snippet}
	{#if each.kind === 'paper'}
		<PaperRow
			paper={each.assignment.paper}
			href={resolvePath(assessmentPath(role, data.classroom.id, assignment.id))}
			{detail}
			{tail}
		/>
	{:else}
		<WorkRow
			stop={each.stop}
			done={done === count}
			href={resolvePath(assignmentPath(role, data.classroom.id, assignment.id))}
			{detail}
			{tail}
		/>
	{/if}
{/snippet}

{#snippet assign()}
	<Button onclick={() => (assigning = true)}>
		<PlusIcon data-icon="inline-start" />
		{m.assignment_assign()}
	</Button>
{/snippet}

{#if assignable}
	<PageToolbar>{@render assign()}</PageToolbar>
{/if}

{#if work.length === 0 && toMark === 0}
	<EmptyState
		icon={ClipboardListIcon}
		title={m.assignment_none_title()}
		description={role === 'teacher' ? m.assignment_none_teacher() : m.assignment_none_manager()}
	>
		{#if assignable}
			{@render assign()}
		{/if}
	</EmptyState>
{:else}
	<!-- Titled lists, so the gap of sections between them rather than the page's own. -->
	<div class="flex flex-col gap-6">
		{#if toMark > 0}
			<ListCard title={m.marking_title()} count={toMark}>
				{#each data.toMark as session (session.sessionId)}
					<PersonRow
						name={session.studentName}
						href="{resolvePath(
							sessionPath(role, data.classroom.id, session.studentId, session.sessionId)
						)}#{TO_MARK}"
					>
						{#snippet detail()}
							{session.topicName} · {session.stageName} ·
							<Day at={session.completedAt} time say={(day) => m.assignment_finished_on({ day })} />
						{/snippet}
						{#snippet tail()}
							<Badge class="bg-accent text-accent-foreground">
								{m.marking_answers({ count: session.answers })}
							</Badge>
						{/snippet}
					</PersonRow>
				{/each}
				{#each sittingsToMark as { assessment, student, toMark: answers, submittedAt } (`${assessment.id}:${student.id}`)}
					<PersonRow
						name={student.name}
						href="{resolvePath(
							sittingPath(role, data.classroom.id, assessment.id, student.id)
						)}#{TO_MARK}"
					>
						{#snippet detail()}
							{assessment.paper.title} ·
							<Day at={submittedAt} time say={(day) => m.assessment_handed_in_on({ day })} />
						{/snippet}
						{#snippet tail()}
							<Badge class="bg-accent text-accent-foreground">
								{m.marking_answers({ count: answers })}
							</Badge>
						{/snippet}
					</PersonRow>
				{/each}
			</ListCard>
		{/if}
		{#if open.length > 0}
			<ListCard title={m.assignment_in_progress()} count={open.length}>
				{#each open as each (each.assignment.id)}
					{@render row(each)}
				{/each}
			</ListCard>
		{/if}
		{#if finished.length > 0}
			<ListCard title={m.assignment_finished()} count={finished.length}>
				{#each finished as each (each.assignment.id)}
					{@render row(each)}
				{/each}
			</ListCard>
		{/if}
	</div>
{/if}

{#if assigning}
	<AssignDialog
		topics={data.topics}
		students={data.students}
		standings={data.standings}
		onclosed={() => (assigning = false)}
	/>
{/if}
