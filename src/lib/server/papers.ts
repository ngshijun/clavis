import type { SupabaseClient } from '@supabase/supabase-js';
import * as z from 'zod';
import type { Database } from '#lib/database.types.js';
import { imagePaths } from '#lib/item-images.js';
import type { PaperImportPlan } from '#lib/items/paper-import.js';
import { DIFFICULTIES, type Difficulty, type ItemPayload } from '#lib/items/payload.js';
import {
	MAX_PAPER_MINUTES,
	MAX_PAPER_TITLE_CHARS,
	MIN_PAPER_MINUTES,
	type PaperMix
} from '#lib/items/papers.js';
import { m } from '#lib/paraglide/messages.js';
import { discardImportPictures, type StageRows } from '#lib/server/practice.js';
import { QUESTION_IMAGES } from '#lib/server/stage-pictures.js';

type Supabase = SupabaseClient<Database>;

/**
 * Assessment papers and the pool they are made of. A topic's pool is a stage
 * of its own kind, built as a practice stage is; a paper is an ordered list
 * of pool questions with a time limit. A platform paper is put together by
 * an admin and is for every classroom of its subject; a classroom's own is
 * drawn from the pool for one of its teachers.
 */

/**
 * The SQLSTATE a paper function refuses with once the paper has been given
 * out. An upload refuses with it too when a pool is not as it was planned
 * against.
 */
const GIVEN_OUT = 'PT409';
/** The SQLSTATE a paper function refuses with when the pool has nothing to draw. */
const POOL_EMPTY = 'P0002';

// ---- The pool, topic by topic ----------------------------------------------

/** How many questions a pool holds of each difficulty. */
export type DifficultyCounts = Record<Difficulty, number>;

export interface PoolTopic {
	id: string;
	name: string;
	/** The stage that is the topic's pool. */
	poolId: string;
	counts: DifficultyCounts;
	/** How many questions the pool holds in all. */
	questionCount: number;
}

/** The topics of a subject in the curriculum's order, each with what its pool holds. */
export async function listPoolTopics(supabase: Supabase, subjectId: string): Promise<PoolTopic[]> {
	const { data, error } = await supabase
		.from('topics')
		.select('id, name, stages!inner (id, questions (difficulty))')
		.eq('subject_id', subjectId)
		.eq('stages.kind', 'pool')
		.order('display_order')
		.order('created_at');
	if (error) throw error;

	return data.map((topic) => {
		const [pool] = topic.stages;
		const counts = Object.fromEntries(
			DIFFICULTIES.map((difficulty) => [
				difficulty,
				pool.questions.filter((question) => question.difficulty === difficulty).length
			])
		) as DifficultyCounts;
		return {
			id: topic.id,
			name: topic.name,
			poolId: pool.id,
			counts,
			questionCount: pool.questions.length
		};
	});
}

/** A subject with its grade level, as a page about its assessments names it; null when there is none. */
export async function getPaperSubject(supabase: Supabase, subjectId: string) {
	const { data, error } = await supabase
		.from('subjects')
		.select('id, name, grade_levels!inner (id, name)')
		.eq('id', subjectId)
		.maybeSingle();
	if (error) throw error;
	return data && { id: data.id, name: data.name, grade: data.grade_levels };
}

export interface AssessmentSubject {
	id: string;
	name: string;
	/** Public URL of the cover image; null when there is none. */
	coverUrl: string | null;
	paperCount: number;
	/** How many questions its pools hold. */
	questionCount: number;
}

export interface AssessmentGrade {
	id: string;
	name: string;
	subjects: AssessmentSubject[];
}

/** Every subject under its grade level, with how many platform papers it has and how much its pools hold. */
export async function listAssessmentSubjects(supabase: Supabase): Promise<AssessmentGrade[]> {
	const { data, error } = await supabase
		.from('grade_levels')
		.select(
			`id, name,
			subjects (id, name, cover_image_path,
				papers (id),
				topics (stages (questions (id.count()))))`
		)
		.is('subjects.papers.classroom_id', null)
		.eq('subjects.topics.stages.kind', 'pool')
		.order('display_order')
		.order('created_at')
		.order('display_order', { referencedTable: 'subjects' })
		.order('created_at', { referencedTable: 'subjects' });
	if (error) throw error;

	const covers = supabase.storage.from('curriculum-images');
	return data.map((grade) => ({
		id: grade.id,
		name: grade.name,
		subjects: grade.subjects.map((subject) => ({
			id: subject.id,
			name: subject.name,
			coverUrl: subject.cover_image_path
				? covers.getPublicUrl(subject.cover_image_path).data.publicUrl
				: null,
			paperCount: subject.papers.length,
			questionCount: subject.topics
				.flatMap((topic) => topic.stages)
				.reduce((sum, stage) => sum + (stage.questions[0]?.count ?? 0), 0)
		}))
	}));
}

