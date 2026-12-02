<script lang="ts">
	import { untrack } from 'svelte';
	import { SvelteSet } from 'svelte/reactivity';
	import { enhance } from '$app/forms';
	import { toast } from 'svelte-sonner';
	import FormRefusal from '#lib/components/app/form-refusal.svelte';
	import Segmented from '#lib/components/app/segmented.svelte';
	import { settleForm } from '#lib/components/rows/feedback.js';
	import { Button } from '#lib/components/ui/button/index.js';
	import { Checkbox } from '#lib/components/ui/checkbox/index.js';
	import * as Dialog from '#lib/components/ui/dialog/index.js';
	import * as Field from '#lib/components/ui/field/index.js';
	import { Input } from '#lib/components/ui/input/index.js';
	import { Spinner } from '#lib/components/ui/spinner/index.js';
	import { dateField, endOfDay } from '#lib/dates.js';
	import { m } from '#lib/paraglide/messages.js';

	/**
	 * A paper being given out: to the whole class or to chosen students, with
	 * or without a due date. It says that the paper is then no longer changed,
	 * since that is the one thing giving it out cannot take back. It posts to
	 * the page's `assign` action.
	 *
	 * Mounted while it is needed and unmounted once it has closed.
	 *
	 * A 26px dialog with an 8px inset, so the pane of students has 18px
	 * corners; it insets 8px in turn, which leaves 10px for a row.
	 */
	let {
		paper,
		students,
		onclosed
	}: {
		paper: { id: string; title: string; questionCount: number; marks: number; minutes: number };
		/** Every student of the classroom. */
		students: { id: string; name: string }[];
		onclosed: () => void;
	} = $props();

	let open = $state(true);
	let submitting = $state(false);
	let refusal = $state<string | null>(null);

	let to = $state<'class' | 'chosen'>('class');
	// Choosing starts from everyone, as the dialog was opened.
	const ticked = new SvelteSet(untrack(() => students.map((student) => student.id)));
	const given = $derived(
		to === 'class' ? students : students.filter((student) => ticked.has(student.id))
	);

	let due = $state('');
	let dueError = $state<string>();
	/** The moment the chosen day ends where the teacher is; undefined when it has already ended. */
	function dueMoment(): Date | undefined {
		const end = endOfDay(due);
		return end && end.getTime() > Date.now() ? end : undefined;
	}
</script>

<Dialog.Root bind:open onOpenChangeComplete={(isOpen) => !isOpen && onclosed()}>
	<Dialog.Content class="max-h-[calc(100svh-2rem)] gap-2 overflow-y-auto p-2 sm:max-w-lg">
		<Dialog.Header class="px-4 pe-10 pt-4">
			<span class="text-xs font-semibold text-primary">{m.assessment_kicker()}</span>
			<Dialog.Title class="leading-snug">{paper.title}</Dialog.Title>
			<Dialog.Description>
				{m.count_questions({ count: paper.questionCount })} ·
				{m.count_marks({ count: paper.marks })} ·
				{m.count_minutes({ count: paper.minutes })}
			</Dialog.Description>
		</Dialog.Header>

		<form
			method="POST"
			action="?/assign"
			use:enhance={({ formData, cancel }) => {
				if (due) {
					const moment = dueMoment();
					if (!moment) {
						dueError = m.assignment_due_past();
						cancel();
						return;
					}
					formData.set('dueAt', moment.toISOString());
				}
				const count = given.length;
				submitting = true;
				return async ({ result }) => {
					const refused = await settleForm(result);
					submitting = false;
					if (refused) {
						refusal = refused.message;
						return;
					}
					toast.success(m.assignment_assigned_toast({ count }));
					open = false;
				};
			}}
		>
			<input type="hidden" name="paperId" value={paper.id} />
			{#each given as student (student.id)}
				<input type="hidden" name="studentId" value={student.id} />
			{/each}

			<Field.FieldGroup class="px-4 py-2">
				<FormRefusal message={refusal} />
				<Field.FieldSet>
					<Field.FieldLegend variant="label">{m.assignment_to()}</Field.FieldLegend>
					<Segmented
						label={m.assignment_to()}
						class="self-start"
						options={[
							{ value: 'class', label: m.assignment_whole_class() },
							{ value: 'chosen', label: m.assignment_chosen() }
						]}
						bind:value={to}
					/>
					{#if to === 'chosen'}
						<ul
							class="-mx-2 flex max-h-64 flex-col gap-1 overflow-y-auto rounded-2xl bg-background p-2"
						>
							{#each students as student (student.id)}
								<li>
									<label
										class="flex min-h-11 cursor-pointer items-center gap-3 rounded-lg bg-card px-3 py-2"
									>
										<Checkbox
											checked={ticked.has(student.id)}
											onCheckedChange={(on) => {
												if (on) ticked.add(student.id);
												else ticked.delete(student.id);
											}}
										/>
										<span class="min-w-0 flex-1 truncate font-medium">{student.name}</span>
									</label>
								</li>
							{/each}
						</ul>
					{/if}
				</Field.FieldSet>

				<Field.Field data-invalid={dueError ? true : undefined}>
					<Field.FieldLabel for="assessment-due">
						{m.assignment_due_label()}
						<span class="font-normal text-muted-foreground">· {m.assignment_optional()}</span>
					</Field.FieldLabel>
					<Input
						id="assessment-due"
						type="date"
						class="w-auto self-start"
						min={dateField(new Date())}
						aria-invalid={dueError ? true : undefined}
						bind:value={due}
						oninput={() => (dueError = undefined)}
					/>
					{#if dueError}
						<Field.FieldError>{dueError}</Field.FieldError>
					{:else}
						<Field.FieldDescription>{m.assessment_due_hint()}</Field.FieldDescription>
					{/if}
				</Field.Field>
			</Field.FieldGroup>

			<Dialog.Footer class="px-4 pt-2 pb-4">
				<Button
					type="button"
					variant="outline"
					disabled={submitting}
					onclick={() => (open = false)}
				>
					{m.action_cancel()}
				</Button>
				<Button type="submit" disabled={submitting || given.length === 0}>
					{#if submitting}
						<Spinner data-icon="inline-start" />
					{/if}
					{m.assignment_submit({ count: given.length })}
				</Button>
			</Dialog.Footer>
		</form>
	</Dialog.Content>
</Dialog.Root>
