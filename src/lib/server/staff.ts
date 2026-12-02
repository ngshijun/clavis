import { error } from '@sveltejs/kit';
import type { SupabaseClient } from '@supabase/supabase-js';
import type { Database } from '#lib/database.types.js';
import { sinceAssigned } from '#lib/items/assignments.js';
import { bestOf } from '#lib/items/stars.js';
import { assessmentPath, studentPath, type StaffRole } from '#lib/navigation.js';
import { resolvePath } from '#lib/paths.js';
import { getAssessment, listAssessments, reviewAssessment } from './assessments.js';
import { getAssignment, listAssignments } from './assignments.js';
import { getClassroomStudent, listClassroomStudents } from './classrooms.js';
import { getPaper, listClassroomPapers, listPoolTopics } from './papers.js';
import {
	classroomPractice,
	listUnmarked,
	questionImageBase,
	reviewPracticeSession,
	standingsOf
} from './run.js';

type Supabase = SupabaseClient<Database>;

/**
 * What the pages of a classroom read for its staff: a teacher of it, and a
 * manager of its organization, who is shown what the teacher is and assigns
 * nothing. The database hands both the same rows, so each page's load is
 * one function here, called from the page under either role.
 */

/**
 * A classroom's practice as its staff read it: every finished session says
 * how many of its answers a teacher has yet to mark, and the sessions that
 * hold one are listed, the longest waiting first.
 */
async function staffPractice(supabase: Supabase, classroomId: string) {
	const [practice, unmarked] = await Promise.all([
		classroomPractice(supabase, classroomId),
		listUnmarked(supabase, [classroomId])
	]);
	const waiting = new Map(unmarked.map((each) => [each.sessionId, each.answers]));
	for (const stages of Object.values(practice.attempts)) {
		for (const sessions of Object.values(stages)) {
			for (const session of sessions) session.toMark = waiting.get(session.id) ?? 0;
		}
	}
	return { ...practice, unmarked };
}

/**
 * A classroom's practice as its staff follow it: the stages, the students,
 * and where each student stands on each stage.
 */
export async function readClass(supabase: Supabase, classroomId: string) {
	const [practice, students] = await Promise.all([
		staffPractice(supabase, classroomId),
		listClassroomStudents(supabase, classroomId)
	]);
	return {
		topics: practice.topics,
		standings: standingsOf(practice.attempts),
		students,
		// A stage done again leaves the earlier go's answer behind: the latest is the one to mark.
		toMark: practice.unmarked.filter((each) => each.latest)
	};
}

/**
 * What has been assigned in a classroom, stages to practise and papers to
 * sit, and what waits there to be marked, with what assigning more practice
 * takes: the stages it can be about, the students, and where each stands on
 * each stage.
 */
export async function readOverview(supabase: Supabase, classroomId: string) {
	const [read, assignments, assessments] = await Promise.all([
		readClass(supabase, classroomId),
		listAssignments(supabase, [classroomId]),
		listAssessments(supabase, [classroomId])
	]);
	return { ...read, assignments, assessments };
}

/** One student of a classroom, with their practice there. */
export async function readStudent(supabase: Supabase, classroomId: string, studentId: string) {
	const [student, practice] = await Promise.all([
		getClassroomStudent(supabase, classroomId, studentId),
		staffPractice(supabase, classroomId)
	]);
	if (!student) error(404, 'Student not found');

	return {
		student,
		topics: practice.topics,
		attempts: practice.attempts[student.id] ?? {},
		title: student.name
	};
}

/**
 * One assignment of a classroom: every student it was given to, with when
 * they did it and the best they have scored on its stage since it was
 * assigned. Practice from before it was assigned does not count towards it.
 */
export async function readAssignment(
	supabase: Supabase,
	classroomId: string,
	assignmentId: string
) {
	const [assignment, practice, students] = await Promise.all([
		getAssignment(supabase, classroomId, assignmentId),
		staffPractice(supabase, classroomId),
		listClassroomStudents(supabase, classroomId)
	]);
	if (!assignment) error(404, 'Assignment not found');

	const topic = practice.topics.find((each) =>
		each.stages.some((stage) => stage.id === assignment.stageId)
	);
	const stage = topic?.stages.find((each) => each.id === assignment.stageId);
	if (!topic || !stage) error(404, 'Assignment not found');

	const given = new Map(assignment.students.map((student) => [student.studentId, student.doneAt]));
	// In the roster's order, which is by name: those who have done it, then those who have yet to.
	const rows = students
		.filter((student) => given.has(student.id))
		.map((student) => ({
			id: student.id,
			name: student.name,
			doneAt: given.get(student.id) ?? null,
			best:
				bestOf(
					sinceAssigned(practice.attempts[student.id]?.[stage.id] ?? [], assignment.assignedAt)
				) ?? null
		}))
		.sort((a, b) => Number(b.doneAt !== null) - Number(a.doneAt !== null));

	return {
		assignment: {
			assignedAt: assignment.assignedAt,
			assignedBy: assignment.assignedBy,
			dueAt: assignment.dueAt
		},
		stage,
		topic: { name: topic.name },
		rows,
		title: stage.name
	};
}

