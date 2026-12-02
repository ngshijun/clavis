import { error } from '@sveltejs/kit';
import type { SupabaseClient } from '@supabase/supabase-js';
import type { Database, Json } from '#lib/database.types.js';
import { keyOf, type AnswerKey } from '#lib/items/key.js';
import type { ItemPayload, TeacherMark } from '#lib/items/payload.js';
import { standingOf, type Standing } from '#lib/items/progress.js';
import type { Answers, Marked, Run } from '#lib/items/run.js';
import type { ItemResponse } from '#lib/items/served.js';
import {
	getClassroomSubjectStages,
	QUESTION_IMAGES,
	type SubjectStages,
	type TopicStages
} from './practice.js';

type Supabase = SupabaseClient<Database>;

/** What a stored picture's path is appended to, to get its public URL. */
export function questionImageBase(supabase: Supabase): string {
	return supabase.storage.from(QUESTION_IMAGES).getPublicUrl('').data.publicUrl;
}

/**
 * The answers a run posts when it is finished, as the list the database
 * marks; null when what was posted is not a list. The database reads the list
 * leniently, and what it cannot read earns nothing, so there is nothing more
 * to check here.
 */
export async function postedAnswers(request: Request): Promise<Json[] | null> {
	const posted = (await request.formData()).get('answers');
	try {
		const answers: unknown = JSON.parse(typeof posted === 'string' ? posted : '');
		return Array.isArray(answers) ? answers : null;
	} catch {
		return null;
	}
}

// ---- A pupil's practice, in a classroom ------------------------------------

export interface StagePlace {
	id: string;
	name: string;
	topic: { id: string; name: string };
}

/**
 * A stage of a classroom's subject, with the topic it is in; null when the
 * subject has no such stage or the person reaches no such classroom.
 */
export async function findStage(
	supabase: Supabase,
	classroomId: string,
	stageId: string
): Promise<StagePlace | null> {
	const { data, error } = await supabase
		.from('stages')
		.select('id, name, topics!inner (id, name, subjects!inner (classrooms!inner (id)))')
		.eq('id', stageId)
		.eq('kind', 'practice')
		.eq('topics.subjects.classrooms.id', classroomId)
		.maybeSingle();
	if (error) throw error;
	if (!data) return null;

	return { id: data.id, name: data.name, topic: { id: data.topics.id, name: data.topics.name } };
}

/**
 * A stage dealt out for the signed-in pupil to practise in a classroom, with
 * the id of this run of it. Each call deals afresh, and starts the clock the
 * run is timed by: the database times a run from here to its answers, and
 * only the run it dealt last. It refuses unless they are a student of that
 * classroom and the stage is of its subject.
 */
export async function servePracticeStage(
	supabase: Supabase,
	classroomId: string,
	stageId: string
): Promise<{ run: Run; runId: string }> {
	const { data, error } = await supabase.rpc('serve_practice_stage', {
		p_classroom_id: classroomId,
		p_stage_id: stageId
	});
	if (error) throw error;
	const { run_id: runId, ...run } = data as unknown as Run & { run_id: string };
	return { run, runId };
}

/**
 * Records the signed-in pupil's finished run of a stage in a classroom and
 * returns how it was marked. Every question of the stage counts, and one left
 * out earns nothing. The run is named by the id it was dealt with, which is
 * what its time is told by; a run the database does not know is recorded
 * with no time.
 */
export async function submitPracticeSession(
	supabase: Supabase,
	classroomId: string,
	stageId: string,
	runId: string,
	answers: Json
): Promise<Marked> {
	const { data, error } = await supabase.rpc('submit_practice_session', {
		p_classroom_id: classroomId,
		p_stage_id: stageId,
		p_answers: answers,
		p_run_id: runId
	});
	if (error) throw error;
	return data as unknown as Marked;
}

/** What a session scored: its marks out of its questions, at one mark a question. */
export interface Score {
	marks: number;
	total: number;
}

