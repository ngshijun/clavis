-- ============================================================
-- Clavis revamp — P48b: papers, and the assessments that give them out.
--
--   D1  A PAPER is an ordered list of pool questions with a time limit. It
--       is the platform's (classroom_id NULL: an admin picked its questions,
--       and every classroom of its subject may be given it) or one
--       classroom's (a teacher had it drawn from the pool by criteria).
--       A paper holds references: the question is the pool's.
--   D2  A teacher's paper is GENERATED: topics, a number of questions and a
--       mix of difficulties (generate_paper). The teacher may then swap a
--       question for another like it (swap_paper_question) or take one out.
--   D3  An ASSESSMENT gives a paper to students of a classroom, with or
--       without a due date. Once a paper has been given out it can no
--       longer be changed, so everyone sits the same paper.
--   D4  A student sits an assessment ONCE, against the clock: starting it
--       starts the paper's time limit, the answers are saved as they are
--       given, and it is handed in by the student, or for them when the
--       time is up (a job closes what was left open).
--   D5  Each question earns a share of ITS OWN marks (questions.marks).
--       An answer a teacher marks waits, as in practice, and is given any
--       half mark up to the question's marks.
--   D6  A student sees nothing of how they did until a teacher RELEASES the
--       assessment's results. Then they read it as a practice is read back:
--       their marks and tips, never a right answer.
--   D7  A student reads their assessments only through functions, which
--       keep the marks back until they are released. The tables are for
--       the classroom's staff.
-- ============================================================


-- ------------------------------------------------------------
-- 1. Tables
-- ------------------------------------------------------------

CREATE TABLE public.papers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  subject_id uuid NOT NULL REFERENCES public.subjects (id) ON DELETE CASCADE,
  classroom_id uuid REFERENCES public.classrooms (id) ON DELETE CASCADE,
  title text NOT NULL,
  duration_minutes integer NOT NULL,
  created_by uuid DEFAULT auth.uid() REFERENCES public.profiles (id) ON DELETE SET NULL,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT papers_title_check CHECK (btrim(title) <> '' AND char_length(title) <= 120),
  CONSTRAINT papers_duration_check CHECK (duration_minutes BETWEEN 5 AND 180)
);

CREATE INDEX idx_papers_subject ON public.papers (subject_id);
CREATE INDEX idx_papers_classroom ON public.papers (classroom_id);
CREATE INDEX idx_papers_created_by ON public.papers (created_by);

CREATE TRIGGER update_papers_updated_at
  BEFORE UPDATE ON public.papers
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

COMMENT ON TABLE public.papers IS
  'An assessment paper: an ordered list of pool questions (paper_questions) '
  'with a time limit. classroom_id NULL is a platform paper, put together by '
  'an admin and open to every classroom of its subject; set, it is that '
  'classroom''s own, drawn from the pool for a teacher (generate_paper). A '
  'paper that has been given out (assessments) is no longer changed.';


CREATE TABLE public.paper_questions (
  paper_id uuid NOT NULL REFERENCES public.papers (id) ON DELETE CASCADE,
  question_id uuid NOT NULL REFERENCES public.questions (id) ON DELETE CASCADE,
  "position" integer NOT NULL,
  PRIMARY KEY (paper_id, question_id)
);

CREATE INDEX idx_paper_questions_question ON public.paper_questions (question_id);

COMMENT ON TABLE public.paper_questions IS
  'The questions of a paper, in its order. Each is a question of a pool of '
  'the paper''s subject, by reference: what it says and what it is worth are '
  'the pool''s. Questions on one passage are served together, where the '
  'first of them stands. Written only by the paper functions.';


CREATE TABLE public.assessments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  classroom_id uuid NOT NULL REFERENCES public.classrooms (id) ON DELETE CASCADE,
  -- Checked when the statement ends, so a classroom deleted with its own
  -- papers takes its assessments with them.
  paper_id uuid NOT NULL REFERENCES public.papers (id),
  assigned_by uuid REFERENCES public.profiles (id) ON DELETE SET NULL,
  due_at timestamp with time zone,
  released_at timestamp with time zone,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT assessments_id_classroom_key UNIQUE (id, classroom_id),
  CONSTRAINT assessments_due_after_assigned CHECK (due_at IS NULL OR due_at > created_at)
);

CREATE INDEX idx_assessments_classroom ON public.assessments (classroom_id);
CREATE INDEX idx_assessments_paper ON public.assessments (paper_id);
CREATE INDEX idx_assessments_assigned_by ON public.assessments (assigned_by);

COMMENT ON TABLE public.assessments IS
  'A paper given to students of a classroom (assessment_attempts), due at '
  'due_at or never. The due date closes nothing. released_at is when a '
  'teacher released its results: until then no student is shown how they did.';


CREATE TABLE public.assessment_attempts (
  assessment_id uuid NOT NULL,
  classroom_id uuid NOT NULL,
  student_id uuid NOT NULL,
  started_at timestamp with time zone,
  submitted_at timestamp with time zone,
  answers jsonb,
  marks numeric(6, 2),
  total integer,
  seen_at timestamp with time zone,
  PRIMARY KEY (assessment_id, student_id),
  CONSTRAINT assessment_attempts_assessment_fkey
    FOREIGN KEY (assessment_id, classroom_id)
    REFERENCES public.assessments (id, classroom_id) ON DELETE CASCADE,
  CONSTRAINT assessment_attempts_student_fkey
    FOREIGN KEY (classroom_id, student_id)
    REFERENCES public.classroom_students (classroom_id, student_id) ON DELETE CASCADE,
  CONSTRAINT assessment_attempts_order CHECK (submitted_at IS NULL OR started_at IS NOT NULL),
  CONSTRAINT assessment_attempts_marked CHECK ((submitted_at IS NULL) = (total IS NULL))
);

CREATE INDEX idx_assessment_attempts_student
  ON public.assessment_attempts (classroom_id, student_id);
CREATE INDEX idx_assessment_attempts_open
  ON public.assessment_attempts (started_at)
  WHERE started_at IS NOT NULL AND submitted_at IS NULL;

COMMENT ON TABLE public.assessment_attempts IS
  'One student an assessment was given to, and their one sitting of it: not '
  'started (started_at NULL), being sat, or handed in (submitted_at). While '
  'it is sat, `answers` holds what was last saved, as submit_assessment '
  'takes them; handed in, the answers are rows of assessment_answers and '
  '`marks` of `total` is what they have earned so far. seen_at is when the '
  'teacher who assigned it saw that it was handed in.';


CREATE TABLE public.assessment_answers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  assessment_id uuid NOT NULL,
  student_id uuid NOT NULL,
  question_id uuid REFERENCES public.questions (id) ON DELETE SET NULL,
  selected_options integer[],
  text_answer text,
  response jsonb,
  out_of smallint NOT NULL,
  marks numeric(5, 2),
  CONSTRAINT assessment_answers_attempt_fkey
    FOREIGN KEY (assessment_id, student_id)
    REFERENCES public.assessment_attempts (assessment_id, student_id) ON DELETE CASCADE,
  CONSTRAINT assessment_answers_question_key UNIQUE (assessment_id, student_id, question_id),
  CONSTRAINT assessment_answers_marks_check CHECK (marks >= 0 AND marks <= out_of),
  CONSTRAINT assessment_answers_response_object
    CHECK (response IS NULL OR jsonb_typeof(response) = 'object')
);

