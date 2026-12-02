<script lang="ts">
	import Cover from '#lib/components/app/cover.svelte';
	import CoverCard from '#lib/components/app/cover-card.svelte';
	import { subjectInitial } from '#lib/initials.js';
	import { m } from '#lib/paraglide/messages.js';
	import type { AssessmentSubject } from '#lib/server/papers.js';

	/**
	 * One subject, as the way into its assessments: its cover, its name, and
	 * how many papers it has and how many questions its pools hold.
	 */
	let {
		subject,
		gradeName,
		href
	}: {
		subject: AssessmentSubject;
		/** The grade level the subject is in, which its name often repeats. */
		gradeName: string;
		href: string;
	} = $props();
</script>

<CoverCard {href} name={subject.name}>
	{#snippet cover()}
		<Cover id={subject.id} coverUrl={subject.coverUrl} class="aspect-video w-full text-6xl">
			{subjectInitial(subject.name, gradeName)}
		</Cover>
	{/snippet}

	<div class="-mt-1.5 flex flex-col gap-0.5 text-muted-foreground">
		<span>{m.count_papers({ count: subject.paperCount })}</span>
		{#if subject.questionCount > 0}
			<span class="font-medium text-foreground">
				{m.pool_question_count({ count: subject.questionCount })}
			</span>
		{:else}
			<span>{m.pool_no_questions()}</span>
		{/if}
	</div>
</CoverCard>
