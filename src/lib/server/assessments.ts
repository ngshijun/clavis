import type { SupabaseClient } from '@supabase/supabase-js';
import { fail, type Action } from '@sveltejs/kit';
import * as z from 'zod';
import type { Database, Json } from '#lib/database.types.js';
import { keyOf, type AnswerKey } from '#lib/items/key.js';
import type { ItemPayload } from '#lib/items/payload.js';
import type { Answers, Marked, PaperRun } from '#lib/items/run.js';
import type { ItemResponse } from '#lib/items/served.js';
import { m } from '#lib/paraglide/messages.js';
import { formValues, unexpected } from '#lib/server/forms.js';

type Supabase = SupabaseClient<Database>;

/**
 * Assessments: a paper given to students of a classroom, sat once against
 * the clock, marked, and read by its students once a teacher releases the
 * results. The classroom's staff read the tables; a student reads only what
 * the database's functions hand them, which keep the marks back until then.
 */

// ---- As the classroom's staff follow them ------------------------------------

/** One student an assessment was given to, and their one sitting of it. */
export interface Sitting {
	studentId: string;
	startedAt: string | null;
	submittedAt: string | null;
	/** What it has earned so far, of what the paper is out of. Null until it is handed in. */
	score: { marks: number; total: number } | null;
	/** How many of its answers a teacher has yet to mark. */
	toMark: number;
}

/** A paper given out in a classroom. */
export interface Assessment {
	id: string;
	classroomId: string;
	paper: {
		id: string;
		title: string;
		durationMinutes: number;
		questionCount: number;
		/** What the paper is out of. */
		marks: number;
	};
	assignedAt: string;
	/** The moment it is due; null for none. It closes nothing. */
	dueAt: string | null;
	/** When its results were released to its students; null until then. */
	releasedAt: string | null;
	sittings: Sitting[];
}

const COLUMNS = `id, classroom_id, due_at, released_at, created_at,
	papers!inner (id, title, duration_minutes, paper_questions (questions (marks))),
	assessment_attempts (student_id, started_at, submitted_at, marks, total)`;

type Row = {
	id: string;
	classroom_id: string;
	due_at: string | null;
	released_at: string | null;
	created_at: string;
	papers: {
		id: string;
		title: string;
		duration_minutes: number;
		paper_questions: { questions: { marks: number } }[];
	};
	assessment_attempts: {
		student_id: string;
		started_at: string | null;
		submitted_at: string | null;
		marks: number | null;
		total: number | null;
	}[];
};

/**
 * How many answers of each sitting wait for a teacher's marks, by the
 * assessment's id and then the student's. One whose question has since been
 * deleted has nothing left to be marked against, and does not wait.
 */
async function countUnmarked(supabase: Supabase, assessmentIds: string[]) {
	const { data, error } = await supabase
		.from('assessment_answers')
		.select('assessment_id, student_id')
		.in('assessment_id', assessmentIds)
		.is('marks', null)
		.not('question_id', 'is', null);
	if (error) throw error;

	const waiting: Record<string, Record<string, number>> = {};
	for (const row of data) {
		const ofAssessment = (waiting[row.assessment_id] ??= {});
		ofAssessment[row.student_id] = (ofAssessment[row.student_id] ?? 0) + 1;
	}
	return waiting;
}

async function toAssessments(supabase: Supabase, rows: Row[]): Promise<Assessment[]> {
	const waiting = await countUnmarked(
		supabase,
		rows.map((row) => row.id)
	);
	return rows.map((row) => ({
		id: row.id,
		classroomId: row.classroom_id,
		paper: {
			id: row.papers.id,
			title: row.papers.title,
			durationMinutes: row.papers.duration_minutes,
			questionCount: row.papers.paper_questions.length,
			marks: row.papers.paper_questions.reduce((sum, each) => sum + each.questions.marks, 0)
		},
		assignedAt: row.created_at,
		dueAt: row.due_at,
		releasedAt: row.released_at,
		sittings: row.assessment_attempts.map((attempt) => ({
			studentId: attempt.student_id,
			startedAt: attempt.started_at,
			submittedAt: attempt.submitted_at,
			score:
				attempt.marks === null || attempt.total === null
					? null
					: { marks: attempt.marks, total: attempt.total },
			toMark: waiting[row.id]?.[attempt.student_id] ?? 0
		}))
	}));
}

/**
 * The papers given out in some classrooms the caller follows as staff, or in
 * every one of them for null, the latest first.
 */
