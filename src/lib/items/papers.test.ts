import { describe, expect, it } from 'vitest';
import { clock, DEFAULT_MIX, drawable, isMix, shareOut, sittingState } from './papers.js';

describe('shareOut', () => {
	it('shares a count by the mix', () => {
		expect(shareOut(20, DEFAULT_MIX)).toEqual({ low: 10, medium: 6, high: 4 });
	});

	it('gives what is left over to the largest remainders', () => {
		// 3.5, 2.1 and 1.4: one is left, and low has the largest remainder.
		expect(shareOut(7, DEFAULT_MIX)).toEqual({ low: 4, medium: 2, high: 1 });
		// 0.5, 0.3, 0.2: the one question is a low one.
		expect(shareOut(1, DEFAULT_MIX)).toEqual({ low: 1, medium: 0, high: 0 });
	});

	it('breaks a tie of remainders by the larger share', () => {
		expect(shareOut(1, { low: 25, medium: 50, high: 25 })).toEqual({ low: 0, medium: 1, high: 0 });
	});

	it('always comes to the count', () => {
		for (let count = 1; count <= 100; count += 1) {
			const shared = shareOut(count, { low: 34, medium: 33, high: 33 });
			expect(shared.low + shared.medium + shared.high).toBe(count);
		}
	});
});

describe('isMix', () => {
	it('is three whole shares of 100', () => {
		expect(isMix(DEFAULT_MIX)).toBe(true);
		expect(isMix({ low: 100, medium: 0, high: 0 })).toBe(true);
		expect(isMix({ low: 50, medium: 30, high: 30 })).toBe(false);
		expect(isMix({ low: 120, medium: -20, high: 0 })).toBe(false);
		expect(isMix({ low: 33.4, medium: 33.3, high: 33.3 })).toBe(false);
	});
});

describe('drawable', () => {
	it('is what is asked for, as far as the pool has it', () => {
		expect(drawable(10, { low: 20, medium: 5, high: 0 })).toBe(10);
		expect(drawable(10, { low: 3, medium: 2, high: 1 })).toBe(6);
	});
});

describe('sittingState', () => {
	it('follows the sitting from start to hand-in', () => {
		expect(sittingState({ startedAt: null, submittedAt: null })).toBe('to-start');
		expect(sittingState({ startedAt: '2026-01-01T00:00:00Z', submittedAt: null })).toBe('sitting');
		expect(
			sittingState({ startedAt: '2026-01-01T00:00:00Z', submittedAt: '2026-01-01T00:30:00Z' })
		).toBe('handed-in');
	});
});

describe('clock', () => {
	it('counts down in minutes and seconds, with hours when there are any', () => {
		expect(clock(65_000)).toBe('1:05');
		expect(clock(3_909_000)).toBe('1:05:09');
		expect(clock(6_500)).toBe('0:07');
		expect(clock(-5)).toBe('0:00');
	});
});
