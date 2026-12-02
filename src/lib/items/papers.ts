/**
 * What an assessment paper's pages work out without asking the database: how
 * a number of questions is shared between the difficulties, and where a
 * student's one sitting of a paper stands.
 */
import { DIFFICULTIES, type Difficulty } from './payload.js';

/** The shares of a paper's questions that are low, medium and high: whole percentages that come to 100. */
export type PaperMix = Record<Difficulty, number>;

/** MOE's own mix for a primary paper: Rendah 5, Sederhana 3, Tinggi 2. */
export const DEFAULT_MIX: PaperMix = { low: 50, medium: 30, high: 20 };

export const MAX_PAPER_TITLE_CHARS = 120;
export const MIN_PAPER_MINUTES = 5;
export const MAX_PAPER_MINUTES = 180;
export const MAX_PAPER_QUESTIONS = 100;

/** Whether three shares are a mix: none below nothing, and 100 between them. */
export function isMix(mix: PaperMix): boolean {
	return (
		DIFFICULTIES.every((difficulty) => Number.isInteger(mix[difficulty]) && mix[difficulty] >= 0) &&
		DIFFICULTIES.reduce((sum, difficulty) => sum + mix[difficulty], 0) === 100
	);
}

/**
 * How many of `count` questions a mix asks for at each difficulty. The
 * questions left over once each share is rounded down go to the difficulties
 * with the largest remainders, as the database shares them out
 * (`generate_paper`).
 */
export function shareOut(count: number, mix: PaperMix): Record<Difficulty, number> {
	const exact = DIFFICULTIES.map((difficulty) => ({
		difficulty,
		share: mix[difficulty],
		whole: Math.floor((count * mix[difficulty]) / 100),
		rest: ((count * mix[difficulty]) / 100) % 1
	}));
	let left = count - exact.reduce((sum, each) => sum + each.whole, 0);
	const shared = Object.fromEntries(exact.map((each) => [each.difficulty, each.whole]));
	for (const each of exact.toSorted((a, b) => b.rest - a.rest || b.share - a.share)) {
		if (left <= 0) break;
		shared[each.difficulty] += 1;
		left -= 1;
	}
	return shared as Record<Difficulty, number>;
}

/**
 * How many questions a draw would come to: what is asked for, as far as the
 * pool has it. A difficulty the pool is short of is made up from the others.
 */
export function drawable(count: number, available: Record<Difficulty, number>): number {
	return Math.min(
		count,
		DIFFICULTIES.reduce((sum, difficulty) => sum + available[difficulty], 0)
	);
}

/** Where a student's one sitting of a paper stands. */
export type SittingState = 'to-start' | 'sitting' | 'handed-in';

export function sittingState(sitting: {
	startedAt: string | null;
	submittedAt: string | null;
}): SittingState {
	if (sitting.submittedAt) return 'handed-in';
	return sitting.startedAt ? 'sitting' : 'to-start';
}

/** A length of time as a clock counts it down: 1:05:09, 12:30, 0:07. */
export function clock(milliseconds: number): string {
	const seconds = Math.max(0, Math.ceil(milliseconds / 1000));
	const pad = (value: number) => String(value).padStart(2, '0');
	const hours = Math.floor(seconds / 3600);
	const minutes = Math.floor((seconds % 3600) / 60);
	return hours > 0
		? `${hours}:${pad(minutes)}:${pad(seconds % 60)}`
		: `${minutes}:${pad(seconds % 60)}`;
}