CREATE INDEX idx_assessment_answers_question ON public.assessment_answers (question_id);
CREATE INDEX idx_assessment_answers_unmarked
  ON public.assessment_answers (assessment_id, student_id)
  WHERE marks IS NULL;

COMMENT ON TABLE public.assessment_answers IS
  'The answers of a sitting that was handed in, one row a question of the '
  'paper, an unanswered one with no answer in it. `marks` of `out_of` is '
  'what the answer earned; NULL while it waits for a teacher to mark it.';


-- ------------------------------------------------------------
-- 2. Who may read a paper, and whether it is still open to change
-- ------------------------------------------------------------

CREATE FUNCTION app.paper_assigned(p_paper_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT EXISTS (SELECT 1 FROM public.assessments a WHERE a.paper_id = p_paper_id);
$$;

COMMENT ON FUNCTION app.paper_assigned(uuid) IS
  'Whether a paper has been given out in any classroom. Such a paper is no '
  'longer changed or deleted.';


CREATE FUNCTION app.can_use_paper(p_paper_id uuid, p_classroom_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.papers p
    JOIN public.classrooms c ON c.id = p_classroom_id
    WHERE p.id = p_paper_id
      AND (p.classroom_id = c.id OR (p.classroom_id IS NULL AND p.subject_id = c.subject_id))
  );
$$;

COMMENT ON FUNCTION app.can_use_paper(uuid, uuid) IS
  'Whether a paper is one a classroom can be given: its own, or a platform '
  'paper of its subject.';


CREATE FUNCTION app.can_read_paper(p_paper_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT (SELECT app.is_admin()) OR EXISTS (
    SELECT 1
    FROM public.papers p
    JOIN public.classrooms c
      ON c.id = p.classroom_id
      OR (p.classroom_id IS NULL AND c.subject_id = p.subject_id)
    WHERE p.id = p_paper_id
      AND c.id = ANY (app.staff_classroom_ids())
  );
$$;

COMMENT ON FUNCTION app.can_read_paper(uuid) IS
  'Whether the caller may read a paper, answer keys included: an admin, the '
  'staff of the classroom it belongs to, and for a platform paper the staff '
  'of any classroom of its subject.';


-- ------------------------------------------------------------
-- 3. Row level security and grants (D7)
-- ------------------------------------------------------------

ALTER TABLE public.papers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.paper_questions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.assessments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.assessment_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.assessment_answers ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.papers, public.paper_questions, public.assessments,
  public.assessment_attempts, public.assessment_answers
  FROM PUBLIC, anon, authenticated;

GRANT SELECT, DELETE ON public.papers TO authenticated;
GRANT INSERT (subject_id, title, duration_minutes) ON public.papers TO authenticated;
GRANT UPDATE (title, duration_minutes) ON public.papers TO authenticated;
GRANT SELECT, DELETE ON public.paper_questions TO authenticated;
GRANT SELECT, DELETE ON public.assessments TO authenticated;
GRANT SELECT ON public.assessment_attempts TO authenticated;
GRANT SELECT ON public.assessment_answers TO authenticated;

CREATE POLICY "Read papers: admin, staff it is for"
  ON public.papers FOR SELECT TO authenticated
  USING ((SELECT app.can_read_paper(id)));

CREATE POLICY "Create papers: admin, platform"
  ON public.papers FOR INSERT TO authenticated
  WITH CHECK ((SELECT app.is_admin()) AND classroom_id IS NULL);

CREATE POLICY "Update papers: admin platform, classroom teacher; not given out"
  ON public.papers FOR UPDATE TO authenticated
  USING (
    (
      ((SELECT app.is_admin()) AND classroom_id IS NULL)
      OR classroom_id = ANY ((SELECT app.taught_classroom_ids())::uuid[])
    )
    AND NOT (SELECT app.paper_assigned(id))
  );

CREATE POLICY "Delete papers: admin platform, classroom teacher"
  ON public.papers FOR DELETE TO authenticated
  USING (
    ((SELECT app.is_admin()) AND classroom_id IS NULL)
    OR classroom_id = ANY ((SELECT app.taught_classroom_ids())::uuid[])
  );

CREATE POLICY "Read paper questions: whoever reads the paper"
  ON public.paper_questions FOR SELECT TO authenticated
  USING ((SELECT app.can_read_paper(paper_id)));

CREATE POLICY "Remove paper questions: classroom teacher; not given out"
  ON public.paper_questions FOR DELETE TO authenticated
  USING (
    EXISTS (
      SELECT 1
      FROM public.papers p
      WHERE p.id = paper_id
        AND p.classroom_id = ANY ((SELECT app.taught_classroom_ids())::uuid[])
    )
    AND NOT (SELECT app.paper_assigned(paper_id))
  );

-- An admin reads them to know which papers have been given out.
CREATE POLICY "Read assessments: classroom staff, admin"
  ON public.assessments FOR SELECT TO authenticated
  USING (
    classroom_id = ANY ((SELECT app.staff_classroom_ids())::uuid[])
    OR (SELECT app.is_admin())
  );

CREATE POLICY "Delete assessments: classroom teacher"
  ON public.assessments FOR DELETE TO authenticated
  USING (classroom_id = ANY ((SELECT app.taught_classroom_ids())::uuid[]));

CREATE POLICY "Read assessment attempts: classroom staff"
  ON public.assessment_attempts FOR SELECT TO authenticated
  USING (classroom_id = ANY ((SELECT app.staff_classroom_ids())::uuid[]));

CREATE POLICY "Read assessment answers: whoever reads the attempt"
  ON public.assessment_answers FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1
      FROM public.assessment_attempts a
      WHERE a.assessment_id = assessment_answers.assessment_id
        AND a.student_id = assessment_answers.student_id
    )
  );


-- ------------------------------------------------------------
-- 4. A paper's questions are pool questions of its subject (D1)
-- ------------------------------------------------------------

CREATE FUNCTION public.check_paper_question()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM public.questions q
    JOIN public.stages sg ON sg.id = q.stage_id
    JOIN public.topics t ON t.id = sg.topic_id
    JOIN public.papers p ON p.subject_id = t.subject_id
    WHERE q.id = NEW.question_id
      AND sg.kind = 'pool'
      AND p.id = NEW.paper_id
  ) THEN
    RAISE EXCEPTION 'Question % is not in the pool of the subject of paper %',
      NEW.question_id, NEW.paper_id;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.check_paper_question() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER paper_questions_check
  BEFORE INSERT OR UPDATE OF paper_id, question_id ON public.paper_questions
  FOR EACH ROW EXECUTE FUNCTION public.check_paper_question();


-- ------------------------------------------------------------
-- 5. An admin's paper: its questions, picked and ordered (D1)
-- ------------------------------------------------------------

