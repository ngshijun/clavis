import { standingOf } from './progress.js';
import { starsOf, type Stars } from './stars.js';

/**
 * What a student's own statistics say of their practice in a classroom:
 * where they stand on a stage, how fast they have been, and how much they
 * have done since a moment. Like the stars, none of it is stored.
 */

interface Session {
	marks: number;
	total: number;
	completedAt: string;
	/** The time it took, in seconds; null for one that was not timed. */
	seconds: number | null;
}

/**
 * The fastest time of some sessions, in seconds; null when none counts. Only
 * a timed session that earned every star does: speed counts once the answers
 * are right, so nobody is fast by tapping through wrong ones. The database
 * holds the classroom's and the platform's fastest to the same rule.
 */
export function fastestOf(sessions: Session[]): number | null {
	return sessions.reduce<number | null>(
		(fastest, { marks, total, seconds }) =>
			seconds !== null && starsOf(marks, total) === 3 && (fastest === null || seconds < fastest)
				? seconds
				: fastest,
		null
	);
}

/** A student's figures on one stage. Each is null where there is nothing to tell. */
export interface StageFigures {
	/** The stars of their best session. */
	stars: Stars | null;
	/** How many times they have finished it. */
	attempts: number | null;
	/** What their latest session scored. */
	latest: { marks: number; total: number } | null;
	/** Their fastest time, in seconds. */
	fastest: number | null;
}

/** A student's figures on a stage, from their finished sessions of it, the latest first. */
export function stageFiguresOf(sessions: Session[]): StageFigures {
	const standing = standingOf(sessions);
	if (!standing) return { stars: null, attempts: null, latest: null, fastest: null };

	return {
		stars: standing.stars,
		attempts: standing.attempts,
		latest: sessions[0],
		fastest: fastestOf(sessions)
	};
}

/** How many sessions were finished since a moment, over some stages, by the stage's id. */
export function practisedSince(attempts: Record<string, Session[]>, since: number): number {
	return Object.values(attempts)
		.flat()
		.filter((session) => Date.parse(session.completedAt) >= since).length;
}

/**
 * Rows in the order of one of their figures, the smallest first or the
 * largest. A row with no figure goes last whichever way the rest run, and
 * rows that tie keep the order they were given in.
 */
export function sortedBy<Row>(
	rows: Row[],
	figure: (row: Row) => number | null,
	descending: boolean
): Row[] {
	return rows.toSorted((a, b) => {
		const [x, y] = [figure(a), figure(b)];
		if (x === null || y === null) return Number(x === null) - Number(y === null);
		return descending ? y - x : x - y;
	});
}

/** A length of time as a clock shows it: 0:47, 1:12, and 1:02:05 from an hour on. */
export function timeFigure(seconds: number): string {
	const pad = (part: number) => String(part).padStart(2, '0');
	const [hours, minutes] = [Math.floor(seconds / 3600), Math.floor((seconds % 3600) / 60)];
	return `${hours > 0 ? `${hours}:${pad(minutes)}` : minutes}:${pad(seconds % 60)}`;
}
