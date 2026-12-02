-- ============================================================
-- Clavis revamp — P50a: how long a practice took, and a student's statistics.
--
--   D1  A practice is TIMED by the database, not by the page: from the
--       moment its stage is dealt to the moment its answers are handed in.
--       The page is given the id of the run it was dealt and hands it back
--       with the answers. Only the run dealt last is timed, so opening the
--       stage again cannot shorten a run already under way. A session
--       recorded before this, or handed in without its run, has no time.
--   D2  A student reads two things of a classroom beyond their own
--       sessions: the most stars any one student holds, there and on the
--       subject anywhere; and each stage's fastest time, there and
--       anywhere. Figures only: nobody's name and nobody else's session.
--   D3  A FASTEST TIME is of a session that earned every mark (three
--       stars). Speed counts once the answers are right, so nobody sets a
--       record by tapping through wrong ones.
--   D4  Stars are not stored. Where the database must count them it uses
--       app.stars_of, which is src/lib/items/stars.ts written again: the
--       two are kept the same by hand.
-- ============================================================


-- ------------------------------------------------------------
-- 1. The run a student has under way (D1)
-- ------------------------------------------------------------

CREATE TABLE public.practice_runs (
  classroom_id uuid NOT NULL,
  student_id uuid NOT NULL,
  stage_id uuid NOT NULL REFERENCES public.stages (id) ON DELETE CASCADE,
  id uuid NOT NULL,
  started_at timestamp with time zone NOT NULL DEFAULT now(),
  PRIMARY KEY (classroom_id, student_id, stage_id),
  CONSTRAINT practice_runs_student_fkey
    FOREIGN KEY (classroom_id, student_id)
    REFERENCES public.classroom_students (classroom_id, student_id) ON DELETE CASCADE
);

CREATE INDEX idx_practice_runs_stage ON public.practice_runs (stage_id);

COMMENT ON TABLE public.practice_runs IS
  'The run of a stage a student was last dealt in a classroom and has not '
  'handed in: its id, which the page hands back with the answers, and when '
  'it was dealt. One row a student, classroom and stage: dealing the stage '
  'again replaces it, and handing the run in removes it. Written and read '
  'by serve_practice_stage and submit_practice_session only.';

-- Nobody reads or writes it but the two functions.
ALTER TABLE public.practice_runs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.practice_runs FROM PUBLIC, anon, authenticated;


ALTER TABLE public.practice_sessions
  ADD COLUMN duration_seconds integer,
  ADD CONSTRAINT practice_sessions_duration_check CHECK (duration_seconds >= 0);

COMMENT ON COLUMN public.practice_sessions.duration_seconds IS
  'How long the practice took, in whole seconds: from its stage being dealt '
  'to its answers being handed in. NULL for a session recorded before '
  'practices were timed, or handed in without the run it was dealt.';


