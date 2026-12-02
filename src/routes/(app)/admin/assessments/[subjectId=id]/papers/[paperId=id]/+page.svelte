<script lang="ts">
	import { flip } from 'svelte/animate';
	import { enhance } from '$app/forms';
	import { invalidateAll } from '$app/navigation';
	import EllipsisIcon from '@lucide/svelte/icons/ellipsis';
	import ListChecksIcon from '@lucide/svelte/icons/list-checks';
	import LockIcon from '@lucide/svelte/icons/lock';
	import PencilIcon from '@lucide/svelte/icons/pencil';
	import PlusIcon from '@lucide/svelte/icons/plus';
	import Trash2Icon from '@lucide/svelte/icons/trash-2';
	import UploadIcon from '@lucide/svelte/icons/upload';
	import XIcon from '@lucide/svelte/icons/x';
	import { dragHandleZone } from 'svelte-dnd-action';
	import EmptyState from '#lib/components/app/empty-state.svelte';
	import IconButton from '#lib/components/app/icon-button.svelte';
	import RecordHeader from '#lib/components/app/record-header.svelte';
	import PaperFormDialog from '#lib/components/papers/paper-form-dialog.svelte';
	import QuestionPicker from '#lib/components/papers/question-picker.svelte';
	import ImportDialog from '#lib/components/practice/import-dialog.svelte';
	import PassageIcon from '#lib/components/practice/passage-icon.svelte';
	import QuestionLine from '#lib/components/practice/question-line.svelte';
	import DragHandle from '#lib/components/rows/drag-handle.svelte';
	import { settle } from '#lib/components/rows/feedback.js';
	import { FLIP_MS, saveOrder } from '#lib/components/rows/reorder.js';
	import * as Alert from '#lib/components/ui/alert/index.js';
	import * as AlertDialog from '#lib/components/ui/alert-dialog/index.js';
	import { Button } from '#lib/components/ui/button/index.js';
	import * as Card from '#lib/components/ui/card/index.js';
	import * as DropdownMenu from '#lib/components/ui/dropdown-menu/index.js';
	import { Spinner } from '#lib/components/ui/spinner/index.js';
	import { postAction } from '#lib/form-actions.js';
	import { MAX_PAPER_QUESTIONS } from '#lib/items/papers.js';
	import { itemSummary } from '#lib/items/text.js';
	import { paperTemplatePath } from '#lib/navigation.js';
	import { m } from '#lib/paraglide/messages.js';
	import { resolvePath } from '#lib/paths.js';
	import type { PageProps } from './$types';

	/**
	 * A platform paper: what it is called and how long it allows, and its
	 * questions in the order they are sat. They are picked from the subject's
	 * pool or uploaded as a workbook, which adds them to the pool as well, put
	 * in order by dragging and taken out again; each change is saved at once. Questions on one passage are sat together, where the
	 * first of them stands. Once the paper has been given out in a classroom
	 * it is no longer changed, so everyone sits the same paper.
	 */
	let { data }: PageProps = $props();

	const paper = $derived(data.paper);
	const open = $derived(!paper.givenOut);

	// The order on screen follows a drag at once and goes back to the stored one when the page reloads.
	let questions = $derived(paper.questions);
	const marks = $derived(paper.questions.reduce((sum, question) => sum + question.marks, 0));

	/** The pool's questions that the paper does not hold. */
	const unpicked = $derived(
		data.pool.filter((each) => !paper.questions.some((question) => question.id === each.id))
	);
	const full = $derived(paper.questions.length >= MAX_PAPER_QUESTIONS);

	let picking = $state(false);
	let uploading = $state(false);
	let editing = $state(false);
	let saving = $state(false);

	/** Makes the paper's questions the ones named, in that order, and answers whether it did. */
	async function setQuestions(ids: string[]): Promise<boolean> {
		saving = true;
		try {
			const form = new FormData();
			for (const id of ids) form.append('ids', id);
			return await settle(await postAction('?/questions', form));
		} finally {
			saving = false;
		}
	}

	const add = (ids: string[]) =>
		setQuestions([...paper.questions.map((question) => question.id), ...ids]);
	const remove = (id: string) =>
		setQuestions(paper.questions.flatMap((question) => (question.id === id ? [] : question.id)));

	let confirming = $state(false);
	let deleting = $state(false);
</script>