// ---- Papers ----------------------------------------------------------------

/** What a paper is called and how long it allows, as a form posts them. */
export const paperSchema = z.object({
	title: z
		.string({ error: () => m.paper_title_required() })
		.trim()
		.min(1, { error: () => m.paper_title_required() })
		.max(MAX_PAPER_TITLE_CHARS, { error: () => m.row_name_invalid() }),
	durationMinutes: z.coerce
		.number({ error: () => m.paper_duration_invalid() })
		.int({ error: () => m.paper_duration_invalid() })
		.min(MIN_PAPER_MINUTES, { error: () => m.paper_duration_invalid() })
		.max(MAX_PAPER_MINUTES, { error: () => m.paper_duration_invalid() })
});

/** A paper as a list names it. */
export interface PaperSummary {
	id: string;
	title: string;
	durationMinutes: number;
	/** Whether it is a platform paper, put together by an admin, rather than a classroom's own. */
	platform: boolean;
	questionCount: number;
	/** What the paper is out of: the marks of its questions. */
	marks: number;
	/**
	 * How many times it has been given out, as far as the reader may see:
	 * everywhere for an admin, in their own classrooms for a classroom's
	 * staff. A paper that has been given out anywhere is no longer changed.
	 */
	givenOut: number;
	createdAt: string;
}

const SUMMARY = `id, title, duration_minutes, classroom_id, created_at,
	paper_questions (questions (marks)), assessments (id.count())`;

function toSummary(row: {
	id: string;
	title: string;
	duration_minutes: number;
	classroom_id: string | null;
	created_at: string;
	paper_questions: { questions: { marks: number } }[];
	assessments: { count: number }[];
}): PaperSummary {
	return {
		id: row.id,
		title: row.title,
		durationMinutes: row.duration_minutes,
		platform: row.classroom_id === null,
		questionCount: row.paper_questions.length,
		marks: row.paper_questions.reduce((sum, each) => sum + each.questions.marks, 0),
		givenOut: row.assessments[0]?.count ?? 0,
		createdAt: row.created_at
	};
}

/** The platform papers of a subject, the latest first. */
export async function listSubjectPapers(
	supabase: Supabase,
	subjectId: string
): Promise<PaperSummary[]> {
	const { data, error } = await supabase
		.from('papers')
		.select(SUMMARY)
		.eq('subject_id', subjectId)
		.is('classroom_id', null)
		.order('created_at', { ascending: false });
	if (error) throw error;
	return data.map(toSummary);
}

/**
 * The papers a classroom can be given: its own, and the platform papers of
 * its subject that have a question. The latest first.
 */
export async function listClassroomPapers(
	supabase: Supabase,
	classroom: { id: string; subjectId: string }
): Promise<PaperSummary[]> {
	const { data, error } = await supabase
		.from('papers')
		.select(SUMMARY)
		.or(
			`classroom_id.eq.${classroom.id},and(classroom_id.is.null,subject_id.eq.${classroom.subjectId})`
		)
		.eq('assessments.classroom_id', classroom.id)
		.order('created_at', { ascending: false });
	if (error) throw error;
	return data.map(toSummary).filter((paper) => paper.questionCount > 0);
}

/** Makes an empty platform paper for a subject, as an admin, and returns its id. */
export async function createPaper(
	supabase: Supabase,
	paper: { subjectId: string; title: string; durationMinutes: number }
): Promise<string> {
	const { data, error } = await supabase
		.from('papers')
		.insert({
			subject_id: paper.subjectId,
			title: paper.title,
			duration_minutes: paper.durationMinutes
		})
		.select('id')
		.single();
	if (error) throw error;
	return data.id;
}

/**
 * Changes a paper's title and time limit. False when nothing was changed:
 * there is no such paper the caller may change, or it has been given out.
 */
export async function updatePaper(
	supabase: Supabase,
	id: string,
	paper: { title: string; durationMinutes: number }
): Promise<boolean> {
	const { data, error } = await supabase
		.from('papers')
		.update({ title: paper.title, duration_minutes: paper.durationMinutes })
		.eq('id', id)
		.select('id');
	if (error) throw error;
	return data.length > 0;
}

/** The SQLSTATE of a row that is still referred to: a paper that has been given out. */
const STILL_REFERRED = '23503';

/**
 * Deletes a paper. False when nothing was deleted: there is no such paper
 * the caller may delete, or it has been given out.
 */