-- ------------------------------------------------------------
-- 2. Dealing a stage starts its clock (D1)
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.serve_practice_stage(p_classroom_id uuid, p_stage_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_run_id uuid := gen_random_uuid();
BEGIN
  PERFORM app.assert_can_practise(p_classroom_id, p_stage_id);

  INSERT INTO public.practice_runs (classroom_id, student_id, stage_id, id, started_at)
  VALUES (p_classroom_id, (SELECT auth.uid()), p_stage_id, v_run_id, now())
  ON CONFLICT (classroom_id, student_id, stage_id)
  DO UPDATE SET id = EXCLUDED.id, started_at = EXCLUDED.started_at;

  RETURN app.serve_stage(p_stage_id, v_run_id::text) || jsonb_build_object('run_id', v_run_id);
END;
$$;

COMMENT ON FUNCTION public.serve_practice_stage(uuid, uuid) IS
  'A stage dealt for the caller to practise in a classroom: app.serve_stage, '
  'every question with no key and no tip in it, and run_id, the id of this '
  'run, to hand back to submit_practice_session. Each call deals afresh and '
  'starts the clock again: it is the caller''s one run of the stage in the '
  'classroom (practice_runs), and a run dealt before it is no longer timed. '
  'Refused unless the caller is a student of that classroom, it is live, and '
  'the stage is of its subject.';


-- ------------------------------------------------------------
-- 3. Handing a run in stops it (D1)
-- ------------------------------------------------------------
-- submit_practice_session as P31a wrote it, and the time the run took.

DROP FUNCTION public.submit_practice_session(uuid, uuid, jsonb);

CREATE FUNCTION public.submit_practice_session(
  p_classroom_id uuid,
  p_stage_id uuid,
  p_answers jsonb,
  p_run_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_marked jsonb;
  v_session_id uuid;
  v_started_at timestamp with time zone;
BEGIN
  PERFORM app.assert_can_practise(p_classroom_id, p_stage_id);

  v_marked := app.mark_stage_answers(p_stage_id, p_answers);

  IF (v_marked->>'total')::integer = 0 THEN
    RAISE EXCEPTION 'Stage % has no questions', p_stage_id;
  END IF;

  -- The run is over. It was timed only if it is the one dealt last: a run
  -- from before the stage was opened again finds nothing here.
  DELETE FROM public.practice_runs r
  WHERE r.classroom_id = p_classroom_id
    AND r.student_id = (SELECT auth.uid())
    AND r.stage_id = p_stage_id
    AND r.id = p_run_id
  RETURNING r.started_at INTO v_started_at;

  -- The session's grade level and subject are filled in from its stage by
  -- populate_session_hierarchy.
  INSERT INTO public.practice_sessions (
    student_id,
    classroom_id,
    stage_id,
    total_questions,
    marks,
    completed_at,
    duration_seconds
  )
  VALUES (
    (SELECT auth.uid()),
    p_classroom_id,
    p_stage_id,
    (v_marked->>'total')::integer,
    (v_marked->>'marks')::numeric,
    now(),
    round(extract(epoch FROM now() - v_started_at))::integer
  )
  RETURNING id INTO v_session_id;

  -- One row a question of the stage, an unanswered one with no answer in
  -- it. is_correct is a placeholder: trg_grade_practice_answer marks each
  -- row as it lands, by the grader that marked v_marked and from the same
  -- reading of the answers, so the rows add up to the session's marks.
  INSERT INTO public.practice_answers (
    session_id,
    question_id,
    selected_options,
    text_answer,
    response,
    is_correct
  )
  SELECT
    v_session_id,
    a.question_id,
    a.selected_options,
    a.text_answer,
    a.response,
    FALSE
  FROM app.stage_answers(p_stage_id, p_answers) AS a;

  -- The session does every assignment of this stage that the student was
  -- given in this classroom and had yet to do. One already done keeps the
  -- session that did it.
  UPDATE public.assignment_students s
  SET session_id = v_session_id
  FROM public.assignments a
  WHERE a.id = s.assignment_id
    AND a.stage_id = p_stage_id
    AND s.classroom_id = p_classroom_id
    AND s.student_id = (SELECT auth.uid())
    AND s.session_id IS NULL;

  RETURN v_marked;
END;
$$;

ALTER FUNCTION public.submit_practice_session(uuid, uuid, jsonb, uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.submit_practice_session(uuid, uuid, jsonb, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_practice_session(uuid, uuid, jsonb, uuid)
  TO authenticated, service_role;

COMMENT ON FUNCTION public.submit_practice_session(uuid, uuid, jsonb, uuid) IS
  'Records one finished practice session of the caller on a stage, in a '
  'classroom, and hands back how it was marked. p_answers = [{question_id, '
  'selected_options, text_answer, response}], read as app.stage_answers reads '
  'them: every question of the stage counts and one left out earns nothing. '
  'p_run_id is the run_id serve_practice_stage dealt the answers'' run with: '
  'where it is the caller''s run of the stage under way, the session''s '
  'duration_seconds is the time since it was dealt, and otherwise NULL. '
  'Returns app.mark_stage_answers'' {marks, total, questions: [{question_id, '
  'correct, total, right, marks, tips}]}, never a right answer; an answer a '
  'teacher is to mark has marks = null and adds nothing to the session yet. '
  'The session does every assignment of the stage the caller was given in the '
  'classroom and had yet to do. Refused unless the caller is a student of the '
  'classroom, the classroom is live and the stage is of its subject.';


-- ------------------------------------------------------------
-- 4. Stars, where the database counts them (D4)
-- ------------------------------------------------------------

CREATE FUNCTION app.stars_of(p_marks numeric, p_total integer)
RETURNS integer
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  -- Half the marks, four fifths of them and all of them, in whole marks,
  -- each star kept a mark below the next.
  WITH two AS (
    SELECT greatest(1, least(ceil(p_total * 4 / 5.0), p_total - 1)) AS marks
  ),
  one AS (
    SELECT greatest(1, least(ceil(p_total / 2.0), two.marks - 1)) AS marks FROM two
  )
  SELECT
    (p_marks >= one.marks)::integer
    + (p_marks >= two.marks)::integer
    + (p_marks >= p_total)::integer
  FROM one, two;
$$;

ALTER FUNCTION app.stars_of(numeric, integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION app.stars_of(numeric, integer) FROM PUBLIC, anon, authenticated;

COMMENT ON FUNCTION app.stars_of(numeric, integer) IS
  'The stars a session of p_marks out of p_total earns, 0 to 3: starsOf of '
  'src/lib/items/stars.ts, which is where the rule is told and which this '
  'must be kept the same as. Three stars are every mark and nothing less.';


-- ------------------------------------------------------------
-- 5. What a student reads of the others (D2, D3)
-- ------------------------------------------------------------
-- Both answer for a classroom the caller is a student of, and with nothing
-- for any other. "In the classroom" is of the students in it now.

CREATE FUNCTION public.statistics_most_stars(p_classroom_id uuid)
RETURNS TABLE (classroom integer, platform integer)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  WITH bests AS (
    -- A student's best session of each stage in a classroom: the largest
    -- share of its marks and, of those that tie, the latest.
    SELECT DISTINCT ON (ps.classroom_id, ps.student_id, ps.stage_id)
      ps.classroom_id,
      ps.student_id,
      app.stars_of(ps.marks, ps.total_questions) AS stars
    FROM public.practice_sessions ps
    WHERE ps.subject_id = (SELECT c.subject_id FROM public.classrooms c WHERE c.id = p_classroom_id)
      AND ps.completed_at IS NOT NULL
      AND ps.total_questions > 0
      -- A stage that has lost its every question is on no path, and what
      -- was earned on it is not counted.
      AND EXISTS (SELECT 1 FROM public.questions q WHERE q.stage_id = ps.stage_id)
    ORDER BY
      ps.classroom_id,
      ps.student_id,
      ps.stage_id,
      ps.marks / ps.total_questions DESC,
      ps.completed_at DESC
  ),
  held AS (
    SELECT b.classroom_id, b.student_id, sum(b.stars)::integer AS stars
    FROM bests b
    GROUP BY b.classroom_id, b.student_id
  )
  SELECT
    max(h.stars) FILTER (WHERE cs.student_id IS NOT NULL),
    max(h.stars)
  FROM held h
  LEFT JOIN public.classroom_students cs
    ON cs.classroom_id = p_classroom_id
    AND h.classroom_id = p_classroom_id
    AND cs.student_id = h.student_id
  WHERE EXISTS (
    SELECT 1
    FROM public.classroom_students me
    WHERE me.classroom_id = p_classroom_id
      AND me.student_id = (SELECT auth.uid())
  );
$$;

ALTER FUNCTION public.statistics_most_stars(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.statistics_most_stars(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.statistics_most_stars(uuid) TO authenticated, service_role;

COMMENT ON FUNCTION public.statistics_most_stars(uuid) IS
  'The most stars any one student holds on the subject of a classroom: '
  '`classroom` among the students now in that classroom, `platform` in any '
  'classroom of the subject anywhere. A student''s stars are those of their '
  'best session of each stage that still has a question, counted classroom '
  'by classroom as their own pages count them. One row always; a figure is '
  'NULL where nobody has practised, and both are for anyone but a student of '
  'the classroom. Names nobody.';


CREATE FUNCTION public.statistics_fastest(p_classroom_id uuid)
RETURNS TABLE (stage_id uuid, classroom integer, platform integer)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT
    ps.stage_id,
    min(ps.duration_seconds) FILTER (WHERE cs.student_id IS NOT NULL),
    min(ps.duration_seconds)
  FROM public.practice_sessions ps
  LEFT JOIN public.classroom_students cs
    ON cs.classroom_id = p_classroom_id
    AND ps.classroom_id = p_classroom_id
    AND cs.student_id = ps.student_id
  WHERE ps.subject_id = (SELECT c.subject_id FROM public.classrooms c WHERE c.id = p_classroom_id)
    AND ps.completed_at IS NOT NULL
    AND ps.duration_seconds IS NOT NULL
    -- Every mark: three stars.
    AND ps.total_questions > 0
    AND ps.marks >= ps.total_questions
    AND EXISTS (
      SELECT 1
      FROM public.classroom_students me
      WHERE me.classroom_id = p_classroom_id
        AND me.student_id = (SELECT auth.uid())
    )
  GROUP BY ps.stage_id;
$$;

ALTER FUNCTION public.statistics_fastest(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.statistics_fastest(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.statistics_fastest(uuid) TO authenticated, service_role;

COMMENT ON FUNCTION public.statistics_fastest(uuid) IS
  'The fastest time on each stage of a classroom''s subject, in seconds: '
  '`classroom` among the students now in that classroom, `platform` in any '
  'classroom of the subject anywhere. Only a timed session that earned every '
  'mark counts. A stage nobody has such a session of has no row, and '
  '`classroom` is NULL where nobody in the classroom has. No row for anyone '
  'but a student of the classroom. Names nobody.';
