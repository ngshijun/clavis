<script lang="ts">
	import Segmented from '#lib/components/app/segmented.svelte';
	import { Textarea } from '#lib/components/ui/textarea/index.js';
	import { MARKING_LABELS } from '#lib/items/kinds.js';
	import { MARKINGS, type Marking, type ShortAnswerPayload } from '#lib/items/payload.js';
	import { m } from '#lib/paraglide/messages.js';
	import { getEditor } from '../editor.svelte.js';
	import ChipsField from '../fields/chips-field.svelte';
	import FormField from '../fields/form-field.svelte';

	/**
	 * A Short Answer: who marks it, and what it is marked against. Marked by
	 * its key, that is every spelling that counts as right; marked by a
	 * teacher, a model answer for the teacher to mark against.
	 */
	let { payload = $bindable() }: { payload: ShortAnswerPayload } = $props();

	const editor = getEditor();
	const id = $props.id();

	const marking = $derived<Marking>(payload.marking ?? 'key');
	const markings = MARKINGS.map((value) => ({ value, label: MARKING_LABELS[value]() }));

	/** Starts the answer again for the other way of marking. What every type has stays. */
	function setMarking(next: Marking) {
		if (next === marking) return;
		const kept = {
			type: payload.type,
			question: payload.question,
			...(payload.image_path ? { image_path: payload.image_path } : {}),
			...(payload.tip ? { tip: payload.tip } : {})
		};
		payload =
			next === 'teacher'
				? { ...kept, marking: 'teacher', model_answer: '' }
				: { ...kept, accepted_answers: [] };
	}

	const answersError = $derived(editor.issue('accepted_answers'));
	const modelError = $derived(editor.issue('model_answer'));
</script>

<FormField label={m.practice_marked()}>
	<!-- A block of its own, so the control keeps its width in a column that stretches its children. -->
	<div>
		<Segmented
			label={m.practice_marked()}
			options={markings}
			bind:value={() => marking, setMarking}
		/>
	</div>
</FormField>

{#if payload.marking === 'teacher'}
	<FormField
		label={m.practice_model_answer()}
		for="{id}-model"
		hint={m.practice_model_answer_hint()}
		error={modelError}
	>
		<Textarea
			id="{id}-model"
			bind:value={payload.model_answer}
			aria-invalid={modelError ? true : undefined}
			class="min-h-20"
		/>
	</FormField>
{:else}
	<FormField
		label={m.practice_accepted_answers()}
		hint={m.practice_short_answer_hint()}
		error={answersError}
	>
		<ChipsField
			bind:values={payload.accepted_answers}
			addLabel={m.practice_add_answer()}
			invalid={answersError !== undefined}
		/>
	</FormField>
{/if}