export async function deletePaper(supabase: Supabase, id: string): Promise<boolean> {
	const { data, error } = await supabase.from('papers').delete().eq('id', id).select('id');
	if (error?.code === STILL_REFERRED) return false;
	if (error) throw error;
	return data.length > 0;
}

/** One question of a paper, as its staff read it: with its answer key. */
export interface PaperQuestion {
	id: string;
	/** Its place in the paper as it is served, from 1. */
	number: number;
	topicId: string;
	passageId: string | null;
	difficulty: Difficulty;
	marks: number;
	payload: ItemPayload;
}

export interface PaperPassage {
	id: string;
	title: string;
	body: string;
	imagePath: string | null;
}

export interface PaperDetail {
	id: string;
	title: string;
	durationMinutes: number;
	subjectId: string;
	/** The classroom whose own it is; null for a platform paper. */
	classroomId: string | null;
	/** Whether it has been given out anywhere the reader may see, and so is no longer changed. */
	givenOut: boolean;
	/** In the order they are served: the questions of one passage together. */
	questions: PaperQuestion[];
	/** The passages its questions stand on, by id. */
	passages: Record<string, PaperPassage>;
	/** What a picture's object path is appended to, to get its public URL. */
	imageBase: string;
}

/** A paper with its questions and their answer keys; null when there is none the caller may read. */
export async function getPaper(supabase: Supabase, paperId: string): Promise<PaperDetail | null> {
	const paper = await supabase
		.from('papers')
		.select('id, title, duration_minutes, subject_id, classroom_id, assessments (id.count())')
		.eq('id', paperId)
		.maybeSingle();
	if (paper.error) throw paper.error;
	if (!paper.data) return null;

	const questions = await supabase.rpc('get_paper_questions', { p_paper_id: paperId });
	if (questions.error) throw questions.error;

	const passageIds = [...new Set(questions.data.flatMap((row) => row.passage_id ?? []))];
	const passages = await supabase
		.from('passages')
		.select('id, title, body, image_path')
		.in('id', passageIds);
	if (passages.error) throw passages.error;

	return {
		id: paper.data.id,
		title: paper.data.title,
		durationMinutes: paper.data.duration_minutes,
		subjectId: paper.data.subject_id,
		classroomId: paper.data.classroom_id,
		givenOut: (paper.data.assessments[0]?.count ?? 0) > 0,
		questions: questions.data.map((row) => ({
			id: row.question_id,
			number: row.number,
			topicId: row.topic_id,
			passageId: row.passage_id,
			difficulty: row.difficulty,
			marks: row.marks,
			// The table's CHECK lets nothing in that is not an item payload.
			payload: row.payload as unknown as ItemPayload
		})),
		passages: Object.fromEntries(
			passages.data.map((passage) => [
				passage.id,
				{
					id: passage.id,
					title: passage.title,
					body: passage.body,
					imagePath: passage.image_path
				}
			])
		),
		imageBase: supabase.storage.from(QUESTION_IMAGES).getPublicUrl('').data.publicUrl
	};
}

/** A question of the pool, as an admin picks it for a paper. */
export type PoolQuestion = Omit<PaperQuestion, 'number'>;

/**
 * Every question of a subject's pools, topic by topic and in each pool's own
 * order, with its answer key: what an admin picks a paper's questions from.
 */
export async function getPoolQuestions(
	supabase: Supabase,
	topics: PoolTopic[]
): Promise<PoolQuestion[]> {
	const pools = await Promise.all(
		topics.map(async (topic) => {
			const { data, error } = await supabase.rpc('get_bank_questions', {
				p_stage_id: topic.poolId
			});
			if (error) throw error;
			return data.map((row): PoolQuestion => ({
				id: row.id,
				topicId: topic.id,
				passageId: row.passage_id,
				difficulty: row.difficulty,
				marks: row.marks,
				payload: row.payload as unknown as ItemPayload
			}));
		})
	);
	return pools.flat();
}

/**
 * Makes a platform paper's questions exactly the ones named, in that order.
 * False when the paper has been given out and is no longer changed.
 */
export async function setPaperQuestions(
	supabase: Supabase,
	paperId: string,
	questionIds: string[]
): Promise<boolean> {
	const { error } = await supabase.rpc('set_paper_questions', {
		p_paper_id: paperId,
		p_question_ids: questionIds
	});
	if (error?.code === GIVEN_OUT) return false;
	if (error) throw error;
	return true;
}

// ---- A platform paper, uploaded ---------------------------------------------

