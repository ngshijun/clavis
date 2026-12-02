import { describe, expect, it } from 'vitest';
import type { CandidateQuestion } from './import.js';
import { planPaperImport, poolOf, type PoolStored } from './paper-import.js';
import type { ShortAnswerPayload } from './payload.js';

const short = (question: string): ShortAnswerPayload => ({
	type: 'short_answer',
	question,
	accepted_answers: ['yes']
});

const filed = (
	question: string,
	pool: string,
	marks = 1,
	passage: string | null = null
): CandidateQuestion => ({
	payload: short(question),
	difficulty: 'medium',
	passage,
	learningPoints: [],
	filed: { pool, marks }
});

/** A pool that holds the questions given, each under the id beside it. */
const holding = (questions: Record<string, string> = {}): PoolStored => ({
	questions: Object.values(questions).map(short),
	ids: Object.keys(questions),
	passages: []
});

const rain = { title: 'Rain', body: 'It rains.', image_path: null };

describe('planPaperImport', () => {
	it('adds each question to the pool it is filed in, and to the paper in the workbook’s order', () => {
		const plan = planPaperImport(
			{
				passages: [],
				questions: [filed('One?', 'a', 2), filed('Two?', 'b'), filed('Three?', 'a', 3)]
			},
			new Map([
				['a', holding()],
				['b', holding()]
			]),
			[]
		);
		expect(plan.pools.map(({ pool, plan: gained }) => [pool, gained.questions])).toEqual([
			['a', [expect.objectContaining({ marks: 2 }), expect.objectContaining({ marks: 3 })]],
			['b', [expect.objectContaining({ marks: 1 })]]
		]);
		expect(plan.order).toEqual([
			{ pool: 0, row: 0 },
			{ pool: 1, row: 0 },
			{ pool: 0, row: 1 }
		]);
		expect(plan).toMatchObject({ pooled: 0, duplicates: 0 });
		expect(plan.kept.questions).toHaveLength(3);
	});

	it('takes a question the pool already holds as the pool has it, and adds it to no pool', () => {
		const plan = planPaperImport(
			{ passages: [], questions: [filed('Old?', 'a', 5), filed('New?', 'a')] },
			new Map([['a', holding({ stored: 'Old?' })]]),
			[]
		);
		expect(plan.pools[0].plan.questions.map((each) => each.payload.question)).toEqual(['New?']);
		expect(plan.order).toEqual([{ stored: 'stored' }, { pool: 0, row: 0 }]);
		expect(plan).toMatchObject({ pooled: 1, duplicates: 0 });
		// Posted back all the same: the import plans again from what the pool holds then.
		expect(plan.kept.questions.map((each) => each.payload.question)).toEqual(['Old?', 'New?']);
	});

	it('leaves out a question the paper already has, and the repeat of an earlier row', () => {
		const plan = planPaperImport(
			{
				passages: [],
				questions: [filed('Held?', 'a'), filed('Twice?', 'a'), filed('twice?', 'a')]
			},
			new Map([['a', holding({ held: 'Held?' })]]),
			['held']
		);
		expect(plan.order).toEqual([{ pool: 0, row: 0 }]);
		expect(plan).toMatchObject({ pooled: 0, duplicates: 2 });
		expect(plan.kept.questions.map((each) => each.payload.question)).toEqual(['Twice?']);
	});

	it('tells the same words in two pools apart', () => {
		const plan = planPaperImport(
			{ passages: [], questions: [filed('Same?', 'a'), filed('Same?', 'b')] },
			new Map([
				['a', holding()],
				['b', holding({ stored: 'Same?' })]
			]),
			[]
		);
		expect(plan.order).toEqual([{ pool: 0, row: 0 }, { stored: 'stored' }]);
	});

	it('makes a passage in the pool its questions are filed in, and keeps it to post back', () => {
		const plan = planPaperImport(
			{ passages: [rain], questions: [filed('Alone?', 'a'), filed('Wet?', 'b', 1, 'rain')] },
			new Map([
				['a', holding()],
				['b', holding()]
			]),
			[]
		);
		expect(plan.pools.map(({ plan: gained }) => gained.passages)).toEqual([[], [rain]]);
		expect(plan.pools[1].plan.questions[0].place).toEqual({ created: 0 });
		expect(plan.kept.passages).toEqual([rain]);
	});

	it('refuses a question that is filed in no pool it was given', () => {
		expect(() =>
			planPaperImport({ passages: [], questions: [filed('One?', 'a')] }, new Map(), [])
		).toThrow();
	});
});

describe('poolOf', () => {
	it('is a question’s own pool, and for a passage the pool of its questions', () => {
		const wet = filed('Wet?', 'b', 1, 'rain');
		const candidates = { passages: [rain], questions: [filed('Alone?', 'a'), wet] };
		expect(poolOf(candidates, wet)).toBe('b');
		expect(poolOf(candidates, rain)).toBe('b');
	});
});
