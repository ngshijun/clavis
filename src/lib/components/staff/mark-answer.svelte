<script lang="ts">
	import { settle } from '#lib/components/rows/feedback.js';
	import { option } from '#lib/components/runner/styles.js';
	import * as ToggleGroup from '#lib/components/ui/toggle-group/index.js';
	import { postAction } from '#lib/form-actions.js';
	import { TEACHER_MARKS, type TeacherMark } from '#lib/items/payload.js';
	import { m } from '#lib/paraglide/messages.js';
	import { cn } from '#lib/utils.js';

	/**
	 * The mark a teacher gives an answer: none, half or the whole of the
	 * question's one mark. Pressing one gives it, and pressing another gives
	 * that instead. The page it is on answers with the form action `mark`.
	 */
	let {
		questionId,
		marks
	}: {
		questionId: string;
		/** The mark the answer has; null for one that waits. */
		marks: number | null;
	} = $props();

	const LABELS: Record<TeacherMark, () => string> = {
		0: m.mark_none,
		0.5: m.mark_half,
		1: m.mark_full
	};

	/** The mark on its way to be stored, shown as given until the page answers. */
	let sent = $state<TeacherMark>();
	const shown = $derived(sent ?? marks);

	async function give(mark: TeacherMark) {
		// One at a time, and the mark it has is not given again.
		if (sent !== undefined || mark === marks) return;
		sent = mark;
		const body = new FormData();
		body.set('questionId', questionId);
		body.set('marks', String(mark));
		try {
			await settle(await postAction('?/mark', body));
		} finally {
			sent = undefined;
		}
	}
</script>

<ToggleGroup.Root
	type="single"
	spacing={2}
	aria-label={m.mark_label()}
	class="flex w-full gap-2"
	bind:value={
		() => (shown === null ? '' : String(shown)),
		(value) => {
			// Pressing the mark it has would take it away, and a marked answer stays marked.
			if (value) void give(Number(value) as TeacherMark);
		}
	}
>
	{#each TEACHER_MARKS as mark (mark)}
		<ToggleGroup.Item
			value={String(mark)}
			class={cn(option, 'min-w-0 flex-1 justify-center text-center font-semibold')}
		>
			{LABELS[mark]()}
		</ToggleGroup.Item>
	{/each}
</ToggleGroup.Root>