export async function listAssessments(
	supabase: Supabase,
	classroomIds: string[] | null
): Promise<Assessment[]> {
	let query = supabase
		.from('assessments')
		.select(COLUMNS)
		.order('created_at', { ascending: false });
	if (classroomIds) query = query.in('classroom_id', classroomIds);
	const { data, error } = await query;
	if (error) throw error;

	return toAssessments(supabase, data);
}

/** One assessment of a classroom with the name of whoever gave it out, or null when the classroom has none such. */
export async function getAssessment(
	supabase: Supabase,
	classroomId: string,
	assessmentId: string
): Promise<(Assessment & { assignedBy: string | null }) | null> {
	const { data, error } = await supabase
		.from('assessments')
		.select(`${COLUMNS}, profiles (name)`)
		.eq('classroom_id', classroomId)
		.eq('id', assessmentId)
		.maybeSingle();
	if (error) throw error;
	if (!data) return null;

	const [assessment] = await toAssessments(supabase, [data]);
	return { ...assessment, assignedBy: data.profiles?.name ?? null };
}

const assignSchema = z.object({
	paperId: z.guid(),
	studentIds: z.array(z.guid()).min(1),
	// The end of the due day where the teacher is, which only their browser knows.
	dueAt: z.iso.datetime().optional()
});

/**
 * The form action `assign` of a page that gives a paper out in the classroom
 * of its address, to some of the classroom's students. The database checks
 * the rest: that the caller teaches the classroom, that the paper is one it
 * can be given and that every student named is one of its own.
 */
export const assignPaperAction: Action<{ classroomId: string }> = async ({
	request,
	locals,
	params
}) => {
	const form = await request.formData();
	const parsed = assignSchema.safeParse({
		...formValues(form),
		studentIds: form.getAll('studentId')
	});
	if (!parsed.success) return fail(400, { message: m.error_unexpected() });
	const { paperId, studentIds, dueAt = null } = parsed.data;
	if (dueAt && Date.parse(dueAt) <= Date.now()) {
		return fail(400, { message: m.assignment_due_past() });
	}

	const { error } = await locals.supabase.rpc('assign_paper', {
		p_classroom_id: params.classroomId,
		p_paper_id: paperId,
		p_student_ids: studentIds,
		// Null is "no due date", which the generated types do not know the function takes.
		p_due_at: dueAt as string
	});
	if (error) return unexpected(error);
};

/**
 * Deletes an assessment of a classroom, and with it every sitting of it.
 * False when nothing was deleted: there is no such assessment, or the caller
 * is not a teacher of the classroom.
 */
export async function deleteAssessment(
	supabase: Supabase,
	classroomId: string,
	assessmentId: string
): Promise<boolean> {
	const { data, error } = await supabase
		.from('assessments')
		.delete()
		.eq('classroom_id', classroomId)
		.eq('id', assessmentId)
		.select('id');
	if (error) throw error;
	return data.length > 0;
}

/** Releases an assessment's results to its students, as a teacher of its classroom. */
export async function releaseAssessment(supabase: Supabase, assessmentId: string): Promise<void> {
	const { error } = await supabase.rpc('release_assessment', { p_assessment_id: assessmentId });
	if (error) throw error;
}

/**
 * A teacher's marks for one answer of a sitting that was handed in. The
 * database refuses unless the caller teaches the classroom, the question is
 * one a teacher marks and the marks are a half mark it can be given.
 */
export async function markAssessmentAnswer(
	supabase: Supabase,
	named: { assessmentId: string; studentId: string; questionId: string },
	marks: number
): Promise<void> {
	const { error } = await supabase.rpc('mark_assessment_answer', {
		p_assessment_id: named.assessmentId,
		p_student_id: named.studentId,
		p_question_id: named.questionId,
		p_marks: marks
	});
	if (error) throw error;
}

// ---- As a student sits them --------------------------------------------------

/** An assessment a student has been given, as they read it. */
export interface OwnAssessment {
	id: string;
	classroomId: string;
	title: string;
	questionCount: number;
	/** What the paper is out of. */
	marks: number;
	durationMinutes: number;
	assignedAt: string;
	dueAt: string | null;
	startedAt: string | null;
	/** When its time is up; null until it is started. */
	endsAt: string | null;
	/** When it was handed in, which is when it was done. */
	doneAt: string | null;
	/** Whether its results have been released. */
	released: boolean;
	/** How they did, once it is handed in and its results are released. */
	score: { marks: number; total: number } | null;
}

/**
 * What a student has been given in some of their classrooms, or in every one
 * of them for null, the latest first.
 */
