<script lang="ts">
	import Day from '#lib/components/app/day.svelte';
	import { TO_MARK } from '#lib/components/runner/review.svelte';
	import * as Avatar from '#lib/components/ui/avatar/index.js';
	import { Badge } from '#lib/components/ui/badge/index.js';
	import * as Card from '#lib/components/ui/card/index.js';
	import { initials } from '#lib/initials.js';
	import { sessionPath, type StaffRole } from '#lib/navigation.js';
	import { m } from '#lib/paraglide/messages.js';
	import { resolvePath } from '#lib/paths.js';
	import type { Unmarked } from '#lib/server/run.js';

	/**
	 * The practice with an answer waiting for a teacher's mark, the longest
	 * waiting first. Each opens the session at the answer, where a teacher
	 * marks it. It is drawn only while something waits.
	 */
	let {
		role,
		sessions,
		classroomNames
	}: {
		/** Whose pages the sessions open on. */
		role: StaffRole;
		/** Never empty. */
		sessions: Unmarked[];
		/** The names of the classrooms, by id, when the dashboard sums up several. */
		classroomNames: Map<string, string> | undefined;
	} = $props();
</script>

<Card.Root size="sm">
	<Card.Header>
		<Card.Title>{m.marking_title()}</Card.Title>
		<Card.Action>
			<Badge>{sessions.length}</Badge>
		</Card.Action>
	</Card.Header>
	<Card.Content>
		<ul class="-mx-2 flex flex-col">
			{#each sessions as session (session.sessionId)}
				<li>
					<a
						href="{resolvePath(
							sessionPath(role, session.classroomId, session.studentId, session.sessionId)
						)}#{TO_MARK}"
						class="flex items-start gap-2.5 rounded-lg px-2 py-1.5 outline-none hover:bg-muted focus-visible:ring-[3px] focus-visible:ring-ring/50"
					>
						<Avatar.Root class="size-8">
							<Avatar.Fallback class="text-xs">{initials(session.studentName)}</Avatar.Fallback>
						</Avatar.Root>
						<span class="flex min-w-0 flex-1 flex-col leading-tight">
							<span class="truncate">
								<span class="font-medium">{session.studentName}</span>
								{#if classroomNames}
									<span class="text-xs text-muted-foreground">
										· {classroomNames.get(session.classroomId)}
									</span>
								{/if}
							</span>
							<span class="truncate text-xs text-muted-foreground">
								<Day at={session.completedAt} time /> · {session.topicName} · {session.stageName}
							</span>
						</span>
						<span class="shrink-0 text-xs font-semibold text-accent-foreground tabular-nums">
							{m.marking_answers({ count: session.answers })}
						</span>
					</a>
				</li>
			{/each}
		</ul>
	</Card.Content>
</Card.Root>
