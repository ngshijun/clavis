import type { MarkedQuestion } from '#lib/items/run.js';

/** How a question was marked, as a pupil is told it. `waiting` is one a teacher has yet to mark. */
export type Mark = 'right' | 'part' | 'wrong' | 'none' | 'waiting';

/** How one part of an answer was marked. */
export type Verdict = 'right' | 'wrong';

/** What an answer area is told of how its answer was marked, to show it on the answer. */
export type AnswerMark = Pick<MarkedQuestion, 'correct' | 'total' | 'right'>;

/**
 * How a question was marked, by the share of its mark that was earned. One
 * the pupil put nothing into is not wrong: it was left out.
 */
export function markOf(marked: MarkedQuestion, answered: boolean): Mark {
	if (marked.marks === null) return 'waiting';
	if (!answered) return 'none';
	if (marked.marks === 1) return 'right';
	return marked.marks > 0 ? 'part' : 'wrong';
}

/**
 * What is drawn on an answer itself of how it was marked. Nothing is drawn
 * on one that waits, nor on one a teacher found half right: it has one part,
 * and that part is neither right nor wrong.
 */
export function shownOn(marked: MarkedQuestion, mark: Mark): AnswerMark | undefined {
	return mark === 'waiting' || (mark === 'part' && marked.total === 1) ? undefined : marked;
}

/** The verdict on an answer of one part: the whole of it is right or it is wrong. */
export function wholeVerdict(mark: AnswerMark | undefined): Verdict | undefined {
	if (!mark) return undefined;
	return mark.total > 0 && mark.correct === mark.total ? 'right' : 'wrong';
}

/** The verdict on one part of an answer, by what the answer names the part by. */
export function partVerdict(
	mark: AnswerMark | undefined,
	key: string | number
): Verdict | undefined {
	if (!mark) return undefined;
	return mark.right.includes(String(key)) ? 'right' : 'wrong';
}