export async function listOwnAssessments(
	supabase: Supabase,
	classroomIds: string[] | null
): Promise<OwnAssessment[]> {
	const { data, error } = await supabase.rpc('list_own_assessments', {
		// Null is every classroom of theirs, which the generated types do not know the function takes.
		p_classroom_ids: classroomIds as string[]
	});
	if (error) throw error;

	return data.map((row) => ({
		id: row.assessment_id,
		classroomId: row.classroom_id,
		title: row.title,
		questionCount: row.questions,
		marks: row.out_of,
		durationMinutes: row.duration_minutes,
		assignedAt: row.assigned_at,
		dueAt: row.due_at,
		startedAt: row.started_at,
		endsAt: row.ends_at,
		doneAt: row.submitted_at,
		released: row.released,
		score: row.marks === null || row.total === null ? null : { marks: row.marks, total: row.total }
	}));
}

/** Starts the signed-in student's one sitting of an assessment, and its clock. */
export async function startAssessment(supabase: Supabase, assessmentId: string): Promise<void> {
	const { error } = await supabase.rpc('start_assessment', { p_assessment_id: assessmentId });
	if (error) throw error;
}

type Posted = ({ question_id: string } & ItemResponse)[];

const byQuestion = (answers: Posted): Answers =>
	Object.fromEntries(answers.map(({ question_id, ...answer }) => [question_id, answer]));

/** A sitting that is open: the paper, the answers kept so far, and how long is left. */
export interface OpenSitting {
	run: PaperRun;
	answers: Answers;
	/** How long is left, by the database's clock: the student's own may be wrong. */
	millisecondsLeft: number;
}

/** The signed-in student's sitting of an assessment while it is open; null when it is not. */
export async function sitAssessment(
	supabase: Supabase,
	assessmentId: string
): Promise<OpenSitting | null> {
	const { data, error } = await supabase.rpc('sit_assessment', { p_assessment_id: assessmentId });
	if (error) throw error;
	if (!data) return null;

	const sitting = data as unknown as {
		run: PaperRun;
		answers: Posted;
		ends_at: string;
		now: string;
	};
	return {
		run: sitting.run,
		answers: byQuestion(sitting.answers),
		millisecondsLeft: Date.parse(sitting.ends_at) - Date.parse(sitting.now)
	};
}

/** Keeps the answers so far of the signed-in student's open sitting; false once it takes no more. */
export async function saveAssessmentAnswers(
	supabase: Supabase,
	assessmentId: string,
	answers: Json
): Promise<boolean> {
	const { data, error } = await supabase.rpc('save_assessment_answers', {
		p_assessment_id: assessmentId,
		p_answers: answers
	});
	if (error) throw error;
	return data;
}

/**
 * Hands in the signed-in student's sitting with the answers posted, or, when
 * the time was already up, with the answers last kept in time.
 */
export async function submitAssessment(
	supabase: Supabase,
	assessmentId: string,
	answers: Json
): Promise<void> {
	const { error } = await supabase.rpc('submit_assessment', {
		p_assessment_id: assessmentId,
		p_answers: answers
	});
	if (error) throw error;
}

// ---- A sitting, read back ----------------------------------------------------

/** A sitting that was handed in, marked. */
export interface SittingReview {
	studentId: string;
	classroomId: string;
	submittedAt: string;
	/** The paper as it stands now, mixed the same way every time the sitting is read. */
	run: PaperRun;
	answers: Answers;
	/** The score on record, and how each question is marked. */
	marked: Marked;
	/**
	 * The right answer to each question, by its id, for the classroom's
	 * staff. Undefined for the student, who is never shown a right answer.
	 */
	rightAnswers?: Record<string, AnswerKey>;
}

/**
 * A sitting that was handed in, or null when there is none the caller may
 * read: its classroom's staff read it at once, and its student once the
 * assessment's results are released.
 */
export async function reviewAssessment(
	supabase: Supabase,
	assessmentId: string,
	studentId: string
): Promise<SittingReview | null> {
	const { data, error } = await supabase.rpc('review_assessment', {
		p_assessment_id: assessmentId,
		p_student_id: studentId
	});
	if (error) throw error;
	if (!data) return null;

	const review = data as unknown as {
		student_id: string;
		classroom_id: string;
		submitted_at: string;
		run: PaperRun;
		answers: Posted;
		marked: Marked;
		key: Record<string, ItemPayload> | null;
	};
	return {
		studentId: review.student_id,
		classroomId: review.classroom_id,
		submittedAt: review.submitted_at,
		run: review.run,
		answers: byQuestion(review.answers),
		marked: review.marked,
		rightAnswers:
			review.key === null
				? undefined
				: Object.fromEntries(
						Object.entries(review.key).map(([questionId, payload]) => [questionId, keyOf(payload)])
					)
	};
}
