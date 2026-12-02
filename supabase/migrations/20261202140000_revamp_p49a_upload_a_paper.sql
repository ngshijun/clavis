-- ============================================================
-- Clavis revamp — P49a: an admin uploads a paper.
--
--   D1  A paper's workbook is an import workbook whose every question also
--       names its TOPIC and its MARKS. Its questions go into the pools of
--       their topics, as an import adds them to a stage, and onto the paper
--       in the workbook's order.
--   D2  A question the pool already holds is not added a second time: the
--       paper takes the pool's.
--   D3  All of it is one piece: every pool it adds to and the paper itself
--       are as it leaves them, or nothing is changed.
--
-- What an import adds to one stage is now app.add_stage_rows, which both
-- the import into a stage and the upload of a paper call.
-- ============================================================


-- ------------------------------------------------------------
-- 1. What an import adds to one stage
-- ------------------------------------------------------------

CREATE FUNCTION app.add_stage_rows(
  p_stage_id uuid,
  p_passages jsonb,
  p_questions jsonb,
  p_seen_passages uuid[],
  p_seen_questions uuid[]
)
RETURNS uuid[]
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_created uuid[] := '{}';
  v_added uuid[] := '{}';
  v_row jsonb;
  v_id uuid;
  v_passage_id uuid;
  v_kind text;
  v_missing text;
BEGIN
  SELECT s.kind INTO v_kind FROM public.stages s WHERE s.id = p_stage_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Stage not found: %', p_stage_id;
  END IF;

  -- The stage holds what the import was planned against, no more and no less.
  IF (
    SELECT COALESCE(array_agg(p.id ORDER BY p.id), '{}')
    FROM public.passages p
    WHERE p.stage_id = p_stage_id
  ) IS DISTINCT FROM (
    SELECT COALESCE(array_agg(DISTINCT seen.id ORDER BY seen.id), '{}')
    FROM unnest(p_seen_passages) AS seen(id)
  ) OR (
    SELECT COALESCE(array_agg(q.id ORDER BY q.id), '{}')
    FROM public.questions q
    WHERE q.stage_id = p_stage_id
  ) IS DISTINCT FROM (
    SELECT COALESCE(array_agg(DISTINCT seen.id ORDER BY seen.id), '{}')
    FROM unnest(p_seen_questions) AS seen(id)
  ) THEN
    RAISE EXCEPTION 'The stage has changed since the import was planned'
      USING ERRCODE = 'PT409';
  END IF;

  -- Every picture is a key called image_path, wherever it sits in a row.
  SELECT named.path #>> '{}'
  INTO v_missing
  FROM jsonb_path_query(
    jsonb_build_array(COALESCE(p_passages, '[]'::jsonb), COALESCE(p_questions, '[]'::jsonb)),
    'lax $.**.image_path ? (@.type() == "string")'
  ) AS named(path)
  WHERE NOT EXISTS (
    SELECT 1
    FROM storage.objects o
    WHERE o.bucket_id = 'question-images'
      AND o.name = named.path #>> '{}'
      AND o.name LIKE 'stages/' || p_stage_id || '/%'
  )
  LIMIT 1;
  IF v_missing IS NOT NULL THEN
    RAISE EXCEPTION 'An imported row names a picture that is not stored for the stage: %', v_missing;
  END IF;

  -- A learning point is named; the name is one a person could have typed.
  IF EXISTS (
    SELECT 1
    FROM jsonb_array_elements(COALESCE(p_questions, '[]'::jsonb)) AS question(elem)
    CROSS JOIN LATERAL jsonb_array_elements_text(
      COALESCE(question.elem->'learningPoints', '[]'::jsonb)
    ) AS point(name)
    WHERE btrim(point.name) = '' OR char_length(btrim(point.name)) > 120
  ) THEN
    RAISE EXCEPTION 'An imported question names a learning point by a name that is empty or too long';
  END IF;

  FOR v_row IN
    SELECT e.elem
    FROM jsonb_array_elements(COALESCE(p_passages, '[]'::jsonb)) WITH ORDINALITY AS e(elem, ord)
    ORDER BY e.ord
  LOOP
    INSERT INTO public.passages (stage_id, title, body, image_path)
    VALUES (p_stage_id, v_row->>'title', COALESCE(v_row->>'body', ''), v_row->>'image_path')
    RETURNING id INTO v_id;
    v_created := v_created || v_id;
  END LOOP;

  FOR v_row IN
    SELECT e.elem
    FROM jsonb_array_elements(COALESCE(p_questions, '[]'::jsonb)) WITH ORDINALITY AS e(elem, ord)
    ORDER BY e.ord
  LOOP
    v_passage_id := CASE
      WHEN v_row->'place' ? 'stored' THEN (v_row->'place'->>'stored')::uuid
      WHEN v_row->'place' ? 'created' THEN v_created[(v_row->'place'->>'created')::integer + 1]
    END;
    IF jsonb_typeof(v_row->'place') = 'object' AND v_passage_id IS NULL THEN
      RAISE EXCEPTION 'An imported question names a passage that is not there';
    END IF;

    -- A stored passage of another stage is refused by the questions' own
    -- foreign key, which ties a passage to its stage. Only a pool's question
    -- is worth more than one mark.
    INSERT INTO public.questions (stage_id, passage_id, difficulty, marks, payload)
    VALUES (
      p_stage_id,
      v_passage_id,
      (v_row->>'difficulty')::public.question_difficulty,
      CASE WHEN v_kind = 'pool' THEN COALESCE((v_row->>'marks')::smallint, 1) ELSE 1 END,
      v_row->'payload'
    )
    RETURNING id INTO v_id;

    -- Named twice, a learning point is still one. A name the stage's topic does not have
    -- yet is made its own, as the builder makes one, which the review showed as new.
    INSERT INTO public.question_tags (question_id, tag_id)
    SELECT v_id, public.offer_learning_point(p_stage_id, named.name)
    FROM (
      SELECT DISTINCT lower(btrim(point.name)) AS name
      FROM jsonb_array_elements_text(COALESCE(v_row->'learningPoints', '[]'::jsonb)) AS point(name)
    ) AS named;

    v_added := v_added || v_id;
  END LOOP;

  RETURN v_added;
