import {
	planImport,
	titleKey,
	type CandidateQuestion,
	type Candidates,
	type ImportPlan,
	type Stored
} from './import.js';
import { contentKey } from './same.js';

/**
 * The upload of a paper, between its workbook and the database. Every
 * question of the workbook is filed in the pool of a topic: what each pool
 * gains is an import into that pool, and the paper gains the questions in the
 * workbook's order. A question a pool already holds is not added a second
 * time: the paper takes the pool's.
 */

/** What a pool holds, as an upload looks at it. `ids` are its questions' ids, each beside its question. */
export interface PoolStored extends Stored {
	ids: string[];
}

/**
 * A question the paper gains: one a pool already held, by its id, or one the
 * upload adds, by the place of its pool in the plan and its place among what
 * that pool gains.
 */
export type PaperPlace = { stored: string } | { pool: number; row: number };

export interface PaperImportPlan {
	/** What each pool a row is filed in gains, in the order the workbook first names them. */
	pools: { pool: string; plan: ImportPlan }[];
	/** The questions the paper gains, in the workbook's order. */
	order: PaperPlace[];
	/** How many of them a pool already held. */
	pooled: number;
	/** How many rows are left out: the paper has the question already, or an earlier row asks the same. */
	duplicates: number;
	/** The candidates the paper's new questions are made of, as they were given, to be posted back. */
	kept: Candidates;
}

/**
 * What uploading `candidates` adds to the pools and to a paper that holds the
 * questions `held`. `stored` is what each pool a candidate is filed in holds.
 */
export function planPaperImport(
	candidates: Candidates,
	stored: Map<string, PoolStored>,
	held: Iterable<string>
): PaperImportPlan {
	const groups = new Map<string, CandidateQuestion[]>();
	for (const question of candidates.questions) {
		const pool = question.filed?.pool;
		if (!pool || !stored.has(pool)) throw new Error('A question of a paper is filed in no pool');
		groups.set(pool, [...(groups.get(pool) ?? []), question]);
	}
	const pools = Array.from(groups, ([pool, questions]) => ({
		pool,
		plan: planImport({ passages: candidates.passages, questions }, stored.get(pool)!)
	}));

	// Each pool as the walk below needs it: where it is in the plan, what it holds, what it has gained so far.
	const state = new Map(
		pools.map(({ pool }, place) => {
			const here = stored.get(pool)!;
			return [
				pool,
				{
					place,
					ids: new Map(
						here.questions.map((payload, index) => [contentKey(payload), here.ids[index]])
					),
					gained: new Set<string>()
				}
			];
		})
	);
	const taken = new Set(held);
	const order: PaperPlace[] = [];
	const kept: CandidateQuestion[] = [];
	let pooled = 0;
	for (const question of candidates.questions) {
		const pool = state.get(question.filed!.pool)!;
		const key = contentKey(question.payload);
		const id = pool.ids.get(key);
		if (id !== undefined) {
			if (taken.has(id)) continue;
			taken.add(id);
			order.push({ stored: id });
			pooled += 1;
		} else {
			if (pool.gained.has(key)) continue;
			order.push({ pool: pool.place, row: pool.gained.size });
			pool.gained.add(key);
		}
		kept.push(question);
	}

	return {
		pools,
		order,
		pooled,
		duplicates: candidates.questions.length - kept.length,
		kept: {
			passages: candidates.passages.filter((passage) =>
				kept.some((question) => question.passage === titleKey(passage.title))
			),
			questions: kept
		}
	};
}

/**
 * The pool each row of `candidates` is filed in, a passage where its
 * questions are: where the row's pictures are stored.
 */
export function poolOf(
	candidates: Candidates,
	row: Candidates['passages'][number] | CandidateQuestion
): string | undefined {
	if ('payload' in row) return row.filed?.pool;
	const title = titleKey(row.title);
	return candidates.questions.find((question) => question.passage === title)?.filed?.pool;
}
