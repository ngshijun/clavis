<script lang="ts">
	import FormDialog from '#lib/components/app/form-dialog.svelte';
	import * as Field from '#lib/components/ui/field/index.js';
	import { Input } from '#lib/components/ui/input/index.js';
	import {
		MAX_PAPER_MINUTES,
		MAX_PAPER_TITLE_CHARS,
		MIN_PAPER_MINUTES
	} from '#lib/items/papers.js';
	import { m } from '#lib/paraglide/messages.js';

	/**
	 * What a paper is called and how long it allows, for a new platform paper
	 * or one being changed. It posts to the page's `save` action.
	 *
	 * Mounted while it is needed and unmounted once it has closed.
	 */
	let {
		paper,
		onclosed
	}: {
		/** The paper being changed; null to make one. */
		paper: { title: string; durationMinutes: number } | null;
		onclosed: () => void;
	} = $props();
</script>

<FormDialog
	title={paper ? m.paper_edit_title() : m.paper_new_title()}
	description={m.paper_form_description()}
	action="?/save"
	submit={paper ? m.action_save() : m.paper_create()}
	{onclosed}
>
	{#snippet fields(errors)}
		<Field.Field data-invalid={errors.title ? true : undefined}>
			<Field.FieldLabel for="paper-title">{m.paper_title_label()}</Field.FieldLabel>
			<Input
				id="paper-title"
				name="title"
				value={paper?.title ?? ''}
				maxlength={MAX_PAPER_TITLE_CHARS}
				autocomplete="off"
				required
				aria-invalid={errors.title ? true : undefined}
			/>
			<Field.FieldError errors={errors.title?.map((message) => ({ message }))} />
		</Field.Field>
		<Field.Field data-invalid={errors.durationMinutes ? true : undefined}>
			<Field.FieldLabel for="paper-duration">{m.paper_duration_label()}</Field.FieldLabel>
			<Input
				id="paper-duration"
				name="durationMinutes"
				type="number"
				inputmode="numeric"
				value={paper?.durationMinutes ?? 60}
				min={MIN_PAPER_MINUTES}
				max={MAX_PAPER_MINUTES}
				step={5}
				required
				class="w-28"
				aria-invalid={errors.durationMinutes ? true : undefined}
			/>
			<Field.FieldError errors={errors.durationMinutes?.map((message) => ({ message }))} />
		</Field.Field>
	{/snippet}
</FormDialog>