/**
 * One finished practice session of a student of the classroom, as the
 * student was shown it marked. The database hands a session to its
 * classroom's staff; the address has to name the classroom and the student
 * it is of as well.
 */
export async function readSession(
	supabase: Supabase,
	role: StaffRole,
	named: { classroomId: string; studentId: string; sessionId: string }
) {
	const [student, review] = await Promise.all([
		getClassroomStudent(supabase, named.classroomId, named.studentId),
		reviewPracticeSession(supabase, named.sessionId)
	]);
	if (
		!student ||
		!review ||
		review.classroomId !== named.classroomId ||
		review.studentId !== student.id
	) {
		error(404, 'Practice session not found');
	}

	const back = resolvePath(studentPath(role, named.classroomId, student.id));
	return {
		student,
		review,
		imageBase: questionImageBase(supabase),
		back,
		trail: [{ label: student.name, href: back }],
		title: review.run.stage.name,
		// The run's frame holds itself to the width a question reads well at.
		wide: true
	};
}

export type ClassRead = Awaited<ReturnType<typeof readClass>>;
export type OverviewRead = Awaited<ReturnType<typeof readOverview>>;
export type StudentRead = Awaited<ReturnType<typeof readStudent>>;
export type AssignmentRead = Awaited<ReturnType<typeof readAssignment>>;
export type SessionRead = Awaited<ReturnType<typeof readSession>>;

// ---- Assessments -------------------------------------------------------------

/** The classroom a page is of, as far as reading its papers takes. */
type OfClassroom = { id: string; subjectId: string };

/**
 * The papers a classroom can be given, its own and the platform's, with what
 * having another drawn takes: the pool of its subject, topic by topic.
 */
export async function readPapers(supabase: Supabase, classroom: OfClassroom) {
	const [papers, topics] = await Promise.all([
		listClassroomPapers(supabase, classroom),
		listPoolTopics(supabase, classroom.subjectId)
	]);
	return { papers, topics };
}

/**
 * One paper a classroom can be given, with its questions and their answers,
 * where it has been given out there, and the students it can be given to.
 */
export async function readPaper(supabase: Supabase, classroom: OfClassroom, paperId: string) {
	const [paper, topics, students, assessments] = await Promise.all([
		getPaper(supabase, paperId),
		listPoolTopics(supabase, classroom.subjectId),
		listClassroomStudents(supabase, classroom.id),
		listAssessments(supabase, [classroom.id])
	]);
	// A paper of another classroom, or of another subject, is none of this classroom's.
	if (
		!paper ||
		paper.subjectId !== classroom.subjectId ||
		(paper.classroomId !== null && paper.classroomId !== classroom.id)
	) {
		error(404, 'Paper not found');
	}

	return {
		paper,
		topics: topics.map(({ id, name }) => ({ id, name })),
		students,
		assessments: assessments.filter((assessment) => assessment.paper.id === paper.id),
		title: paper.title
	};
}

/**
 * One assessment of a classroom: every student it was given to, in the
 * roster's order, with where their sitting stands.
 */
export async function readAssessment(
	supabase: Supabase,
	classroomId: string,
	assessmentId: string
) {
	const [assessment, students] = await Promise.all([
		getAssessment(supabase, classroomId, assessmentId),
		listClassroomStudents(supabase, classroomId)
	]);
	if (!assessment) error(404, 'Assessment not found');

	const sittings = new Map(assessment.sittings.map((sitting) => [sitting.studentId, sitting]));
	const rows = students.flatMap((student) => {
		const sitting = sittings.get(student.id);
		return sitting ? [{ id: student.id, name: student.name, ...sitting }] : [];
	});

	return { assessment, rows, title: assessment.paper.title };
}

/**
 * One student's sitting of an assessment, handed in, as the classroom's
 * staff read and mark it. The database hands a sitting to its classroom's
 * staff; the address has to name the classroom it is of as well.
 */
export async function readSitting(
	supabase: Supabase,
	role: StaffRole,
	named: { classroomId: string; assessmentId: string; studentId: string }
) {
	const [student, assessment, review] = await Promise.all([
		getClassroomStudent(supabase, named.classroomId, named.studentId),
		getAssessment(supabase, named.classroomId, named.assessmentId),
		reviewAssessment(supabase, named.assessmentId, named.studentId)
	]);
	if (!student || !assessment || !review || review.classroomId !== named.classroomId) {
		error(404, 'Sitting not found');
	}

	const back = resolvePath(assessmentPath(role, named.classroomId, assessment.id));
	return {
		student,
		review,
		imageBase: questionImageBase(supabase),
		back,
		trail: [{ label: assessment.paper.title, href: back }],
		title: student.name,
		// The run's frame holds itself to the width a question reads well at.
		wide: true
	};
}

export type PapersRead = Awaited<ReturnType<typeof readPapers>>;
export type PaperRead = Awaited<ReturnType<typeof readPaper>>;
export type AssessmentRead = Awaited<ReturnType<typeof readAssessment>>;
export type SittingRead = Awaited<ReturnType<typeof readSitting>>;
