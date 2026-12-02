-- ============================================================
-- Clavis revamp — P48a: the assessment pool.
--
-- Assessment papers are put together from questions of their own, which
-- practice never shows: a pool, filed by topic.
--
--   D1  A topic's pool is a stage of another kind (`stages.kind = 'pool'`),
--       exactly one a topic, made with the topic. It holds questions and
--       passages exactly as a practice stage does, so the builder, the
--       import, the pictures and the learning points all work on it
--       unchanged. It is on no path.
--   D2  Practice knows only stages of kind `practice`: a pool cannot be
--       practised (app.assert_can_practise), assigned (assign_stage) or put
--       in a topic's order (reorder_stages).
--   D3  A question carries the marks it is worth on a paper
--       (`questions.marks`, 1 to 20). Practice gives every question one mark
--       and does not read it.
-- ============================================================


-- ------------------------------------------------------------
-- 1. The kind of a stage (D1)
-- ------------------------------------------------------------

ALTER TABLE public.stages
  ADD COLUMN kind text NOT NULL DEFAULT 'practice',
  ADD CONSTRAINT stages_kind_check CHECK (kind IN ('practice', 'pool'));

CREATE UNIQUE INDEX stages_one_pool_per_topic ON public.stages (topic_id) WHERE kind = 'pool';

COMMENT ON COLUMN public.stages.kind IS
  'What the stage is for: `practice`, a stop on its topic''s path, or `pool`, '
  'the topic''s assessment pool, which papers draw their questions from and '
  'practice never shows. A topic has exactly one pool, made with it.';


CREATE FUNCTION public.add_topic_pool()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  INSERT INTO public.stages (topic_id, name, kind) VALUES (NEW.id, 'Pool', 'pool');
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.add_topic_pool() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER topics_add_pool
  AFTER INSERT ON public.topics
  FOR EACH ROW EXECUTE FUNCTION public.add_topic_pool();

INSERT INTO public.stages (topic_id, name, kind)
SELECT t.id, 'Pool', 'pool' FROM public.topics t;


-- ------------------------------------------------------------
-- 2. What a question is worth on a paper (D3)
-- ------------------------------------------------------------

ALTER TABLE public.questions
  ADD COLUMN marks smallint NOT NULL DEFAULT 1,
  ADD CONSTRAINT questions_marks_check CHECK (marks BETWEEN 1 AND 20);

GRANT SELECT (marks) ON public.questions TO authenticated;

COMMENT ON COLUMN public.questions.marks IS
  'The marks the question is worth on an assessment paper, 1 to 20. Practice '
  'gives every question one mark and does not read it.';


-- ------------------------------------------------------------
-- 3. Practice knows only practice stages (D2)
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION app.assert_can_practise(p_classroom_id uuid, p_stage_id uuid)
RETURNS void
LANGUAGE plpgsql
STABLE
SET search_path TO ''
AS $$
BEGIN
  -- Practice happens in a classroom: one the caller is a student of, and
  -- that is live. Nobody practises in an archived classroom.
  IF NOT EXISTS (
    SELECT 1
    FROM public.classroom_students cs
    JOIN public.classrooms c ON c.id = cs.classroom_id
    WHERE cs.classroom_id = p_classroom_id
      AND cs.student_id = (SELECT auth.uid())
      AND c.archived_at IS NULL
  ) THEN
    RAISE EXCEPTION 'Not a student of classroom %', p_classroom_id;
  END IF;

  -- A classroom practises the stages of its own subject and no others, and
  -- never a topic's assessment pool.
  IF NOT EXISTS (
    SELECT 1
    FROM public.stages sg
    JOIN public.topics t ON t.id = sg.topic_id
    JOIN public.classrooms c ON c.subject_id = t.subject_id
    WHERE sg.id = p_stage_id
      AND sg.kind = 'practice'
      AND c.id = p_classroom_id
  ) THEN
    RAISE EXCEPTION 'Stage % is not of the subject of classroom %', p_stage_id, p_classroom_id;
  END IF;
END;
$$;

COMMENT ON FUNCTION app.assert_can_practise(uuid, uuid) IS
  'Raises unless the caller may practise the stage in the classroom: a student '
  'of that classroom, which is live, and a practice stage of its subject. '
  'Internal to the pupil''s practice RPCs.';


CREATE OR REPLACE FUNCTION public.assign_stage(
  p_classroom_id uuid,
  p_stage_id uuid,
  p_student_ids uuid[],
  p_due_at timestamp with time zone
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_assignment_id uuid;
BEGIN
  IF NOT app.is_classroom_teacher(p_classroom_id) THEN
    RAISE EXCEPTION 'Not a teacher of classroom %', p_classroom_id;
  END IF;

  -- A classroom is assigned the stages its students can practise there:
  -- the practice stages of its own subject that have a question.
  IF NOT EXISTS (
    SELECT 1
    FROM public.stages sg
    JOIN public.topics t ON t.id = sg.topic_id
    JOIN public.classrooms c ON c.subject_id = t.subject_id
    WHERE sg.id = p_stage_id
      AND sg.kind = 'practice'
      AND c.id = p_classroom_id
      AND EXISTS (SELECT 1 FROM public.questions q WHERE q.stage_id = sg.id)
  ) THEN
    RAISE EXCEPTION 'Stage % cannot be practised in classroom %', p_stage_id, p_classroom_id;
  END IF;

  IF COALESCE(cardinality(p_student_ids), 0) = 0 THEN
    RAISE EXCEPTION 'An assignment is given to at least one student';
  END IF;

  INSERT INTO public.assignments (classroom_id, stage_id, assigned_by, due_at)
  VALUES (p_classroom_id, p_stage_id, (SELECT auth.uid()), p_due_at)
  RETURNING id INTO v_assignment_id;

  -- The foreign key refuses anyone who is not a student of the classroom.
  INSERT INTO public.assignment_students (assignment_id, classroom_id, student_id)
  SELECT DISTINCT v_assignment_id, p_classroom_id, s.student_id
  FROM unnest(p_student_ids) AS s(student_id);

  RETURN v_assignment_id;
END;
$$;


CREATE OR REPLACE FUNCTION public.reorder_stages(p_topic_id uuid, p_ids uuid[])
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_children bigint;
  v_matched bigint;
BEGIN
  IF NOT app.is_admin() THEN
    RAISE EXCEPTION 'Only platform admins can reorder stages';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM topics WHERE id = p_topic_id) THEN
    RAISE EXCEPTION 'Topic not found: %', p_topic_id;
  END IF;

  -- The topic's path is its practice stages: its pool has no place in it.
  SELECT count(*) INTO v_children
  FROM stages s WHERE s.topic_id = p_topic_id AND s.kind = 'practice';

  SELECT count(*) INTO v_matched
  FROM stages s WHERE s.topic_id = p_topic_id AND s.kind = 'practice' AND s.id = ANY (p_ids);

  PERFORM app.assert_reorder_permutation('stages', p_ids, v_children, v_matched);

  UPDATE stages s
  SET display_order = i.ord
  FROM unnest(p_ids) WITH ORDINALITY AS i(id, ord)
  WHERE s.id = i.id
    AND s.topic_id = p_topic_id;
END;
$$;


COMMENT ON TABLE public.questions IS
  'The question bank: one row = one item payload, filed under a stage and '
  'optionally under one of its passages. A practice stage''s questions are '
  'practised; a pool''s (stages.kind) are what assessment papers are made of. '
  '`authenticated` may SELECT the filing columns only — the payload holds '
  'answer keys and tips. Admins read whole rows through get_bank_questions().';
