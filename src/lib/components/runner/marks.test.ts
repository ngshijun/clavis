import { describe, expect, it } from 'vitest';
import type { MarkedQuestion } from '#lib/items/run.js';
import { markOf, shownOn } from './marks.js';

const marked = (given: Partial<MarkedQuestion>): MarkedQuestion => ({
	question_id: 'q1',
	correct: 0,
	total: 1,
	right: [],
	marks: 0,
	tips: [],
	...given
});

describe('markOf', () => {
	it('goes by the share of the mark that was earned', () => {
		expect(markOf(marked({ correct: 1, marks: 1 }), true)).toBe('right');
		expect(markOf(marked({ correct: 2, total: 3, marks: 0.6667 }), true)).toBe('part');
		expect(markOf(marked({ correct: 0, total: 3, marks: 0 }), true)).toBe('wrong');
		// What could not be marked at all earned nothing.
		expect(markOf(marked({ total: 0 }), true)).toBe('wrong');
	});

	it('calls an answer that was not given left out, not wrong', () => {
		expect(markOf(marked({}), false)).toBe('none');
	});

	it('says an answer waits until a teacher has marked it, and then what the teacher gave', () => {
		expect(markOf(marked({ marks: null }), true)).toBe('waiting');
		expect(markOf(marked({ correct: 1, marks: 1 }), true)).toBe('right');
		expect(markOf(marked({ marks: 0.5 }), true)).toBe('part');
		expect(markOf(marked({ marks: 0 }), true)).toBe('wrong');
	});
});

describe('shownOn', () => {
	it('draws a mark on an answer that is right, wrong or right in parts', () => {
		for (const result of [
			marked({ correct: 1, marks: 1 }),
			marked({ marks: 0 }),
			marked({ correct: 2, total: 3, marks: 0.6667 })
		]) {
			expect(shownOn(result, markOf(result, true))).toBe(result);
		}
	});

	it('draws nothing on one that waits, or that a teacher found half right', () => {
		for (const result of [marked({ marks: null }), marked({ marks: 0.5 })]) {
			expect(shownOn(result, markOf(result, true))).toBeUndefined();
		}
	});
});