END;
$$;

COMMENT ON FUNCTION app.add_stage_rows(uuid, jsonb, jsonb, uuid[], uuid[]) IS
  'Adds an import to the end of a stage: its passages, then its questions, each with its learning points, named, and in a pool with its marks. Returns the ids of the questions it added, in their order. Refuses with SQLSTATE PT409 when the stage does not hold exactly the passages and questions the import was planned against, and refuses a row that names a picture not stored in the stage''s folder of the question images bucket. Whoever calls has made sure of who is asking.';

REVOKE ALL ON FUNCTION app.add_stage_rows(uuid, jsonb, jsonb, uuid[], uuid[])
  FROM PUBLIC, anon, authenticated;


CREATE OR REPLACE FUNCTION public.import_stage_rows(
  p_stage_id uuid,
  p_passages jsonb,
  p_questions jsonb,
  p_seen_passages uuid[],
  p_seen_questions uuid[]
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF NOT app.is_admin() THEN
    RAISE EXCEPTION 'Only platform admins can import into a stage';
  END IF;

  RETURN COALESCE(cardinality(app.add_stage_rows(
    p_stage_id, p_passages, p_questions, p_seen_passages, p_seen_questions
  )), 0);
END;
$$;


-- ------------------------------------------------------------
-- 2. A paper's workbook: into the pools, and onto the paper
-- ------------------------------------------------------------

CREATE FUNCTION public.import_paper_rows(p_paper_id uuid, p_pools jsonb, p_order jsonb)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_subject_id uuid;
  v_pool record;
  v_stage_id uuid;
  v_created jsonb := '{}';
  v_row jsonb;
  v_id uuid;
  v_position integer;
  v_added integer := 0;
  v_gained integer;
BEGIN
  IF NOT app.is_admin() THEN
    RAISE EXCEPTION 'Only platform admins upload a paper' USING ERRCODE = '42501';
  END IF;

  SELECT p.subject_id INTO v_subject_id
  FROM public.papers p
  WHERE p.id = p_paper_id AND p.classroom_id IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Paper not found: %', p_paper_id;
  END IF;
  IF app.paper_assigned(p_paper_id) THEN
    RAISE EXCEPTION 'Paper % has been given out and is no longer changed', p_paper_id
      USING ERRCODE = 'PT409';
  END IF;

  -- The pools are taken in one order whoever asks, so two uploads never wait on each other.
  FOR v_pool IN
    SELECT e.elem, e.ord - 1 AS place
    FROM jsonb_array_elements(COALESCE(p_pools, '[]'::jsonb)) WITH ORDINALITY AS e(elem, ord)
    ORDER BY e.elem->>'stage_id'
  LOOP
    v_stage_id := (v_pool.elem->>'stage_id')::uuid;
    IF NOT EXISTS (
      SELECT 1
      FROM public.stages sg
      JOIN public.topics t ON t.id = sg.topic_id
      WHERE sg.id = v_stage_id AND sg.kind = 'pool' AND t.subject_id = v_subject_id
    ) THEN
      RAISE EXCEPTION 'Stage % is not a pool of the subject of paper %', v_stage_id, p_paper_id;
    END IF;

    v_created := v_created || jsonb_build_object(
      v_pool.place::text,
      to_jsonb(app.add_stage_rows(
        v_stage_id,
        v_pool.elem->'passages',
        v_pool.elem->'questions',
        ARRAY(SELECT jsonb_array_elements_text(v_pool.elem->'seen_passages')::uuid),
        ARRAY(SELECT jsonb_array_elements_text(v_pool.elem->'seen_questions')::uuid)
      ))
    );
  END LOOP;

  SELECT COALESCE(max(pq."position"), 0) INTO v_position
  FROM public.paper_questions pq
  WHERE pq.paper_id = p_paper_id;

  FOR v_row IN
    SELECT e.elem
    FROM jsonb_array_elements(COALESCE(p_order, '[]'::jsonb)) WITH ORDINALITY AS e(elem, ord)
    ORDER BY e.ord
  LOOP
    v_id := CASE
      WHEN v_row ? 'stored' THEN (v_row->>'stored')::uuid
      ELSE (v_created->(v_row->>'pool')->>((v_row->>'row')::integer))::uuid
    END;
    IF v_id IS NULL THEN
      RAISE EXCEPTION 'An uploaded paper names a question that is not there';
    END IF;

    -- The trigger refuses a question that is not in a pool of the paper's subject.
    v_position := v_position + 1;
    INSERT INTO public.paper_questions (paper_id, question_id, "position")
    VALUES (p_paper_id, v_id, v_position)
    ON CONFLICT (paper_id, question_id) DO NOTHING;
    GET DIAGNOSTICS v_gained = ROW_COUNT;
    v_added := v_added + v_gained;
  END LOOP;

  RETURN v_added;
END;
$$;

COMMENT ON FUNCTION public.import_paper_rows(uuid, jsonb, jsonb) IS
  'Adds an uploaded workbook to a platform paper in one transaction and returns how many questions the paper gained. p_pools holds what each pool of the paper''s subject gains: {stage_id, passages, questions, seen_passages, seen_questions}, as app.add_stage_rows takes them. p_order is the paper''s new questions in their order, each {stored: <question id>} for one the pool already held or {pool: <place in p_pools>, row: <place among that pool''s new questions>}. Admin only. Refuses with SQLSTATE PT409 when the paper has been given out, or when a pool does not hold exactly what the upload was planned against, so the caller plans again.';

REVOKE ALL ON FUNCTION public.import_paper_rows(uuid, jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.import_paper_rows(uuid, jsonb, jsonb)
  TO authenticated, service_role;