/** One finished session of a stage: what it scored, when it was finished and how long it took. */
export interface Attempt extends Score {
	id: string;
	completedAt: string;
	/** The time it took, in seconds; null for one finished before practices were timed. */
	seconds: number | null;
	/** How many of its answers a teacher has yet to mark, where the reader is told: the classroom's staff are. */
	toMark?: number;
}

/** Finished sessions, by the student's id and then the stage's, the latest first. */
export type ClassroomAttempts = Record<string, Record<string, Attempt[]>>;

/**
 * Every finished session in a classroom that the caller may read: a
 * student's own, and every student's for a teacher of the classroom. A
 * student or a stage with none is not in it.
 */
async function classroomAttempts(supabase: Supabase, classroomId: string) {
	const { data, error } = await supabase
		.from('practice_sessions')
		.select('id, student_id, stage_id, marks, total_questions, completed_at, duration_seconds')
		.eq('classroom_id', classroomId)
		.not('completed_at', 'is', null)
		.order('completed_at', { ascending: false });
	if (error) throw error;

	const attempts: ClassroomAttempts = {};
	for (const row of data) {
		if (!row.completed_at) continue;
		((attempts[row.student_id] ??= {})[row.stage_id] ??= []).push({
			id: row.id,
			marks: row.marks,
			total: row.total_questions,
			completedAt: row.completed_at,
			seconds: row.duration_seconds
		});
	}
	return attempts;
}

/** Where each student stands on each stage they have practised, by the student's id and then the stage's. */
export type ClassroomStandings = Record<string, Record<string, Standing<Attempt>>>;

/**
 * Where every student stands in a classroom, from its finished sessions. It
 * is what a page about the whole class is sent: a student's every attempt
 * stays on the server until their own page asks for it.
 */
export function standingsOf(attempts: ClassroomAttempts): ClassroomStandings {
	const standings: ClassroomStandings = {};
	for (const [studentId, stages] of Object.entries(attempts)) {
		for (const [stageId, sessions] of Object.entries(stages)) {
			const standing = standingOf(sessions);
			if (standing) (standings[studentId] ??= {})[stageId] = standing;
		}
	}
	return standings;
}

/** The stages a classroom can practise: those of its subject, topic by topic. */
export async function classroomTopics(
	supabase: Supabase,
	classroomId: string
): Promise<TopicStages[]> {
	const subject = await getClassroomSubjectStages(supabase, classroomId);
	if (!subject) error(404, 'Classroom not found');

	return playableTopics(subject);
}

/**
 * A classroom's practice: the stages it can practise and the finished
 * sessions on record there. The sessions are the classroom's own: the same
 * stage practised in another classroom is not among them.
 */
export async function classroomPractice(
	supabase: Supabase,
	classroomId: string
): Promise<{ topics: TopicStages[]; attempts: ClassroomAttempts }> {
	const [topics, attempts] = await Promise.all([
		classroomTopics(supabase, classroomId),
		classroomAttempts(supabase, classroomId)
	]);
	return { topics, attempts };
}

/**
 * A classroom's practice as one of its students reads it: the stages, and
 * every time they have finished each of them there. A student reads no
 * sessions but their own.
 */
export async function ownPractice(
	supabase: Supabase,
	classroomId: string,
	studentId: string
): Promise<{ topics: TopicStages[]; attempts: Record<string, Attempt[]> }> {
	const { topics, attempts } = await classroomPractice(supabase, classroomId);
	return { topics, attempts: attempts[studentId] ?? {} };
}

/**
 * The topics of a subject as a pupil is offered them. A stage with no
 * question cannot be practised, and a topic left with no stage is not shown.
 */
function playableTopics(subject: SubjectStages): TopicStages[] {
	return subject.topics
		.map((topic) => ({
			...topic,
			stages: topic.stages.filter((stage) => stage.questionCount > 0)
		}))
		.filter((topic) => topic.stages.length > 0);
}