CREATE FUNCTION public.set_paper_questions(p_paper_id uuid, p_question_ids uuid[])
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  IF NOT (SELECT app.is_admin()) THEN
    RAISE EXCEPTION 'Only platform admins put a paper together' USING ERRCODE = '42501';
  END IF;

  PERFORM 1 FROM public.papers p WHERE p.id = p_paper_id AND p.classroom_id IS NULL FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Paper not found: %', p_paper_id;
  END IF;
  IF app.paper_assigned(p_paper_id) THEN
    RAISE EXCEPTION 'Paper % has been given out and is no longer changed', p_paper_id
      USING ERRCODE = 'PT409';
  END IF;
  IF (SELECT count(*) <> count(DISTINCT i.id) FROM unnest(p_question_ids) AS i(id)) THEN
    RAISE EXCEPTION 'A paper holds a question once';
  END IF;

  DELETE FROM public.paper_questions pq
  WHERE pq.paper_id = p_paper_id
    AND NOT (pq.question_id = ANY (COALESCE(p_question_ids, '{}')));

  INSERT INTO public.paper_questions (paper_id, question_id, "position")
  SELECT p_paper_id, i.id, i.ord
  FROM unnest(p_question_ids) WITH ORDINALITY AS i(id, ord)
  ON CONFLICT (paper_id, question_id) DO UPDATE SET "position" = EXCLUDED."position";
END;
$$;

COMMENT ON FUNCTION public.set_paper_questions(uuid, uuid[]) IS
  'Makes a platform paper''s questions exactly the ones named, in that '
  'order. Admin only. Refused once the paper has been given out (PT409), '
  'and for a question that is not in a pool of the paper''s subject.';


