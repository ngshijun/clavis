-- ============================================================
-- Clavis revamp — P47b: the answers that wait to be marked.
--
--   D1  The staff of a classroom are told which finished sessions hold an
--       answer a teacher has yet to mark (list_unmarked): one row a
--       session, with how many of its answers wait.
--   D2  A stage can be practised again and again, and each go leaves its
--       own answer waiting. A row says whether its session is the
--       student's latest of the stage in the classroom (`latest`): those
--       are the ones a teacher is asked to mark. An earlier one stays as it
--       is, earning nothing for the answer, and can still be marked.
-- ============================================================

CREATE FUNCTION public.list_unmarked(p_classroom_ids uuid[])
RETURNS TABLE (
  session_id uuid,
  classroom_id uuid,
  student_id uuid,
  student_name text,
  topic_name text,
  stage_name text,
  completed_at timestamptz,
  answers integer,
  latest boolean
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT
    ps.id,
    ps.classroom_id,
    ps.student_id,
    p.name,
    t.name,
    sg.name,
    ps.completed_at,
    w.answers,
    NOT EXISTS (
      SELECT 1
      FROM public.practice_sessions later
      WHERE later.classroom_id = ps.classroom_id
        AND later.student_id = ps.student_id
        AND later.stage_id = ps.stage_id
        AND later.completed_at > ps.completed_at
    )
  FROM public.practice_sessions ps
  JOIN public.classroom_students cs
    ON cs.classroom_id = ps.classroom_id AND cs.student_id = ps.student_id
  JOIN public.profiles p ON p.id = ps.student_id
  JOIN public.stages sg ON sg.id = ps.stage_id
  JOIN public.topics t ON t.id = sg.topic_id
  CROSS JOIN LATERAL (
    -- An answer waits while it has no mark and its question is still one a
    -- teacher marks.
    SELECT count(*)::integer AS answers
    FROM public.practice_answers pa
    JOIN public.questions q ON q.id = pa.question_id
    WHERE pa.session_id = ps.id
      AND pa.marks IS NULL
      AND app.item_teacher_marked(q.payload)
  ) AS w
  WHERE ps.classroom_id IN (SELECT app.dashboard_classrooms(p_classroom_ids))
    AND ps.completed_at IS NOT NULL
    AND w.answers > 0
  -- The one that has waited longest first.
  ORDER BY ps.completed_at, ps.id;
$$;

ALTER FUNCTION public.list_unmarked(uuid[]) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.list_unmarked(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_unmarked(uuid[]) TO authenticated, service_role;

COMMENT ON FUNCTION public.list_unmarked(uuid[]) IS
  'The finished practice sessions that hold an answer a teacher has yet to '
  'mark, in the caller''s live classrooms among those named (NULL for every '
  'one): those a teacher teaches and every one of a manager''s organization, '
  'of the students still in them. One row a session, the longest waiting '
  'first, with how many of its answers wait (`answers`) and whether it is the '
  'student''s latest session of its stage in the classroom (`latest`).';

-- What a session's waiting answers are found by: few answers ever wait.
CREATE INDEX idx_practice_answers_unmarked
  ON public.practice_answers (session_id)
  WHERE marks IS NULL;
