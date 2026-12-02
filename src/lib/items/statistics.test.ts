import { describe, expect, it } from 'vitest';
import { fastestOf, practisedSince, sortedBy, stageFiguresOf, timeFigure } from './statistics.js';

/** A moment where the tests run, as a session records it. */
const at = (day: number, hour = 12) => new Date(2026, 9, day, hour).toISOString();
const session = (marks: number, seconds: number | null, day = 8) => ({
	marks,
	total: 10,
	completedAt: at(day),
	seconds
});

describe('fastestOf', () => {
	it('is the shortest time of the sessions that earned every star', () => {
		expect(fastestOf([session(10, 95), session(10, 72), session(10, 110)])).toBe(72);
	});

	it('passes over a faster session that fell short of every mark', () => {
		expect(fastestOf([session(9, 20), session(10, 72), session(0, 5)])).toBe(72);
	});

	it('passes over a session that was not timed', () => {
		expect(fastestOf([session(10, null), session(10, 72)])).toBe(72);
	});

	it('is nothing when no session counts', () => {
		expect(fastestOf([])).toBeNull();
		expect(fastestOf([session(9, 20), session(10, null)])).toBeNull();
	});
});

describe('stageFiguresOf', () => {
	it('tells the best stars, the attempts, the latest score and the fastest time', () => {
		// The latest first, as a page is given them.
		const sessions = [session(8, 40, 9), session(10, 72, 8), session(5, 90, 7)];
		expect(stageFiguresOf(sessions)).toEqual({
			stars: 3,
			attempts: 3,
			latest: sessions[0],
			fastest: 72
		});
	});

	it('has nothing to tell of a stage not practised', () => {
		expect(stageFiguresOf([])).toEqual({
			stars: null,
			attempts: null,
			latest: null,
			fastest: null
		});
	});
});

describe('practisedSince', () => {
	it('counts every session finished since a moment, whatever its stage', () => {
		const attempts = {
			fractions: [session(10, 72, 8), session(5, 90, 6)],
			decimals: [session(8, 40, 7)]
		};
		expect(practisedSince(attempts, Date.parse(at(7, 0)))).toBe(2);
		expect(practisedSince(attempts, Date.parse(at(9, 0)))).toBe(0);
	});
});

describe('sortedBy', () => {
	const rows = [
		{ name: 'a', figure: 3 },
		{ name: 'b', figure: null },
		{ name: 'c', figure: 1 },
		{ name: 'd', figure: 3 }
	];
	const names = (descending: boolean) =>
		sortedBy(rows, (row) => row.figure, descending).map((row) => row.name);

	it('runs from the smallest, or from the largest', () => {
		expect(names(false)).toEqual(['c', 'a', 'd', 'b']);
		expect(names(true)).toEqual(['a', 'd', 'c', 'b']);
	});

	it('leaves the rows it was given as they were', () => {
		names(false);
		expect(rows.map((row) => row.name)).toEqual(['a', 'b', 'c', 'd']);
	});
});

describe('timeFigure', () => {
	it('shows minutes and seconds, and hours once there is one', () => {
		expect(timeFigure(47)).toBe('0:47');
		expect(timeFigure(72)).toBe('1:12');
		expect(timeFigure(605)).toBe('10:05');
		expect(timeFigure(3725)).toBe('1:02:05');
	});
});