CREATE FUNCTION public.get_paper_questions(p_paper_id uuid)
RETURNS TABLE (
  question_id uuid,
  number integer,
  topic_id uuid,
  passage_id uuid,
  difficulty public.question_difficulty,
  marks integer,
  payload jsonb
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  IF NOT app.can_read_paper(p_paper_id) THEN
    RAISE EXCEPTION 'Not authorized to read paper %', p_paper_id USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT s.question_id, s.number, sg.topic_id, s.passage_id, q.difficulty, s.marks, s.payload
  FROM app.paper_sequence(p_paper_id) AS s
  JOIN public.questions q ON q.id = s.question_id
  JOIN public.stages sg ON sg.id = q.stage_id
  ORDER BY s.number;
END;
$$;

COMMENT ON FUNCTION public.get_paper_questions(uuid) IS
  'A paper''s questions as they are served, in order, with the whole payload '
  '(answer keys and tips), the topic each is filed under, its difficulty and '
  'its marks. For whoever may read the paper (app.can_read_paper).';


-- ------------------------------------------------------------
-- 6. A paper as it is served and marked (D5)
-- ------------------------------------------------------------

CREATE FUNCTION app.paper_sequence(p_paper_id uuid)
RETURNS TABLE (
  number integer,
  entry_position integer,
  passage_id uuid,
  question_id uuid,
  payload jsonb,
  marks integer
)
LANGUAGE sql
STABLE
SET search_path TO ''
AS $$
  WITH placed AS (
    SELECT
      pq.question_id,
      pq."position",
      q.passage_id,
      q.payload,
      q.marks,
      -- A passage stands where the first of its questions does.
      min(pq."position") OVER (PARTITION BY COALESCE(q.passage_id, q.id)) AS entry_at
    FROM public.paper_questions pq
    JOIN public.questions q ON q.id = pq.question_id
    WHERE pq.paper_id = p_paper_id
  )
  SELECT
    row_number() OVER (ORDER BY p.entry_at, p."position", p.question_id)::integer,
    dense_rank() OVER (ORDER BY p.entry_at)::integer,
    p.passage_id,
    p.question_id,
    p.payload,
    p.marks::integer
  FROM placed p;
$$;

COMMENT ON FUNCTION app.paper_sequence(uuid) IS
  'Every question of a paper with its 1-based number in the paper''s order, '
  'the questions of one passage together where the first of them stands. '
  'Returns the whole payload, keys included, and the marks each is worth. '
  'Internal to the paper functions.';


CREATE FUNCTION app.serve_paper(p_paper_id uuid, p_seed text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path TO ''
AS $$
DECLARE
  v_seed text := COALESCE(p_seed, '');
  v_paper jsonb;
  v_entries jsonb;
  v_total integer;
  v_marks integer;
BEGIN
  SELECT jsonb_build_object(
    'id', p.id, 'title', p.title, 'duration_minutes', p.duration_minutes
  )
  INTO v_paper
  FROM public.papers p
  WHERE p.id = p_paper_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Paper not found: %', p_paper_id;
  END IF;

  -- One block an entry: a question alone, or a passage's questions together.
  WITH block AS (
    SELECT
      s.entry_position,
      s.passage_id,
      count(*) AS question_count,
      sum(s.marks) AS marks,
      jsonb_agg(
        jsonb_build_object(
          'id', s.question_id,
          'number', s.number,
          'marks', s.marks,
          'item', app.sanitize_item_payload(
            s.payload, v_seed || s.question_id::text, 'question-images'
          )
        )
        ORDER BY s.number
      ) AS questions
    FROM app.paper_sequence(p_paper_id) AS s
    GROUP BY s.entry_position, s.passage_id
  )
  SELECT
    COALESCE(
      jsonb_agg(
        CASE
          WHEN b.passage_id IS NULL THEN
            jsonb_build_object('kind', 'question') || (b.questions->0)
          ELSE
            jsonb_build_object(
              'kind', 'passage',
              'id', p.id,
              'title', p.title,
              'body', p.body,
              'questions', b.questions
            )
            || app.item_image(jsonb_build_object('image_path', p.image_path), 'question-images')
        END
        ORDER BY b.entry_position
      ),
      '[]'::jsonb
    ),
    COALESCE(sum(b.question_count), 0)::integer,
    COALESCE(sum(b.marks), 0)::integer
  INTO v_entries, v_total, v_marks
  FROM block b
  LEFT JOIN public.passages p ON p.id = b.passage_id;

  RETURN jsonb_build_object(
    'paper', v_paper, 'total', v_total, 'marks', v_marks, 'entries', v_entries
  );
END;
$$;

COMMENT ON FUNCTION app.serve_paper(uuid, text) IS
  'A paper as a student gets it: {paper: {id, title, duration_minutes}, '
  'total (questions), marks (what the paper is out of), entries}. An entry '
  'is as app.serve_stage makes it, each question with the marks it is worth; '
  'the lists a question mixes up are mixed by the seed. Never a key or a '
  'tip. Raises when the paper does not exist. Internal to the paper RPCs.';


-- The one reading of a posted list of answers, which a stage's and a
-- paper's answers both come from.
CREATE FUNCTION app.read_answers(p_answers jsonb)
RETURNS TABLE (
  question_id text,
  selected_options integer[],
  text_answer text,
  response jsonb
)
LANGUAGE sql
IMMUTABLE
SET search_path TO ''
AS $_$
  WITH answer AS (
    -- One answer a question; HAVING drops a question that was named twice.
    SELECT
      e.elem->>'question_id' AS question_id,
      jsonb_agg(e.elem)->0 AS given
    FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(p_answers) = 'array' THEN p_answers ELSE '[]'::jsonb END
    ) AS e(elem)
    WHERE jsonb_typeof(e.elem) = 'object'
      AND e.elem->>'question_id' IS NOT NULL
    GROUP BY 1
    HAVING count(*) = 1
  )
  SELECT
    a.question_id,
    -- No pick at all is NULL, as a question that is not picked from has it.
    NULLIF(p.picks, '{}'),
    CASE WHEN jsonb_typeof(a.given->'text_answer') = 'string' THEN a.given->>'text_answer' END,
    CASE WHEN jsonb_typeof(a.given->'response') = 'object' THEN a.given->'response' END
  FROM answer a
  CROSS JOIN LATERAL (
    SELECT ARRAY(
      -- Nine digits always fit an integer, and no question has an option
      -- numbered higher. Anything else is a pick of nothing: NULL.
      SELECT CASE
        WHEN jsonb_typeof(o.elem) = 'number' AND o.elem #>> '{}' ~ '^-?[0-9]{1,9}$'
          THEN (o.elem #>> '{}')::integer
      END
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(a.given->'selected_options') = 'array'
             THEN a.given->'selected_options' ELSE '[]'::jsonb END
      ) WITH ORDINALITY AS o(elem, ord)
      ORDER BY o.ord
    ) AS picks
  ) AS p;
$_$;

COMMENT ON FUNCTION app.read_answers(jsonb) IS
  'A posted list of answers, [{question_id, selected_options, text_answer, '
  'response}], read in the three shapes the grader takes: one row a question '
  'that was answered once. A question answered twice is left out, and a '
  'malformed list never raises.';


CREATE OR REPLACE FUNCTION app.stage_answers(p_stage_id uuid, p_answers jsonb)
RETURNS TABLE (
  number integer,
  question_id uuid,
  payload jsonb,
  selected_options integer[],
  text_answer text,
  response jsonb
)
LANGUAGE sql
STABLE
SET search_path TO ''
AS $$
  SELECT
    s.number,
    s.question_id,
    s.payload,
    a.selected_options,
    a.text_answer,
    a.response
  FROM app.stage_question_sequence(p_stage_id, NULL) AS s
  LEFT JOIN app.read_answers(p_answers) AS a ON a.question_id = s.question_id::text;
$$;


CREATE FUNCTION app.paper_marks(p_paper_id uuid, p_answers jsonb, p_given jsonb)
RETURNS TABLE (
  number integer,
  question_id uuid,
  payload jsonb,
  selected_options integer[],
  text_answer text,
  response jsonb,
  out_of integer,
  correct integer,
  total integer,
  right_parts text[],
  share numeric
)
LANGUAGE sql
STABLE
SET search_path TO ''
AS $$
  WITH read AS (
    SELECT
      s.number,
      s.question_id,
      s.payload,
      s.marks AS out_of,
      a.selected_options,
      a.text_answer,
      a.response,
      app.item_teacher_marked(s.payload) AS by_teacher,
      -- A teacher's marks for an answer that was given, as a share of what
      -- the question is worth: NULL while it waits. One left empty has
      -- earned nothing.
      CASE
        WHEN app.item_typed(a.text_answer) = '' IS NOT FALSE THEN 0
        -- Marks given when the question was worth more are the whole of it now.
        WHEN (p_given->>(s.question_id::text))::numeric >= s.marks THEN 1
        ELSE (p_given->>(s.question_id::text))::numeric / s.marks
      END AS given,
      g.correct,
      g.total,
      g.right_parts
    FROM app.paper_sequence(p_paper_id) AS s
    LEFT JOIN app.read_answers(p_answers) AS a ON a.question_id = s.question_id::text
    CROSS JOIN LATERAL app.grade_item_response(
      s.payload, a.selected_options, a.text_answer, a.response
    ) AS g
  )
  SELECT
    r.number,
    r.question_id,
    r.payload,
    r.selected_options,
    r.text_answer,
    r.response,
    r.out_of,
    -- A teacher's question has one part, right when it has every mark.
    CASE WHEN r.by_teacher THEN (COALESCE(r.given, 0) = 1)::integer ELSE r.correct END,
    CASE WHEN r.by_teacher THEN 1 ELSE r.total END,
    CASE WHEN r.by_teacher THEN '{}'::text[] ELSE r.right_parts END,
    CASE
      WHEN r.by_teacher THEN r.given
      WHEN r.total > 0 THEN round(r.correct::numeric / r.total, 4)
      ELSE 0
    END
  FROM read r;
$$;

COMMENT ON FUNCTION app.paper_marks(uuid, jsonb, jsonb) IS
  'A paper''s answers marked, one row a question in the paper''s order, the '
  'unanswered ones included. `share` is the part of the question''s marks '
  '(out_of) that was earned, 0 to 1: parts right of parts in the question. '
  'An answer to a question a teacher marks is not graded: its share comes '
  'from p_given, {question_id: marks earned}, and is NULL where p_given '
  'holds none, which is an answer that waits. Internal to the paper RPCs.';


CREATE FUNCTION app.mark_paper_answers(p_paper_id uuid, p_answers jsonb, p_given jsonb)
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path TO ''
AS $$
  SELECT jsonb_build_object(
    -- An answer that waits adds nothing.
    'marks', COALESCE(sum(round(m.share * m.out_of, 2)), 0),
    'total', COALESCE(sum(m.out_of), 0),
    'questions', COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'question_id', m.question_id,
          'correct', m.correct,
          'total', m.total,
          'right', to_jsonb(m.right_parts),
          'marks', m.share,
          'out_of', m.out_of,
          -- Tips are for an answer that fell short of every mark.
          'tips', CASE
            WHEN m.share < 1 THEN app.item_tips(m.payload, m.selected_options)
            ELSE '[]'::jsonb
          END
        )
        ORDER BY m.number
      ),
      '[]'::jsonb
    )
  )
  FROM app.paper_marks(p_paper_id, p_answers, p_given) AS m;
$$;

COMMENT ON FUNCTION app.mark_paper_answers(uuid, jsonb, jsonb) IS
  'A paper''s answers marked as app.mark_stage_answers marks a stage''s, '
  'each question out of its own marks: {marks, total, questions: '
  '[{question_id, correct, total, right, marks (the share earned, 0 to 1, '
  'NULL while it waits), out_of, tips}]}. Never a right answer.';


-- ------------------------------------------------------------
-- 7. A paper drawn from the pool for a teacher (D2)
-- ------------------------------------------------------------