/**
 * A teacher's mark for one answer of a finished session: the share of the
 * question's one mark. The database refuses unless the caller teaches the
 * session's classroom and the question is one a teacher marks.
 */
export async function markPracticeAnswer(
	supabase: Supabase,
	sessionId: string,
	questionId: string,
	marks: TeacherMark
): Promise<void> {
	const { error } = await supabase.rpc('mark_practice_answer', {
		p_session_id: sessionId,
		p_question_id: questionId,
		p_marks: marks
	});
	if (error) throw error;
}

/** A finished session that holds an answer a teacher has yet to mark. */
export interface Unmarked {
	sessionId: string;
	classroomId: string;
	studentId: string;
	studentName: string;
	topicName: string;
	stageName: string;
	completedAt: string;
	/** How many of its answers wait. */
	answers: number;
	/**
	 * Whether it is the student's latest session of its stage in the
	 * classroom. Those are the ones a teacher is asked to mark: an earlier go
	 * at the stage keeps the answer it left waiting, and can still be marked.
	 */
	latest: boolean;
}

/**
 * The sessions with an answer waiting to be marked, the longest waiting
 * first, in some classrooms or for null in every one the caller follows. The
 * database answers for the live classrooms a teacher teaches and a manager's
 * organization has, of the students still in them.
 */
export async function listUnmarked(
	supabase: Supabase,
	classroomIds: string[] | null
): Promise<Unmarked[]> {
	const { data, error } = await supabase.rpc('list_unmarked', {
		// Null is every classroom the caller follows, which the generated types do not know the function takes.
		p_classroom_ids: classroomIds as string[]
	});
	if (error) throw error;

	return data.map((row) => ({
		sessionId: row.session_id,
		classroomId: row.classroom_id,
		studentId: row.student_id,
		studentName: row.student_name,
		topicName: row.topic_name,
		stageName: row.stage_name,
		completedAt: row.completed_at,
		answers: row.answers,
		latest: row.latest
	}));
}

// ---- A finished session, read back ------------------------------------------

/** A finished practice session as the page a pupil is shown when they finish. */
export interface SessionReview {
	studentId: string;
	classroomId: string;
	completedAt: string;
	/** The stage as it stands now, dealt the same way every time the session is read. */
	run: Run;
	/** The answers that were handed in. */
	answers: Answers;
	/**
	 * The score on record, and how each question the session answered is
	 * marked: by its key, or with the mark a teacher gave it.
	 */
	marked: Marked;
	/**
	 * The right answer to each question, by the question's id, for a reader
	 * who may see it: the staff of the session's classroom. Undefined for
	 * the session's student, who is never shown a right answer.
	 */
	rightAnswers?: Record<string, AnswerKey>;
}

/**
 * A finished practice session, or null when there is none the caller may
 * read. The database hands it to the session's student and to the staff of
 * its classroom, and to the staff alone the questions' answer keys with it.
 * Of a key only the right answer goes on from here.
 */
export async function reviewPracticeSession(
	supabase: Supabase,
	sessionId: string
): Promise<SessionReview | null> {
	const { data, error } = await supabase.rpc('review_practice_session', {
		p_session_id: sessionId
	});
	if (error) throw error;
	if (!data) return null;

	const review = data as unknown as {
		student_id: string;
		classroom_id: string;
		completed_at: string;
		run: Run;
		answers: ({ question_id: string } & ItemResponse)[];
		marked: Marked;
		key: Record<string, ItemPayload> | null;
	};
	return {
		studentId: review.student_id,
		classroomId: review.classroom_id,
		completedAt: review.completed_at,
		run: review.run,
		answers: Object.fromEntries(
			review.answers.map(({ question_id, ...answer }) => [question_id, answer])
		),
		marked: review.marked,
		rightAnswers:
			review.key === null
				? undefined
				: Object.fromEntries(
						Object.entries(review.key).map(([questionId, payload]) => [questionId, keyOf(payload)])
					)
	};
}
