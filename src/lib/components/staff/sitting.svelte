<script lang="ts">
	import BackButton from '#lib/components/app/back-button.svelte';
	import Day from '#lib/components/app/day.svelte';
	import { setRunner } from '#lib/components/runner/context.js';
	import Review from '#lib/components/runner/review.svelte';
	import * as Avatar from '#lib/components/ui/avatar/index.js';
	import * as Card from '#lib/components/ui/card/index.js';
	import { initials } from '#lib/initials.js';
	import type { RunQuestion } from '#lib/items/run.js';
	import type { StaffRole } from '#lib/navigation.js';
	import { m } from '#lib/paraglide/messages.js';
	import type { SittingRead } from '#lib/server/staff.js';
	import MarkPaperAnswer from './mark-paper-answer.svelte';

	/**
	 * A student's sitting of an assessment as the classroom's staff read it:
	 * every question with the answer that was handed in, how it was marked,
	 * and the right answer under each one that fell short. The student is
	 * never shown those, and is shown the rest only once the results are
	 * released.
	 *
	 * A teacher marks here the answers that are theirs to mark, and the page it
	 * is on answers with the form action `mark`. A manager reads them.
	 */
	let { role, data }: { role: StaffRole; data: SittingRead } = $props();

	setRunner({
		imageUrl: (path) => (path ? data.imageBase + path : undefined),
		theirs: true
	});
</script>

{#snippet marker(question: RunQuestion, share: number | null)}
	{@const outOf = question.marks ?? 1}
	<MarkPaperAnswer
		questionId={question.id}
		{outOf}
		marks={share === null ? null : Math.round(share * outOf * 2) / 2}
	/>
{/snippet}

<Review
	paper
	run={data.review.run}
	answers={data.review.answers}
	marked={data.review.marked}
	rightAnswers={data.review.rightAnswers}
	marker={role === 'teacher' ? marker : undefined}
>
	{#snippet lead()}
		<Card.Root class="flex-row items-center gap-3 p-4">
			<Avatar.Root>
				<Avatar.Fallback>{initials(data.student.name)}</Avatar.Fallback>
			</Avatar.Root>
			<div class="grid min-w-0 leading-snug">
				<span class="truncate font-semibold">{data.student.name}</span>
				<Day
					at={data.review.submittedAt}
					time
					say={(day) => m.assessment_handed_in_on({ day })}
					class="text-xs text-muted-foreground"
				/>
			</div>
		</Card.Root>
	{/snippet}
	{#snippet actions()}
		<BackButton href={data.back} label={m.nav_back_to({ name: data.review.run.paper.title })} />
	{/snippet}
</Review>