CREATE FUNCTION public.generate_paper(
  p_classroom_id uuid,
  p_title text,
  p_duration_minutes integer,
  p_topic_ids uuid[],
  p_count integer,
  p_low integer,
  p_medium integer,
  p_high integer
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_subject_id uuid;
  v_paper_id uuid;
BEGIN
  IF NOT app.is_classroom_teacher(p_classroom_id) THEN
    RAISE EXCEPTION 'Not a teacher of classroom %', p_classroom_id USING ERRCODE = '42501';
  END IF;
  IF p_count IS NULL OR p_count NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'A paper has 1 to 100 questions' USING ERRCODE = '22023';
  END IF;
  IF p_low < 0 OR p_medium < 0 OR p_high < 0 OR p_low + p_medium + p_high <> 100 THEN
    RAISE EXCEPTION 'The difficulty mix is three shares of 100' USING ERRCODE = '22023';
  END IF;

  SELECT c.subject_id INTO v_subject_id FROM public.classrooms c WHERE c.id = p_classroom_id;

  IF COALESCE(cardinality(p_topic_ids), 0) = 0 OR EXISTS (
    SELECT 1
    FROM unnest(p_topic_ids) AS i(id)
    LEFT JOIN public.topics t ON t.id = i.id AND t.subject_id = v_subject_id
    WHERE t.id IS NULL
  ) THEN
    RAISE EXCEPTION 'A paper is drawn from topics of the classroom''s subject'
      USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.papers (subject_id, classroom_id, title, duration_minutes, created_by)
  VALUES (v_subject_id, p_classroom_id, btrim(p_title), p_duration_minutes, (SELECT auth.uid()))
  RETURNING id INTO v_paper_id;

  WITH quota AS (
    -- The count shared out by the mix, the questions left over going to the
    -- difficulties with the largest remainders.
    SELECT
      w.difficulty,
      floor(p_count * w.share / 100.0)::integer
        + (row_number() OVER (
            ORDER BY p_count * w.share / 100.0 - floor(p_count * w.share / 100.0) DESC, w.share DESC
          ) <= p_count - sum(floor(p_count * w.share / 100.0)) OVER ())::integer AS wanted
    FROM (VALUES ('low', p_low), ('medium', p_medium), ('high', p_high)) AS w(difficulty, share)
  ),
  pool AS MATERIALIZED (
    SELECT q.id, q.difficulty, t.id AS topic_id, t.display_order AS topic_order, random() AS dealt
    FROM public.questions q
    JOIN public.stages sg ON sg.id = q.stage_id AND sg.kind = 'pool'
    JOIN public.topics t ON t.id = sg.topic_id
    WHERE t.id = ANY (p_topic_ids)
  ),
  ranked AS (
    -- Within a difficulty the topics take turns, so each is drawn from
    -- before any is drawn from twice.
    SELECT
      p.*,
      row_number() OVER (PARTITION BY p.difficulty ORDER BY p.turn, p.dealt) AS place
    FROM (
      SELECT
        pool.*,
        row_number() OVER (PARTITION BY pool.difficulty, pool.topic_id ORDER BY pool.dealt) AS turn
      FROM pool
    ) AS p
  ),
  drawn AS (
    SELECT r.id
    FROM ranked r
    JOIN quota q ON q.difficulty = r.difficulty::text
    WHERE r.place <= q.wanted
  ),
  filled AS (
    -- A difficulty the pool is short of is made up from the others.
    SELECT pool.id
    FROM pool
    WHERE pool.id NOT IN (SELECT d.id FROM drawn d)
    ORDER BY pool.dealt
    LIMIT GREATEST(p_count - (SELECT count(*) FROM drawn), 0)
  )
  INSERT INTO public.paper_questions (paper_id, question_id, "position")
  SELECT
    v_paper_id,
    pool.id,
    -- Topic by topic in the curriculum's order, the easier questions first.
    row_number() OVER (ORDER BY pool.topic_order, pool.topic_id, pool.difficulty, pool.dealt)
  FROM pool
  WHERE pool.id IN (SELECT d.id FROM drawn d UNION ALL SELECT f.id FROM filled f);

  IF NOT FOUND THEN
    RAISE EXCEPTION 'The pool has no question for these topics' USING ERRCODE = 'P0002';
  END IF;

  RETURN v_paper_id;
END;
$$;

COMMENT ON FUNCTION public.generate_paper(uuid, text, integer, uuid[], integer, integer, integer, integer) IS
  'Draws a paper for a classroom from the pool and returns its id: p_count '
  'questions from the pools of the topics named, shared between low, medium '
  'and high by the three percentages, the topics taking turns. A difficulty '
  'the pool is short of is made up from the others, and a pool smaller than '
  'p_count gives what it has. Refused unless the caller teaches the '
  'classroom and the topics are of its subject; P0002 when the pool has '
  'nothing for them.';


CREATE FUNCTION public.swap_paper_question(p_paper_id uuid, p_question_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_position integer;
  v_topic_id uuid;
  v_difficulty public.question_difficulty;
  v_other uuid;
BEGIN
  PERFORM 1
  FROM public.papers p
  WHERE p.id = p_paper_id
    AND p.classroom_id = ANY (app.taught_classroom_ids())
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Paper not found: %', p_paper_id USING ERRCODE = '42501';
  END IF;
  IF app.paper_assigned(p_paper_id) THEN
    RAISE EXCEPTION 'Paper % has been given out and is no longer changed', p_paper_id
      USING ERRCODE = 'PT409';
  END IF;

  SELECT pq."position", sg.topic_id, q.difficulty
  INTO v_position, v_topic_id, v_difficulty
  FROM public.paper_questions pq
  JOIN public.questions q ON q.id = pq.question_id
  JOIN public.stages sg ON sg.id = q.stage_id
  WHERE pq.paper_id = p_paper_id
    AND pq.question_id = p_question_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Question % is not in paper %', p_question_id, p_paper_id;
  END IF;

  -- Another of the same topic that the paper does not hold, of the same
  -- difficulty if the pool has one.
  SELECT q.id
  INTO v_other
  FROM public.questions q
  JOIN public.stages sg ON sg.id = q.stage_id AND sg.kind = 'pool'
  WHERE sg.topic_id = v_topic_id
    AND NOT EXISTS (
      SELECT 1 FROM public.paper_questions pq
      WHERE pq.paper_id = p_paper_id AND pq.question_id = q.id
    )
  ORDER BY (q.difficulty = v_difficulty) DESC, random()
  LIMIT 1;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The pool has no other question for this topic' USING ERRCODE = 'P0002';
  END IF;

  DELETE FROM public.paper_questions pq
  WHERE pq.paper_id = p_paper_id AND pq.question_id = p_question_id;
  INSERT INTO public.paper_questions (paper_id, question_id, "position")
  VALUES (p_paper_id, v_other, v_position);

  RETURN v_other;
END;
$$;

COMMENT ON FUNCTION public.swap_paper_question(uuid, uuid) IS
  'Replaces one question of a classroom''s paper with another of the same '
  'topic that the paper does not hold, of the same difficulty where the pool '
  'has one, and returns the new question''s id. Refused unless the caller '
  'teaches the paper''s classroom; PT409 once the paper has been given out, '
  'P0002 when the pool has no other.';


-- ------------------------------------------------------------
-- 8. Giving a paper out (D3)
-- ------------------------------------------------------------

CREATE FUNCTION public.assign_paper(
  p_classroom_id uuid,
  p_paper_id uuid,
  p_student_ids uuid[],
  p_due_at timestamp with time zone
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_assessment_id uuid;
BEGIN
  IF NOT app.is_classroom_teacher(p_classroom_id) THEN
    RAISE EXCEPTION 'Not a teacher of classroom %', p_classroom_id USING ERRCODE = '42501';
  END IF;
  IF NOT app.can_use_paper(p_paper_id, p_classroom_id)
     OR NOT EXISTS (SELECT 1 FROM public.paper_questions pq WHERE pq.paper_id = p_paper_id)
  THEN
    RAISE EXCEPTION 'Paper % cannot be given to classroom %', p_paper_id, p_classroom_id;
  END IF;
  IF COALESCE(cardinality(p_student_ids), 0) = 0 THEN
    RAISE EXCEPTION 'An assessment is given to at least one student';
  END IF;

  INSERT INTO public.assessments (classroom_id, paper_id, assigned_by, due_at)
  VALUES (p_classroom_id, p_paper_id, (SELECT auth.uid()), p_due_at)
  RETURNING id INTO v_assessment_id;

  -- The foreign key refuses anyone who is not a student of the classroom.
  INSERT INTO public.assessment_attempts (assessment_id, classroom_id, student_id)
  SELECT DISTINCT v_assessment_id, p_classroom_id, s.student_id
  FROM unnest(p_student_ids) AS s(student_id);

  RETURN v_assessment_id;
END;
$$;

COMMENT ON FUNCTION public.assign_paper(uuid, uuid, uuid[], timestamp with time zone) IS
  'Gives a paper to the students named in a classroom, due at p_due_at or '
  'never, and returns the assessment''s id. Refused unless the caller is a '
  'teacher of the classroom, the classroom is live, the paper is its own or '
  'a platform paper of its subject and has a question, and every student '
  'named is a student of it.';


-- ------------------------------------------------------------
-- 9. Sitting an assessment (D4)
-- ------------------------------------------------------------

-- How long after the time is up an answer is still taken: the time a
-- hand-in needs to arrive.
CREATE FUNCTION app.attempt_grace()
RETURNS interval
LANGUAGE sql
IMMUTABLE
SET search_path TO ''
AS $$ SELECT interval '30 seconds'; $$;


CREATE FUNCTION public.list_own_assessments(p_classroom_ids uuid[])
RETURNS TABLE (
  assessment_id uuid,
  classroom_id uuid,
  title text,
  questions integer,
  out_of integer,
  duration_minutes integer,
  assigned_at timestamp with time zone,
  due_at timestamp with time zone,
  started_at timestamp with time zone,
  ends_at timestamp with time zone,
  submitted_at timestamp with time zone,
  released boolean,
  marks numeric,
  total integer
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT
    s.id,
    s.classroom_id,
    p.title,
    c.questions,
    c.out_of,
    p.duration_minutes,
    s.created_at,
    s.due_at,
    a.started_at,
    a.started_at + make_interval(mins => p.duration_minutes),
    a.submitted_at,
    s.released_at IS NOT NULL,
    -- How they did is kept back until the results are released.
    CASE WHEN s.released_at IS NOT NULL THEN a.marks END,
    CASE WHEN s.released_at IS NOT NULL THEN a.total END
  FROM public.assessment_attempts a
  JOIN public.assessments s ON s.id = a.assessment_id
  JOIN public.papers p ON p.id = s.paper_id
  CROSS JOIN LATERAL (
    SELECT count(*)::integer AS questions, COALESCE(sum(q.marks), 0)::integer AS out_of
    FROM public.paper_questions pq
    JOIN public.questions q ON q.id = pq.question_id
    WHERE pq.paper_id = p.id
  ) AS c
  WHERE a.student_id = (SELECT auth.uid())
    AND a.classroom_id = ANY (app.enrolled_classroom_ids())
    AND (p_classroom_ids IS NULL OR a.classroom_id = ANY (p_classroom_ids))
  ORDER BY s.created_at DESC;
$$;

COMMENT ON FUNCTION public.list_own_assessments(uuid[]) IS
  'The assessments the caller has been given in their live classrooms, among '
  'those named (NULL for every one), the latest first: the paper''s title, '
  'how many questions and marks it has and how long it allows; when it was '
  'started, when its time is up and when it was handed in; and, once its '
  'results are released, the marks earned of the total.';


CREATE FUNCTION public.start_assessment(p_assessment_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_started timestamp with time zone;
BEGIN
  SELECT a.started_at
  INTO v_started
  FROM public.assessment_attempts a
  JOIN public.assessments s ON s.id = a.assessment_id
  WHERE a.assessment_id = p_assessment_id
    AND a.student_id = (SELECT auth.uid())
    AND a.classroom_id = ANY (app.enrolled_classroom_ids())
    AND EXISTS (SELECT 1 FROM public.paper_questions pq WHERE pq.paper_id = s.paper_id)
  FOR UPDATE OF a;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No assessment to start' USING ERRCODE = '42501';
  END IF;

  -- Started once: starting it again leaves the clock as it is.
  IF v_started IS NULL THEN
    UPDATE public.assessment_attempts a
    SET started_at = now(), answers = '[]'::jsonb
    WHERE a.assessment_id = p_assessment_id
      AND a.student_id = (SELECT auth.uid());
  END IF;
END;
$$;

COMMENT ON FUNCTION public.start_assessment(uuid) IS
  'Starts the caller''s one sitting of an assessment, and with it the '
  'paper''s time limit. Starting one already started changes nothing. '
  'Refused unless the caller was given the assessment in a live classroom '
  'they are a student of.';


CREATE FUNCTION public.sit_assessment(p_assessment_id uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT jsonb_build_object(
    -- Mixed by the sitting itself, so it reads the same every time.
    'run', app.serve_paper(s.paper_id, a.assessment_id::text || a.student_id::text),
    'answers', COALESCE(a.answers, '[]'::jsonb),
    'ends_at', a.started_at + make_interval(mins => p.duration_minutes),
    'now', now()
  )
  FROM public.assessment_attempts a
  JOIN public.assessments s ON s.id = a.assessment_id
  JOIN public.papers p ON p.id = s.paper_id
  WHERE a.assessment_id = p_assessment_id
    AND a.student_id = (SELECT auth.uid())
    AND a.classroom_id = ANY (app.enrolled_classroom_ids())
    AND a.started_at IS NOT NULL
    AND a.submitted_at IS NULL;
$$;

COMMENT ON FUNCTION public.sit_assessment(uuid) IS
  'The caller''s sitting of an assessment while it is open: {run '
  '(app.serve_paper), answers (as last saved), ends_at, now}. NULL when it '
  'has not been started or has been handed in.';


CREATE FUNCTION public.save_assessment_answers(p_assessment_id uuid, p_answers jsonb)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  IF jsonb_typeof(p_answers) IS DISTINCT FROM 'array' OR pg_column_size(p_answers) > 262144 THEN
    RETURN false;
  END IF;

  UPDATE public.assessment_attempts a
  SET answers = p_answers
  FROM public.assessments s
  JOIN public.papers p ON p.id = s.paper_id
  WHERE s.id = a.assessment_id
    AND a.assessment_id = p_assessment_id
    AND a.student_id = (SELECT auth.uid())
    AND a.started_at IS NOT NULL
    AND a.submitted_at IS NULL
    AND now() <= a.started_at + make_interval(mins => p.duration_minutes) + app.attempt_grace();
  RETURN FOUND;
END;
$$;

COMMENT ON FUNCTION public.save_assessment_answers(uuid, jsonb) IS
  'Keeps the caller''s answers so far to an assessment they are sitting, as '
  'submit_assessment takes them, and says whether they were kept. They are '
  'not once the time is up or the sitting is handed in.';


CREATE FUNCTION app.hand_in_attempt(p_assessment_id uuid, p_student_id uuid)
RETURNS void
LANGUAGE plpgsql
SET search_path TO ''
AS $$
DECLARE
  v_paper_id uuid;
  v_answers jsonb;
  v_ends_at timestamp with time zone;
BEGIN
  SELECT s.paper_id, a.answers, a.started_at + make_interval(mins => p.duration_minutes)
  INTO v_paper_id, v_answers, v_ends_at
  FROM public.assessment_attempts a
  JOIN public.assessments s ON s.id = a.assessment_id
  JOIN public.papers p ON p.id = s.paper_id
  WHERE a.assessment_id = p_assessment_id
    AND a.student_id = p_student_id
    AND a.started_at IS NOT NULL
    AND a.submitted_at IS NULL
  FOR UPDATE OF a;
  IF NOT FOUND THEN
    RETURN;
  END IF;

  -- One row a question of the paper, an unanswered one with no answer in it.
  INSERT INTO public.assessment_answers (
    assessment_id, student_id, question_id, selected_options, text_answer, response, out_of, marks
  )
  SELECT
    p_assessment_id,
    p_student_id,
    m.question_id,
    m.selected_options,
    m.text_answer,
    m.response,
    m.out_of,
    round(m.share * m.out_of, 2)
  FROM app.paper_marks(v_paper_id, COALESCE(v_answers, '[]'::jsonb), '{}'::jsonb) AS m;

  UPDATE public.assessment_attempts a
  SET
    -- Handed in for them after the time was up, it was handed in then.
    submitted_at = LEAST(now(), v_ends_at),
    answers = NULL,
    marks = t.marks,
    total = t.total
  FROM (
    SELECT COALESCE(sum(aa.marks), 0) AS marks, COALESCE(sum(aa.out_of), 0)::integer AS total
    FROM public.assessment_answers aa
    WHERE aa.assessment_id = p_assessment_id
      AND aa.student_id = p_student_id
  ) AS t
  WHERE a.assessment_id = p_assessment_id
    AND a.student_id = p_student_id;
END;
$$;

COMMENT ON FUNCTION app.hand_in_attempt(uuid, uuid) IS
  'Hands in an open sitting: marks the answers last saved (app.paper_marks), '
  'records one answer a question and the marks they come to, and closes it. '
  'An answer a teacher marks waits and adds nothing yet. Does nothing to a '
  'sitting that is not open. Internal.';


CREATE FUNCTION public.submit_assessment(p_assessment_id uuid, p_answers jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  -- The answers posted are taken while the time lasts. After that the
  -- sitting is handed in with what was last saved in time.
  PERFORM public.save_assessment_answers(p_assessment_id, p_answers);

  IF NOT EXISTS (
    SELECT 1
    FROM public.assessment_attempts a
    WHERE a.assessment_id = p_assessment_id
      AND a.student_id = (SELECT auth.uid())
      AND a.started_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'No sitting to hand in' USING ERRCODE = '42501';
  END IF;

  PERFORM app.hand_in_attempt(p_assessment_id, (SELECT auth.uid()));
END;
$$;

COMMENT ON FUNCTION public.submit_assessment(uuid, jsonb) IS
  'Hands in the caller''s sitting of an assessment with the answers posted, '
  '[{question_id, selected_options, text_answer, response}]; posted after '
  'the time was up, with the answers last saved in time instead. Handing in '
  'one already handed in changes nothing. It answers with nothing: how the '
  'student did is read once the results are released.';


CREATE FUNCTION app.close_expired_attempts()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_attempt record;
BEGIN
  FOR v_attempt IN
    SELECT a.assessment_id, a.student_id
    FROM public.assessment_attempts a
    JOIN public.assessments s ON s.id = a.assessment_id
    JOIN public.papers p ON p.id = s.paper_id
    WHERE a.started_at IS NOT NULL
      AND a.submitted_at IS NULL
      -- Well past the time a student's own hand-in is still taken.
      AND now() > a.started_at + make_interval(mins => p.duration_minutes) + 2 * app.attempt_grace()
  LOOP
    PERFORM app.hand_in_attempt(v_attempt.assessment_id, v_attempt.student_id);
  END LOOP;
END;
$$;

COMMENT ON FUNCTION app.close_expired_attempts() IS
  'Hands in every sitting whose time is up and that its student left open, '
  'with the answers last saved. Run every minute by the job '
  '`close-assessment-attempts`.';

SELECT cron.schedule(
  'close-assessment-attempts',
  '* * * * *',
  $$SELECT app.close_expired_attempts()$$
);


-- ------------------------------------------------------------
-- 10. Marking, releasing and reading back (D5, D6)
-- ------------------------------------------------------------

CREATE FUNCTION public.mark_assessment_answer(
  p_assessment_id uuid,
  p_student_id uuid,
  p_question_id uuid,
  p_marks numeric
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_answer_id uuid;
BEGIN
  -- The sitting is held first, so two marks given to it at once are summed
  -- one after the other.
  PERFORM 1
  FROM public.assessment_attempts a
  WHERE a.assessment_id = p_assessment_id
    AND a.student_id = p_student_id
  FOR UPDATE;

  SELECT aa.id
  INTO v_answer_id
  FROM public.assessment_answers aa
  JOIN public.assessment_attempts a
    ON a.assessment_id = aa.assessment_id AND a.student_id = aa.student_id
  JOIN public.questions q ON q.id = aa.question_id
  WHERE aa.assessment_id = p_assessment_id
    AND aa.student_id = p_student_id
    AND aa.question_id = p_question_id
    AND app.is_classroom_teacher(a.classroom_id)
    AND app.item_teacher_marked(q.payload)
    AND app.item_typed(aa.text_answer) <> ''
    -- Any half mark up to what the question is worth.
    AND p_marks >= 0
    AND p_marks <= aa.out_of
    AND p_marks * 2 = trunc(p_marks * 2);
  -- Said the same whichever of them it was, so a refusal tells nothing of a
  -- sitting the caller may not read.
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No answer to mark' USING ERRCODE = '42501';
  END IF;

  UPDATE public.assessment_answers SET marks = p_marks WHERE id = v_answer_id;

  UPDATE public.assessment_attempts a
  SET marks = (
    SELECT COALESCE(sum(aa.marks), 0)
    FROM public.assessment_answers aa
    WHERE aa.assessment_id = a.assessment_id
      AND aa.student_id = a.student_id
  )
  WHERE a.assessment_id = p_assessment_id
    AND a.student_id = p_student_id;
END;
$$;

COMMENT ON FUNCTION public.mark_assessment_answer(uuid, uuid, uuid, numeric) IS
  'A teacher''s marks for one answer of a sitting that was handed in: any '
  'half mark from 0 to what the question is worth. They may be given again, '
  'which replaces them. The sitting''s marks become the sum of its answers'' '
  'marks. Refused unless the caller teaches the classroom, the question is '
  'one a teacher marks and the answer was given.';


CREATE FUNCTION public.release_assessment(p_assessment_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  UPDATE public.assessments s
  SET released_at = COALESCE(s.released_at, now())
  WHERE s.id = p_assessment_id
    AND app.is_classroom_teacher(s.classroom_id);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No assessment to release' USING ERRCODE = '42501';
  END IF;
END;
$$;

COMMENT ON FUNCTION public.release_assessment(uuid) IS
  'Releases an assessment''s results: from then on each student it was given '
  'to reads how they did once they have handed in. Refused unless the caller '
  'teaches the assessment''s classroom. It is not taken back.';


CREATE FUNCTION public.review_assessment(p_assessment_id uuid, p_student_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_attempt public.assessment_attempts;
  v_paper_id uuid;
  v_staff boolean;
  v_answers jsonb;
  v_given jsonb;
  v_marked jsonb;
  v_key jsonb;
BEGIN
  SELECT a.*
  INTO v_attempt
  FROM public.assessment_attempts a
  WHERE a.assessment_id = p_assessment_id
    AND a.student_id = p_student_id
    AND a.submitted_at IS NOT NULL;
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  v_staff := (SELECT app.is_admin()) OR app.is_classroom_staff(v_attempt.classroom_id);

  -- Its staff read it as soon as it is handed in. Its student reads it once
  -- the results are released.
  SELECT s.paper_id
  INTO v_paper_id
  FROM public.assessments s
  WHERE s.id = p_assessment_id
    AND (
      v_staff
      OR (
        p_student_id = (SELECT auth.uid())
        AND s.released_at IS NOT NULL
        AND v_attempt.classroom_id = ANY (app.enrolled_classroom_ids())
      )
    );
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  -- The answers as they were handed in, and the marks on record for them,
  -- which are what a teacher's question is marked by. A question deleted
  -- since is left out: there is nothing left to show it by.
  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object('question_id', aa.question_id)
        || CASE WHEN aa.selected_options IS NULL THEN '{}'::jsonb
                ELSE jsonb_build_object('selected_options', to_jsonb(aa.selected_options)) END
        || CASE WHEN aa.text_answer IS NULL THEN '{}'::jsonb
                ELSE jsonb_build_object('text_answer', aa.text_answer) END
        || CASE WHEN aa.response IS NULL THEN '{}'::jsonb
                ELSE jsonb_build_object('response', aa.response) END
      ),
      '[]'::jsonb
    ),
    COALESCE(
      jsonb_object_agg(aa.question_id, aa.marks) FILTER (WHERE aa.marks IS NOT NULL),
      '{}'::jsonb
    )
  INTO v_answers, v_given
  FROM public.assessment_answers aa
  WHERE aa.assessment_id = p_assessment_id
    AND aa.student_id = p_student_id
    AND aa.question_id IS NOT NULL;

  -- Marked again, for which parts were right and for the tips, neither of
  -- which is stored.
  v_marked := app.mark_paper_answers(v_paper_id, v_answers, v_given);

  -- The answer key is for the staff. A student is never handed the answer
  -- to a question, here or anywhere.
  IF v_staff AND p_student_id IS DISTINCT FROM (SELECT auth.uid()) THEN
    SELECT COALESCE(jsonb_object_agg(q.id, q.payload), '{}'::jsonb)
    INTO v_key
    FROM public.questions q
    WHERE q.id IN (
      SELECT aa.question_id
      FROM public.assessment_answers aa
      WHERE aa.assessment_id = p_assessment_id
        AND aa.student_id = p_student_id
    );
  END IF;

  RETURN jsonb_build_object(
    'student_id', v_attempt.student_id,
    'classroom_id', v_attempt.classroom_id,
    'submitted_at', v_attempt.submitted_at,
    'run', app.serve_paper(v_paper_id, p_assessment_id::text || p_student_id::text),
    'answers', v_answers,
    'key', v_key,
    'marked', jsonb_build_object(
      -- The score is the one on record.
      'marks', v_attempt.marks,
      'total', v_attempt.total,
      'questions', COALESCE(
        (
          SELECT jsonb_agg(q.elem ORDER BY q.ord)
          FROM jsonb_array_elements(v_marked->'questions') WITH ORDINALITY AS q(elem, ord)
          WHERE EXISTS (
            SELECT 1
            FROM jsonb_array_elements(v_answers) AS a(elem)
            WHERE a.elem->>'question_id' = q.elem->>'question_id'
          )
        ),
        '[]'::jsonb
      )
    )
  );
END;
$$;

COMMENT ON FUNCTION public.review_assessment(uuid, uuid) IS
  'A sitting that was handed in, read back as review_practice_session reads '
  'a practice: {student_id, classroom_id, submitted_at, run '
  '(app.serve_paper), answers, marked (app.mark_paper_answers, the score on '
  'record), key}. NULL unless the caller may read it: the staff of its '
  'classroom or an admin at once, and its student once the assessment''s '
  'results are released. `key` is each question''s payload, answer key '
  'included: it is handed to staff and is NULL for the student.';


-- ------------------------------------------------------------
-- 11. Who may call what
-- ------------------------------------------------------------

REVOKE ALL ON FUNCTION
  app.paper_assigned(uuid),
  app.can_use_paper(uuid, uuid),
  app.can_read_paper(uuid),
  app.paper_sequence(uuid),
  app.serve_paper(uuid, text),
  app.read_answers(jsonb),
  app.paper_marks(uuid, jsonb, jsonb),
  app.mark_paper_answers(uuid, jsonb, jsonb),
  app.attempt_grace(),
  app.hand_in_attempt(uuid, uuid),
  app.close_expired_attempts()
  FROM PUBLIC, anon, authenticated;

-- The policies call these as the person reading.
GRANT EXECUTE ON FUNCTION app.paper_assigned(uuid), app.can_read_paper(uuid) TO authenticated;

REVOKE ALL ON FUNCTION
  public.set_paper_questions(uuid, uuid[]),
  public.get_paper_questions(uuid),
  public.generate_paper(uuid, text, integer, uuid[], integer, integer, integer, integer),
  public.swap_paper_question(uuid, uuid),
  public.assign_paper(uuid, uuid, uuid[], timestamp with time zone),
  public.list_own_assessments(uuid[]),
  public.start_assessment(uuid),
  public.sit_assessment(uuid),
  public.save_assessment_answers(uuid, jsonb),
  public.submit_assessment(uuid, jsonb),
  public.mark_assessment_answer(uuid, uuid, uuid, numeric),
  public.release_assessment(uuid),
  public.review_assessment(uuid, uuid)
  FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION
  public.set_paper_questions(uuid, uuid[]),
  public.get_paper_questions(uuid),
  public.generate_paper(uuid, text, integer, uuid[], integer, integer, integer, integer),
  public.swap_paper_question(uuid, uuid),
  public.assign_paper(uuid, uuid, uuid[], timestamp with time zone),
  public.list_own_assessments(uuid[]),
  public.start_assessment(uuid),
  public.sit_assessment(uuid),
  public.save_assessment_answers(uuid, jsonb),
  public.submit_assessment(uuid, jsonb),
  public.mark_assessment_answer(uuid, uuid, uuid, numeric),
  public.release_assessment(uuid),
  public.review_assessment(uuid, uuid)
  TO authenticated, service_role;