/** A platform paper as an upload looks at it. */
export interface PaperOutline {
	subjectId: string;
	/** Whether it has been given out, and so is no longer changed. */
	givenOut: boolean;
	/** The ids of the questions it holds. */
	held: string[];
}

/** What an upload needs to know of a platform paper; null when there is no such paper. */
export async function getPaperOutline(
	supabase: Supabase,
	paperId: string
): Promise<PaperOutline | null> {
	const { data, error } = await supabase
		.from('papers')
		.select('subject_id, assessments (id.count()), paper_questions (question_id)')
		.eq('id', paperId)
		.is('classroom_id', null)
		.maybeSingle();
	if (error) throw error;
	return (
		data && {
			subjectId: data.subject_id,
			givenOut: (data.assessments[0]?.count ?? 0) > 0,
			held: data.paper_questions.map((each) => each.question_id)
		}
	);
}

/**
 * Adds what an upload plans to the pools and to the end of a platform paper,
 * and returns how many questions the paper gained. The database does it as
 * one piece: every pool and the paper are as the upload leaves them, or
 * nothing is changed.
 *
 * `seen` is what each pool held when the plan was made. The answer is null
 * when a pool holds anything else by then, or the paper has been given out:
 * whoever calls reads them and plans again.
 *
 * `uploaded` are the pictures that were stored for the upload. Those the plan
 * came to leave out, with the rows that named them, are removed once the
 * upload is made.
 */
export async function importPaperRows(
	supabase: Supabase,
	paperId: string,
	plan: Pick<PaperImportPlan, 'pools' | 'order'>,
	seen: Map<string, StageRows>,
	uploaded: string[]
): Promise<number | null> {
	const { data, error } = await supabase.rpc('import_paper_rows', {
		p_paper_id: paperId,
		// The generated type of a jsonb argument is looser than the plan's own.
		p_pools: plan.pools.map(({ pool, plan: gained }) => ({
			stage_id: pool,
			passages: gained.passages,
			questions: gained.questions,
			seen_passages: seen.get(pool)?.passages ?? [],
			seen_questions: seen.get(pool)?.questions ?? []
		})) as never,
		p_order: plan.order
	});
	if (error?.code === GIVEN_OUT) return null;
	if (error) throw error;

	const named = imagePaths(
		plan.pools.map(({ plan: gained }) => [gained.passages, gained.questions])
	);
	await discardImportPictures(
		supabase,
		uploaded.filter((path) => !named.includes(path))
	);
	return data;
}

// ---- A classroom's own paper, drawn from the pool ----------------------------

export interface PaperCriteria {
	title: string;
	durationMinutes: number;
	topicIds: string[];
	count: number;
	mix: PaperMix;
}

/**
 * Draws a paper for a classroom from the pool, as one of its teachers, and
 * returns its id; null when the pool has no question for the topics named.
 */
export async function generatePaper(
	supabase: Supabase,
	classroomId: string,
	criteria: PaperCriteria
): Promise<string | null> {
	const { data, error } = await supabase.rpc('generate_paper', {
		p_classroom_id: classroomId,
		p_title: criteria.title,
		p_duration_minutes: criteria.durationMinutes,
		p_topic_ids: criteria.topicIds,
		p_count: criteria.count,
		p_low: criteria.mix.low,
		p_medium: criteria.mix.medium,
		p_high: criteria.mix.high
	});
	if (error?.code === POOL_EMPTY) return null;
	if (error) throw error;
	return data;
}

/** What became of asking for a change to a classroom's paper. */
export type PaperChange = 'changed' | 'given-out' | 'none-left';

/**
 * Swaps one question of a classroom's paper for another of its topic that
 * the paper does not hold, as one of the classroom's teachers.
 */
export async function swapPaperQuestion(
	supabase: Supabase,
	paperId: string,
	questionId: string
): Promise<PaperChange> {
	const { error } = await supabase.rpc('swap_paper_question', {
		p_paper_id: paperId,
		p_question_id: questionId
	});
	if (error?.code === GIVEN_OUT) return 'given-out';
	if (error?.code === POOL_EMPTY) return 'none-left';
	if (error) throw error;
	return 'changed';
}

/**
 * Takes one question out of a classroom's paper, as one of the classroom's
 * teachers. False when nothing was taken out: the paper has been given out,
 * or does not hold the question.
 */
export async function removePaperQuestion(
	supabase: Supabase,
	paperId: string,
	questionId: string
): Promise<boolean> {
	const { data, error } = await supabase
		.from('paper_questions')
		.delete()
		.eq('paper_id', paperId)
		.eq('question_id', questionId)
		.select('question_id');
	if (error) throw error;
	return data.length > 0;
}