{#snippet upload()}
	<Button variant="outline" disabled={full} onclick={() => (uploading = true)}>
		<UploadIcon data-icon="inline-start" />
		{m.paper_upload()}
	</Button>
{/snippet}

{#snippet actions()}
	{#if open}
		{@render upload()}
		<Button disabled={full || data.pool.length === 0} onclick={() => (picking = true)}>
			<PlusIcon data-icon="inline-start" />
			{m.paper_add_questions()}
		</Button>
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
					<DropdownMenu.Item onSelect={() => (editing = true)}>
						<PencilIcon />
						{m.menu_edit()}
					</DropdownMenu.Item>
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

{#if !open}
	<Alert.Root>
		<LockIcon />
		<Alert.Title>{m.paper_given_out()}</Alert.Title>
		<Alert.Description>{m.paper_given_out_note()}</Alert.Description>
	</Alert.Root>
{/if}

{#if paper.questions.length === 0}
	<EmptyState
		icon={ListChecksIcon}
		title={m.practice_no_questions_yet()}
		description={data.pool.length === 0
			? m.paper_pool_empty_description()
			: m.paper_empty_description()}
	>
		{#if open}
			{@render upload()}
			{#if data.pool.length > 0}
				<Button onclick={() => (picking = true)}>
					<PlusIcon data-icon="inline-start" />
					{m.paper_add_questions()}
				</Button>
			{/if}
		{/if}
	</EmptyState>
{:else}
	<!-- A 22px card with an 8px inset, so a row has 14px corners. -->
	<Card.Root class="gap-1 rounded-3xl p-2">
		<ol
			aria-label={m.paper_questions_of({ name: paper.title })}
			class="flex flex-col gap-0.5"
			use:dragHandleZone={{
				items: questions,
				type: 'paper-questions',
				flipDurationMs: FLIP_MS,
				dragDisabled: !open,
				dropTargetStyle: {}
			}}
			onconsider={(event) => (questions = event.detail.items)}
			onfinalize={(event) => {
				questions = event.detail.items;
				saveOrder({ kind: 'paper-question' }, paper.questions, questions).then(
					(saved) => saved || (questions = paper.questions)
				);
			}}
		>
			{#each questions as question, index (question.id)}
				{@const text = itemSummary(question.payload)}
				<li
					class="group/row flex items-start gap-1 rounded-xl p-1 hover:bg-background"
					animate:flip={{ duration: FLIP_MS }}
				>
					{#if open}
						<DragHandle label={m.row_reorder({ name: text })} class="mt-1" />
					{/if}
					<span class="flex min-w-0 flex-1 items-start gap-2.5 py-1 ps-1.5">
						<QuestionLine
							position={index + 1}
							type={question.payload.type}
							difficulty={question.difficulty}
							{text}
							picture={question.payload.image_path
								? paper.imageBase + question.payload.image_path
								: undefined}
						/>
					</span>
					<span class="flex shrink-0 items-center gap-2 self-center ps-2">
						{#if question.passageId}
							<span class="flex items-center gap-1.5 text-xs text-muted-foreground">
								<PassageIcon />
								<span class="max-w-40 truncate max-sm:hidden">
									{paper.passages[question.passageId]?.title}
								</span>
							</span>
						{/if}
						<span class="w-16 text-end text-sm font-semibold tabular-nums">
							{m.count_marks({ count: question.marks })}
						</span>
						{#if open}
							<IconButton
								variant="ghost"
								label={m.paper_remove_question()}
								disabled={saving}
								class="shrink-0 rounded-lg focus-visible:opacity-100 pointer-fine:opacity-0 pointer-fine:group-hover/row:opacity-100"
								onclick={() => remove(question.id)}
							>
								<XIcon />
							</IconButton>
						{/if}
					</span>
				</li>
			{/each}
		</ol>
	</Card.Root>
{/if}

{#if picking}
	<QuestionPicker
		topics={data.topics}
		pool={unpicked}
		imageBase={paper.imageBase}
		adding={saving}
		onadd={add}
		onclosed={() => (picking = false)}
	/>
{/if}

{#if uploading}
	<ImportDialog
		words={{
			title: m.paper_upload_title(),
			description: m.paper_upload_description({ paper: paper.title }),
			duplicates: m.paper_upload_duplicates_hint(),
			newPoints: m.paper_upload_new_points_hint(),
			problems: m.paper_upload_problems_hint(),
			none: m.paper_upload_done_none()
		}}
		template={resolvePath(paperTemplatePath(paper.subjectId))}
		onimported={invalidateAll}
		onclosed={() => (uploading = false)}
	/>
{/if}

{#if editing}
	<PaperFormDialog {paper} onclosed={() => (editing = false)} />
{/if}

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
						// Deleted, it leads back to the subject, where the paper is no longer listed.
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
