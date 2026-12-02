<script lang="ts">
	import { onDestroy, onMount, untrack } from 'svelte';
	import { beforeNavigate, invalidate } from '$app/navigation';
	import ClockIcon from '@lucide/svelte/icons/clock';
	import { refusal, settle, toastError } from '#lib/components/rows/feedback.js';
	import * as Card from '#lib/components/ui/card/index.js';
	import { postAction } from '#lib/form-actions.js';
	import { clock } from '#lib/items/papers.js';
	import type { Answers, PaperRun } from '#lib/items/run.js';
	import { ACCOUNT } from '#lib/navigation.js';
	import { m } from '#lib/paraglide/messages.js';
	import { cn } from '#lib/utils.js';
	import { setRunner } from './context.js';
	import Runner from './runner.svelte';
	import { note } from './styles.js';

	/**
	 * A paper being sat: every question in turn, against the clock. The
	 * answers are kept as they are given, so a page that is closed or loaded
	 * again comes back to them with the clock where it then stands. The paper
	 * is handed in by the student, or for them when the time is up. Nothing is
	 * marked here: how they did is read once the results are released.
	 *
	 * The page it is on keeps the answers with the form action `save` and
	 * takes them in with `submit`.
	 */
	let {
		run,
		kept,
		millisecondsLeft,
		imageBase
	}: {
		/** Never empty: a paper with no question is not sat. */
		run: PaperRun;
		/** The answers kept so far. */
		kept: Answers;
		/** How long is left, as the page was loaded. */
		millisecondsLeft: number;
		/** What a picture's path is appended to, to get its URL. */
		imageBase: string;
	} = $props();

	setRunner({ imageUrl: (path) => (path ? imageBase + path : undefined) });

	// The sitting starts from what was kept, and is the page's own from then on.
	let answers = $state<Answers>(untrack(() => kept));
	/** The answers as they are posted, to be kept or handed in. */
	const posted = $derived(
		JSON.stringify(
			Object.entries(answers).map(([question_id, answer]) => ({ question_id, ...answer }))
		)
	);

	/** The time left under this much is said to be running out. */
	const LOW = 5 * 60_000;
	// Counted from the moment the page had it, by a clock that a change to the device's own cannot move.
	const ends = performance.now() + untrack(() => millisecondsLeft);
	let left = $state(untrack(() => millisecondsLeft));

	let handingIn = $state(false);
	let handedIn = false;

	/** Hands the paper in. The page then reads the sitting again, as handed in. */
	async function handIn() {
		if (handingIn || handedIn) return;
		handingIn = true;
		clearTimeout(waiting);
		try {
			const body = new FormData();
			body.set('answers', posted);
			const result = await postAction('?/submit', body);
			handedIn = result.type === 'success';
			// A handed-in paper is no longer among what the sidebar counts as to do.
			if (handedIn) void invalidate(ACCOUNT);
			await settle(result);
		} finally {
			handingIn = false;
		}
	}

	onMount(() => {
		const tick = setInterval(() => {
			left = ends - performance.now();
			// When the time is up the paper hands itself in, with whatever it holds.
			if (left <= 0) {
				clearInterval(tick);
				void handIn();
			}
		}, 250);
		return () => clearInterval(tick);
	});

	/** The answers as they were last kept. */
	let last = $state(untrack(() => posted));
	/** Whether the last try to keep them failed. */
	let failed = $state(false);
	/** Whether the answers as they stand have been kept. */
	const saved = $derived(failed ? 'failed' : posted === last ? 'saved' : 'saving');
	let waiting: ReturnType<typeof setTimeout> | undefined;

	/** Keeps the answers as they stand, unless they are kept already. */
	async function save() {
		clearTimeout(waiting);
		const now = posted;
		if (now === last || handingIn || handedIn) return;
		const body = new FormData();
		body.set('answers', now);
		const result = await postAction('?/save', body);
		if (result.type === 'success') {
			last = now;
		} else {
			failed = true;
			// A refusal is said. A connection that dropped is tried again with the next answer.
			if (result.type === 'failure') toastError(refusal(result) ?? m.error_unexpected());
		}
	}

	/** Takes an answer, and keeps it a moment later, so typing is not a save a key. */
	function answer(next: Answers) {
		answers = next;
		failed = false;
		clearTimeout(waiting);
		waiting = setTimeout(save, 1000);
	}

	// Leaving the page keeps what it holds first: the clock runs on, and the paper is come back to.
	beforeNavigate(() => void save());
	onDestroy(() => clearTimeout(waiting));
</script>

<svelte:document onvisibilitychange={() => document.hidden && void save()} />

<Runner
	{run}
	bind:answers={() => answers, answer}
	finishing={handingIn}
	onfinish={handIn}
	finish={m.sit_hand_in()}
	after={m.sit_after()}
	sure={{ title: m.sit_sure_title(), description: m.sit_sure_description() }}
>
	{#snippet lead()}
		<Card.Root class="gap-1 p-4">
			<div
				role="timer"
				aria-label={m.sit_time_left()}
				class={cn(
					'flex items-center gap-2 px-2 text-3xl leading-none font-extrabold tracking-tight tabular-nums',
					left < LOW ? 'text-destructive' : 'text-primary'
				)}
			>
				<ClockIcon class="size-6" strokeWidth={2.5} aria-hidden="true" />
				{clock(left)}
			</div>
			<span class={note} aria-live="polite">
				{#if saved === 'failed'}
					{m.sit_not_saved()}
				{:else if saved === 'saving'}
					{m.sit_saving()}
				{:else}
					{m.sit_saved()}
				{/if}
			</span>
		</Card.Root>
	{/snippet}
</Runner>
