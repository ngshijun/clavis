-- ============================================================
-- Clavis revamp — P47a: a Short Answer a teacher marks.
--
--   D1  A Short Answer is marked against the answers it accepts, as it was,
--       or by a teacher: `marking: "teacher"`, with a `model_answer` in
--       place of `accepted_answers`. A question holds one or the other. One
--       without `marking` is marked against its answers, as every question
--       stored before this is.
--   D2  A pupil is told who marks it (`marking`), and so answers a
--       teacher's in several lines. The model answer is its key and is
--       never served.
--   D3  An answer to one waits: `practice_answers.marks` is NULL until a
--       teacher marks it. A waiting answer earns nothing, so the marks of
--       its session, and the stars they come to, only ever rise. An answer
--       left empty does not wait: it earns nothing, as on any question.
--   D4  A teacher of the session's classroom gives the answer none, half
--       or the whole of the question's one mark (mark_practice_answer), and
--       may give it another later. The session's marks follow.
--   D5  A session read back shows a teacher's mark where one was given and
--       says which answers still wait (review_practice_session).
--   D6  A learning point is scored by answers that have been marked.
-- ============================================================


-- ------------------------------------------------------------
-- 1. Which questions a teacher marks (D1)
-- ------------------------------------------------------------

CREATE FUNCTION app.item_teacher_marked(p_payload jsonb)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT COALESCE(
    p_payload->>'type' = 'short_answer' AND p_payload->>'marking' = 'teacher',
    false
  );
$$;

ALTER FUNCTION app.item_teacher_marked(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION app.item_teacher_marked(jsonb) FROM PUBLIC, anon, authenticated;

COMMENT ON FUNCTION app.item_teacher_marked(jsonb) IS
  'Whether a teacher marks answers to the question of this payload, rather '
  'than its answer key: a short_answer with marking = teacher.';


-- ------------------------------------------------------------
-- 2. The validator (D1)
--
-- Its latest definition (P44b) with the model answer's length, the two keys
-- kept to a Short Answer, and the Short Answer's two shapes.
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.item_payload_is_valid(p jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $$
DECLARE
  -- White space as the form knows it (what JavaScript's trim strips), and
  -- the tests made of it: a character that shows, and the ends to trim.
  c_space constant text := '[\t\n\x0B\f\r \u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]';
  c_shown constant text := '[^\t\n\x0B\f\r \u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]';
  c_ends constant text := '^' || c_space || '+|' || c_space || '+$';
  v_type text;
  v_form text;
  v_mode text;
  v_parts integer;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN
    RETURN false;
  END IF;

  v_type := p->>'type';
  IF v_type IS NULL THEN
    RETURN false;
  END IF;

  -- A prompt is required for every type except cloze (whose prompt is
  -- `text`); cloze MAY carry an extra `question` lead-in.
  IF v_type <> 'cloze' OR (p ? 'question') THEN
    IF COALESCE(jsonb_typeof(p->'question'), '') <> 'string'
       OR COALESCE(p->>'question', '') !~ c_shown
    THEN
      RETURN false;
    END IF;
  END IF;

  -- P10a: optional question-level image, every type. Absent or JSON null = no
  -- image; otherwise a non-blank storage object path.
  IF (p ? 'image_path') AND jsonb_typeof(p->'image_path') <> 'null' THEN
    IF jsonb_typeof(p->'image_path') <> 'string'
       OR COALESCE(p->>'image_path', '') !~ c_shown
    THEN
      RETURN false;
    END IF;
  END IF;

  -- P21a: optional question-level tip, every type. Absent or JSON null = no
  -- tip; otherwise a string.
  IF (p ? 'tip') AND jsonb_typeof(p->'tip') NOT IN ('string', 'null') THEN
    RETURN false;
  END IF;

  -- ---- P25b: what the form refuses, the database refuses ---------------
  -- These rules hold for a payload of any type, so they stand here, before
  -- the types are told apart. Each reads only what is there and of the
  -- right kind: the shape itself is checked type by type below.

  -- One stored form. A switch that is off and a way of answering that is
  -- the default are stored as the key left out, never written out, so two
  -- questions that ask the same are stored the same.
  IF p->'reuse' = 'false'::jsonb
     OR p->'equivalent' = 'false'::jsonb
     OR p->'improper' = 'false'::jsonb
     OR p->'reveal_first' = 'false'::jsonb
     OR p->'fixed_order' = 'false'::jsonb  -- P41a
     OR (v_type = 'cloze' AND p->'mode' = '"typing"'::jsonb)
     OR (v_type = 'numeric' AND p->'form' = '"number"'::jsonb)
  THEN RETURN false; END IF;

  -- How long a piece of text may be, in characters.
  IF char_length(COALESCE(p->>'question', '')) > 8000
     OR (v_type = 'cloze' AND char_length(COALESCE(p->>'text', '')) > 2000)
     OR EXISTS (
       SELECT 1
       FROM (VALUES
         ('$.tip', 2000), ('$.options[*].tip', 2000),
         ('$.options[*].text', 200), ('$.groups[*].text', 200), ('$.items[*].text', 200),
         ('$.left[*].text', 200), ('$.right[*].text', 200),
         ('$.labels[*].text', 200), ('$.labels[*]', 200),
         ('$.accepted_answers[*]', 200), ('$.model_answer', 2000), ('$.blanks[*].accepted[*]', 200),
         ('$.blanks[*].choices[*]', 200), ('$.distractors[*]', 200),
         ('$.unit', 20), ('$.units[*]', 20),
         ('$.**.id', 36), ('$.**.group_id', 36), ('$.**.left_id', 36), ('$.**.right_id', 36),
         ('$.correct_order[*]', 36),
         ('$.**.image_path', 200)
       ) AS l(path, longest),
       LATERAL jsonb_path_query(p, l.path::jsonpath) AS s(v)
       WHERE jsonb_typeof(s.v) = 'string' AND char_length(s.v #>> '{}') > l.longest
     )
  THEN RETURN false; END IF;

  -- How many entries a list may hold. A sentence is cut into more pieces
  -- than a list of things has entries.
  IF EXISTS (
    SELECT 1
    FROM (VALUES
      ('$.options', CASE WHEN v_type = 'pick_words' THEN 100 ELSE 50 END),
      ('$.items', CASE WHEN v_type = 'rearrange' THEN 100 ELSE 50 END),
      ('$.correct_order', CASE WHEN v_type = 'rearrange' THEN 100 ELSE 50 END),
      ('$.blanks', 50), ('$.blanks[*].accepted', 50), ('$.accepted_answers', 50),
      ('$.distractors', 50), ('$.left', 50), ('$.right', 50), ('$.pairs', 50), ('$.labels', 50)
    ) AS l(path, most),
    LATERAL jsonb_path_query(p, l.path::jsonpath) AS s(v)
    WHERE jsonb_typeof(s.v) = 'array' AND jsonb_array_length(s.v) > l.most
  ) THEN RETURN false; END IF;

  -- Two entries of one list that show the same words and the same picture
  -- cannot be told apart by a pupil. (The pieces of a sentence may repeat.)
  IF v_type IN ('mcq', 'mrq', 'tick_table', 'classify', 'matching', 'ordering') AND EXISTS (
    SELECT 1
    FROM (VALUES ('options'), ('groups'), ('items'), ('left'), ('right')) AS l(key)
    WHERE jsonb_typeof(p->l.key) = 'array'
      AND EXISTS (
        SELECT 1
        FROM jsonb_array_elements(p->l.key) AS e(elem)
        WHERE jsonb_typeof(e.elem) = 'object'
          AND (COALESCE(e.elem->>'text', '') ~ c_shown OR COALESCE(e.elem->>'image_path', '') <> '')
        GROUP BY
          regexp_replace(COALESCE(e.elem->>'text', ''), c_ends, '', 'g'),
          COALESCE(e.elem->>'image_path', '')
        HAVING count(*) > 1
      )
  ) THEN RETURN false; END IF;

  IF v_type IN ('mcq', 'mrq', 'pick_words') AND jsonb_typeof(p->'options') = 'array' THEN
    -- Every option says whether it is right, and shows words or a picture.
    IF v_type <> 'pick_words' AND EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'options') AS e(elem)
      WHERE jsonb_typeof(e.elem) = 'object'
        AND (
          jsonb_typeof(e.elem->'is_correct') IS DISTINCT FROM 'boolean'
          OR (COALESCE(e.elem->>'text', '') !~ c_shown
              AND COALESCE(e.elem->>'image_path', '') !~ c_shown)
        )
    ) THEN RETURN false; END IF;

    -- Where several are right, not every one is: ticking everything would
    -- be the answer. And two right at the least, or it is a Multiple Choice.
    IF v_type <> 'mcq' AND NOT EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'options') AS e(elem)
      WHERE e.elem->'is_correct' = 'false'::jsonb
    ) THEN RETURN false; END IF;

    IF v_type = 'mrq' AND (
      SELECT count(*)
      FROM jsonb_array_elements(p->'options') AS e(elem)
      WHERE e.elem->'is_correct' = 'true'::jsonb
    ) < 2 THEN RETURN false; END IF;
  END IF;

  -- The two answer words of a True or False are different words.
  IF v_type = 'true_false'
     AND jsonb_typeof(p->'labels') = 'array'
     AND regexp_replace(p->'labels'->>0, c_ends, '', 'g')
       = regexp_replace(p->'labels'->>1, c_ends, '', 'g')
  THEN RETURN false; END IF;

  -- A thing a pupil joins, sorts or puts in order shows words or a picture.
  IF v_type IN ('matching', 'ordering', 'classify') AND EXISTS (
    SELECT 1
    FROM (VALUES ('left'), ('right'), ('items')) AS l(key),
         LATERAL jsonb_path_query(p, ('$.' || l.key || '[*]')::jsonpath) AS e(elem)
    WHERE jsonb_typeof(e.elem) = 'object'
      AND COALESCE(e.elem->>'text', '') !~ c_shown
      AND COALESCE(e.elem->>'image_path', '') !~ c_shown
  ) THEN RETURN false; END IF;

  IF v_type = 'numeric' THEN
    -- A time says which clock it is on: `period` is there, null for the
    -- 24-hour clock.
    IF p->'form' = '"time"'::jsonb AND NOT (p ? 'period') THEN RETURN false; END IF;

    -- A number the form can hold exactly.
    IF EXISTS (
      SELECT 1
      FROM jsonb_path_query(p, '$.parts[*]') AS s(v)
      WHERE jsonb_typeof(s.v) = 'number' AND s.v > '9007199254740991'::jsonb
    ) THEN RETURN false; END IF;
  END IF;

  IF v_type = 'cloze' AND jsonb_typeof(p->'text') = 'string' AND jsonb_typeof(p->'blanks') = 'array' THEN
    -- A blank's number is one the form can hold exactly.
    IF EXISTS (
      SELECT 1
      FROM jsonb_path_query(p, '$.blanks[*].index') AS s(v)
      WHERE jsonb_typeof(s.v) = 'number' AND s.v > '9007199254740991'::jsonb
    ) THEN RETURN false; END IF;

    -- Every blank is in the text once, and every gap in the text is a blank.
    IF (
      SELECT COALESCE(array_agg(m.found[1]::numeric ORDER BY m.found[1]::numeric), '{}')
      FROM regexp_matches(p->>'text', '\{\{(\d+)\}\}', 'g') AS m(found)
    ) IS DISTINCT FROM (
      SELECT COALESCE(array_agg(s.v::text::numeric ORDER BY s.v::text::numeric), '{}')
      FROM jsonb_path_query(p, '$.blanks[*].index') AS s(v)
      WHERE jsonb_typeof(s.v) = 'number'
    ) THEN RETURN false; END IF;

    -- A blank's choices are different words.
    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'blanks') WITH ORDINALITY AS b(elem, ord),
           LATERAL jsonb_path_query(b.elem, '$.choices[*]') AS c(word)
      WHERE jsonb_typeof(c.word) = 'string'
      GROUP BY b.ord, regexp_replace(c.word #>> '{}', c_ends, '', 'g')
      HAVING count(*) > 1
    ) THEN RETURN false; END IF;

    -- Word bank: two blanks with one answer need the word more than once.
    IF p->'mode' = '"bank"'::jsonb AND p->'reuse' IS DISTINCT FROM 'true'::jsonb AND EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'blanks') AS e(elem)
      WHERE jsonb_typeof(e.elem->'accepted'->0) = 'string'
      GROUP BY e.elem->'accepted'->>0
      HAVING count(*) > 1
    ) THEN RETURN false; END IF;
  END IF;

  -- P41a: a choice may keep its options in their written order, and only a choice.
  IF (p ? 'fixed_order')
     AND (v_type NOT IN ('mcq', 'mrq') OR jsonb_typeof(p->'fixed_order') <> 'boolean')
  THEN RETURN false; END IF;

  -- P47a: a teacher marks a Short Answer and nothing else, and a model
  -- answer is that question's alone.
  IF ((p ? 'marking') OR (p ? 'model_answer')) AND v_type <> 'short_answer' THEN
    RETURN false;
  END IF;

  -- ---- mcq / mrq ------------------------------------------------------
  IF v_type IN ('mcq', 'mrq') THEN
    IF COALESCE(jsonb_typeof(p->'options'), '') <> 'array' THEN RETURN false; END IF;
    IF jsonb_array_length(p->'options') < 2 THEN RETURN false; END IF;

    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'options') AS e(elem)
      WHERE COALESCE(jsonb_typeof(e.elem), '') <> 'object'
         OR COALESCE(jsonb_typeof(e.elem->'text'), '') <> 'string'
         OR ((e.elem ? 'is_correct') AND COALESCE(jsonb_typeof(e.elem->'is_correct'), '') <> 'boolean')
         -- P10a: optional per-option image, same rule as the question-level one.
         OR ((e.elem ? 'image_path')
             AND NOT (
               jsonb_typeof(e.elem->'image_path') = 'null'
               OR (jsonb_typeof(e.elem->'image_path') = 'string'
                   AND COALESCE(e.elem->>'image_path', '') ~ c_shown)
             ))
         -- P21a: optional per-option tip, same rule as the question-level one.
         OR ((e.elem ? 'tip') AND jsonb_typeof(e.elem->'tip') NOT IN ('string', 'null'))
    ) THEN RETURN false; END IF;

    -- A question with no correct option can never be answered correctly.
    IF NOT EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'options') AS e(elem)
      WHERE e.elem->'is_correct' = 'true'::jsonb
    ) THEN RETURN false; END IF;

    -- P21a: single choice means single key. An mcq with two correct options
    -- can never be answered correctly either — the runner lets a student
    -- pick one, and the grader wants the whole set. mrq is the type for that.
    IF v_type = 'mcq' AND (
      SELECT count(*)
      FROM jsonb_array_elements(p->'options') AS e(elem)
      WHERE e.elem->'is_correct' = 'true'::jsonb
    ) <> 1 THEN RETURN false; END IF;

    RETURN true;
  END IF;

  -- ---- pick_words (P23a) ----------------------------------------------
  -- A sentence cut into words, in order; the pupil taps the ones that are
  -- answers. Unlike an mcq option a word is always text and always says
  -- whether it is an answer.
  IF v_type = 'pick_words' THEN
    IF COALESCE(jsonb_typeof(p->'options'), '') <> 'array' THEN RETURN false; END IF;
    IF jsonb_array_length(p->'options') < 2 THEN RETURN false; END IF;

    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'options') AS e(elem)
      WHERE (
        jsonb_typeof(e.elem) = 'object'
        AND jsonb_typeof(e.elem->'text') = 'string'
        AND e.elem->>'text' ~ c_shown
        AND jsonb_typeof(e.elem->'is_correct') = 'boolean'
      ) IS NOT TRUE
    ) THEN RETURN false; END IF;

    IF NOT EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'options') AS e(elem)
      WHERE e.elem->'is_correct' = 'true'::jsonb
    ) THEN RETURN false; END IF;

    RETURN true;
  END IF;

  -- ---- true_false -----------------------------------------------------
  IF v_type = 'true_false' THEN
    IF COALESCE(jsonb_typeof(p->'answer'), '') <> 'boolean' THEN RETURN false; END IF;

    -- P23a: optional labels — the word for true, then the word for false
    -- (Betul / Salah, Yes / No). Absent or JSON null = the runner's own.
    IF (p ? 'labels') AND jsonb_typeof(p->'labels') <> 'null' THEN
      IF jsonb_typeof(p->'labels') <> 'array' THEN RETURN false; END IF;
      IF jsonb_array_length(p->'labels') <> 2 THEN RETURN false; END IF;

      IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(p->'labels') AS e(elem)
        WHERE (jsonb_typeof(e.elem) = 'string' AND e.elem #>> '{}' ~ c_shown) IS NOT TRUE
      ) THEN RETURN false; END IF;
    END IF;

    RETURN true;
  END IF;

  -- ---- numeric --------------------------------------------------------
  IF v_type = 'numeric' THEN
    -- P23a: `form` says how the answer is written. Absent = number, which is
    -- every numeric item stored before this migration.
    IF p ? 'form' THEN
      IF jsonb_typeof(p->'form') <> 'string' THEN RETURN false; END IF;
      v_form := p->>'form';
    ELSE
      v_form := 'number';
    END IF;

    -- number, money: one value.
    IF v_form IN ('number', 'money') THEN
      IF COALESCE(jsonb_typeof(p->'answer'), '') <> 'number' THEN RETURN false; END IF;

      IF v_form = 'number' THEN
        IF (p ? 'tolerance') AND jsonb_typeof(p->'tolerance') <> 'null' THEN
          IF jsonb_typeof(p->'tolerance') <> 'number' THEN RETURN false; END IF;
          -- jsonb number comparison: no cast, so no overflow can raise here.
          IF p->'tolerance' < '0'::jsonb THEN RETURN false; END IF;
        END IF;

        IF (p ? 'unit') AND jsonb_typeof(p->'unit') NOT IN ('string', 'null') THEN
          RETURN false;
        END IF;
      END IF;

      RETURN true;
    END IF;

    -- Every other form is written in parts: fraction [numerator,
    -- denominator], mixed [whole, numerator, denominator], ratio [a, b] or
    -- [a, b, c], time [hour, minute], measure [large, small].
    IF v_form NOT IN ('fraction', 'mixed', 'ratio', 'time', 'measure') THEN
      RETURN false;
    END IF;

    IF COALESCE(jsonb_typeof(p->'parts'), '') <> 'array' THEN RETURN false; END IF;

    v_parts := jsonb_array_length(p->'parts');
    IF v_parts NOT IN (2, 3)
       OR (v_form = 'mixed' AND v_parts <> 3)
       OR (v_form IN ('fraction', 'time', 'measure') AND v_parts <> 2)
    THEN RETURN false; END IF;

    -- Non-negative integers. jsonb keeps a number's digits, so the test is
    -- on its text and nothing is cast.
    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'parts') AS e(elem)
      WHERE (jsonb_typeof(e.elem) = 'number' AND e.elem #>> '{}' ~ '^[0-9]+$') IS NOT TRUE
    ) THEN RETURN false; END IF;

    IF v_form IN ('fraction', 'mixed') THEN
      -- The denominator is the last part.
      IF p->'parts'-> -1 = '0'::jsonb THEN RETURN false; END IF;
    END IF;

    IF v_form IN ('fraction', 'ratio') THEN
      IF (p ? 'equivalent') AND jsonb_typeof(p->'equivalent') <> 'boolean' THEN
        RETURN false;
      END IF;
    END IF;

    IF v_form = 'mixed' THEN
      IF (p ? 'improper') AND jsonb_typeof(p->'improper') <> 'boolean' THEN
        RETURN false;
      END IF;
      IF (p ? 'unit') AND jsonb_typeof(p->'unit') NOT IN ('string', 'null') THEN
        RETURN false;
      END IF;
    END IF;

    IF v_form = 'time' THEN
      IF p->'parts'->1 > '59'::jsonb THEN RETURN false; END IF;

      -- period: 'am' | 'pm' on a 12-hour clock; absent or JSON null = a
      -- 24-hour clock.
      IF NOT (p ? 'period') OR jsonb_typeof(p->'period') = 'null' THEN
        IF p->'parts'->0 > '23'::jsonb THEN RETURN false; END IF;
      ELSIF p->'period' IN ('"am"'::jsonb, '"pm"'::jsonb) THEN
        IF p->'parts'->0 < '1'::jsonb OR p->'parts'->0 > '12'::jsonb THEN
          RETURN false;
        END IF;
      ELSE
        RETURN false;
      END IF;
    END IF;

    IF v_form = 'measure' THEN
      -- The two unit names, large then small: ℓ and mℓ, km and m.
      IF COALESCE(jsonb_typeof(p->'units'), '') <> 'array' THEN RETURN false; END IF;
      IF jsonb_array_length(p->'units') <> 2 THEN RETURN false; END IF;

      IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(p->'units') AS e(elem)
        WHERE (jsonb_typeof(e.elem) = 'string' AND e.elem #>> '{}' ~ c_shown) IS NOT TRUE
      ) THEN RETURN false; END IF;
    END IF;

    RETURN true;
  END IF;

  -- ---- short_answer ---------------------------------------------------
  IF v_type = 'short_answer' THEN
    -- P47a: one a teacher marks holds a model answer, and no answers to
    -- be marked against.
    IF p ? 'marking' THEN
      IF p->'marking' <> '"teacher"'::jsonb THEN RETURN false; END IF;
      IF p ? 'accepted_answers' THEN RETURN false; END IF;
      IF COALESCE(jsonb_typeof(p->'model_answer'), '') <> 'string'
         OR p->>'model_answer' !~ c_shown
      THEN RETURN false; END IF;

      RETURN true;
    END IF;

    -- Marked against its answers: every one it accepts (multi-accept).
    IF p ? 'model_answer' THEN RETURN false; END IF;
    IF COALESCE(jsonb_typeof(p->'accepted_answers'), '') <> 'array' THEN RETURN false; END IF;
    IF jsonb_array_length(p->'accepted_answers') < 1 THEN RETURN false; END IF;

    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'accepted_answers') AS e(elem)
      WHERE COALESCE(jsonb_typeof(e.elem), '') <> 'string'
         OR COALESCE(e.elem #>> '{}', '') !~ c_shown
    ) THEN RETURN false; END IF;

    RETURN true;
  END IF;

  -- ---- word_completion (P23a) -----------------------------------------
  -- One word spelt a box a letter, so no white space and a length a row of
  -- boxes can hold.
  IF v_type = 'word_completion' THEN
    IF COALESCE(jsonb_typeof(p->'answer'), '') <> 'string' THEN RETURN false; END IF;
    IF char_length(p->>'answer') NOT BETWEEN 2 AND 30 THEN RETURN false; END IF;
    IF p->>'answer' ~ c_space OR p->>'answer' ~ '[\u0001-\u001F\u007F-\u009F]' THEN RETURN false; END IF;

    IF (p ? 'reveal_first') AND jsonb_typeof(p->'reveal_first') <> 'boolean' THEN
      RETURN false;
    END IF;

    RETURN true;
  END IF;

  -- ---- cloze ----------------------------------------------------------
  IF v_type = 'cloze' THEN
    IF COALESCE(jsonb_typeof(p->'text'), '') <> 'string'
       OR COALESCE(p->>'text', '') !~ c_shown
    THEN RETURN false; END IF;
    IF COALESCE(jsonb_typeof(p->'blanks'), '') <> 'array' THEN RETURN false; END IF;
    IF jsonb_array_length(p->'blanks') < 1 THEN RETURN false; END IF;

    -- shape of each blank (guards the accepted[] access below)
    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'blanks') AS e(elem)
      WHERE COALESCE(jsonb_typeof(e.elem), '') <> 'object'
         OR COALESCE(jsonb_typeof(e.elem->'index'), '') <> 'number'
         OR COALESCE(e.elem->>'index', '') !~ '^[1-9][0-9]*$'
         OR COALESCE(jsonb_typeof(e.elem->'accepted'), '') <> 'array'
    ) THEN RETURN false; END IF;

    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'blanks') AS e(elem)
      WHERE jsonb_array_length(e.elem->'accepted') < 1
    ) THEN RETURN false; END IF;

    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'blanks') AS e(elem),
           jsonb_array_elements(e.elem->'accepted') AS a(item)
      WHERE COALESCE(jsonb_typeof(a.item), '') <> 'string'
         OR COALESCE(a.item #>> '{}', '') !~ c_shown
    ) THEN RETURN false; END IF;

    -- blank indexes are unique (the grader matches on them)
    IF (SELECT count(*) FROM jsonb_array_elements(p->'blanks') AS e(elem))
       <> (SELECT count(DISTINCT e.elem->>'index') FROM jsonb_array_elements(p->'blanks') AS e(elem))
    THEN RETURN false; END IF;

    -- P23a: how a pupil fills a blank. Absent = typing, which is every
    -- cloze item stored before this migration.
    IF p ? 'mode' THEN
      IF p->'mode' NOT IN ('"typing"'::jsonb, '"bank"'::jsonb, '"choices"'::jsonb) THEN
        RETURN false;
      END IF;
      v_mode := p->>'mode';
    ELSE
      v_mode := 'typing';
    END IF;

    -- bank: extra words beside the answers, and whether a word can be used
    -- more than once. Their shape is checked whatever the mode.
    IF p ? 'distractors' THEN
      IF jsonb_typeof(p->'distractors') <> 'array' THEN RETURN false; END IF;

      IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(p->'distractors') AS e(elem)
        WHERE (jsonb_typeof(e.elem) = 'string' AND e.elem #>> '{}' ~ c_shown) IS NOT TRUE
      ) THEN RETURN false; END IF;
    END IF;

    IF (p ? 'reuse') AND jsonb_typeof(p->'reuse') <> 'boolean' THEN
      RETURN false;
    END IF;

    -- A blank's choices, wherever it carries them: two to four different
    -- words. (The first statement guards the element access in the second.)
    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'blanks') AS e(elem)
      WHERE (e.elem ? 'choices') AND jsonb_typeof(e.elem->'choices') <> 'array'
    ) THEN RETURN false; END IF;

    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'blanks') AS e(elem)
      WHERE (e.elem ? 'choices')
        AND (
          jsonb_array_length(e.elem->'choices') BETWEEN 2 AND 4
          AND NOT EXISTS (
            SELECT 1
            FROM jsonb_array_elements(e.elem->'choices') AS c(item)
            WHERE (jsonb_typeof(c.item) = 'string' AND c.item #>> '{}' ~ c_shown) IS NOT TRUE
          )
          AND (SELECT count(DISTINCT c.item) FROM jsonb_array_elements(e.elem->'choices') AS c(item))
              = jsonb_array_length(e.elem->'choices')
        ) IS NOT TRUE
    ) THEN RETURN false; END IF;

    -- choices: every blank offers choices and its answer — the first
    -- accepted spelling — is one of them, or the blank cannot be got right.
    IF v_mode = 'choices' AND EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'blanks') AS e(elem)
      WHERE (
        (e.elem ? 'choices')
        AND EXISTS (
          SELECT 1
          FROM jsonb_array_elements(e.elem->'choices') AS c(item)
          WHERE c.item = e.elem->'accepted'->0
        )
      ) IS NOT TRUE
    ) THEN RETURN false; END IF;

    RETURN true;
  END IF;

  -- ---- matching -------------------------------------------------------
  IF v_type = 'matching' THEN
    IF COALESCE(jsonb_typeof(p->'left'), '') <> 'array'
       OR COALESCE(jsonb_typeof(p->'right'), '') <> 'array'
       OR COALESCE(jsonb_typeof(p->'pairs'), '') <> 'array'
    THEN RETURN false; END IF;

    IF jsonb_array_length(p->'left') < 1 OR jsonb_array_length(p->'right') < 1 THEN
      RETURN false;
    END IF;

    IF EXISTS (
      SELECT 1
      FROM (
        SELECT l.elem FROM jsonb_array_elements(p->'left') AS l(elem)
        UNION ALL
        SELECT r.elem FROM jsonb_array_elements(p->'right') AS r(elem)
      ) AS e(elem)
      WHERE COALESCE(jsonb_typeof(e.elem), '') <> 'object'
         OR COALESCE(jsonb_typeof(e.elem->'id'), '') <> 'string'
         OR COALESCE(e.elem->>'id', '') !~ c_shown
         OR COALESCE(jsonb_typeof(e.elem->'text'), '') <> 'string'
         -- P23a: optional per-item image, same rule as the question-level one.
         OR ((e.elem ? 'image_path')
             AND NOT (
               jsonb_typeof(e.elem->'image_path') = 'null'
               OR (jsonb_typeof(e.elem->'image_path') = 'string'
                   AND COALESCE(e.elem->>'image_path', '') ~ c_shown)
             ))
    ) THEN RETURN false; END IF;

    IF (SELECT count(DISTINCT e.elem->>'id') FROM jsonb_array_elements(p->'left') AS e(elem))
       <> jsonb_array_length(p->'left')
    THEN RETURN false; END IF;

    IF (SELECT count(DISTINCT e.elem->>'id') FROM jsonb_array_elements(p->'right') AS e(elem))
       <> jsonb_array_length(p->'right')
    THEN RETURN false; END IF;

    -- exactly one pair per LEFT item; right items may repeat (many-to-one
    -- classification) and may include distractors that no pair uses.
    IF jsonb_array_length(p->'pairs') <> jsonb_array_length(p->'left') THEN RETURN false; END IF;

    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'pairs') AS e(elem)
      WHERE COALESCE(jsonb_typeof(e.elem), '') <> 'object'
         OR COALESCE(jsonb_typeof(e.elem->'left_id'), '') <> 'string'
         OR COALESCE(jsonb_typeof(e.elem->'right_id'), '') <> 'string'
         OR NOT EXISTS (
              SELECT 1 FROM jsonb_array_elements(p->'left') AS l(elem)
              WHERE l.elem->>'id' = e.elem->>'left_id'
            )
         OR NOT EXISTS (
              SELECT 1 FROM jsonb_array_elements(p->'right') AS r(elem)
              WHERE r.elem->>'id' = e.elem->>'right_id'
            )
    ) THEN RETURN false; END IF;

    IF (SELECT count(DISTINCT e.elem->>'left_id') FROM jsonb_array_elements(p->'pairs') AS e(elem))
       <> jsonb_array_length(p->'left')
    THEN RETURN false; END IF;

    RETURN true;
  END IF;

  -- ---- ordering / rearrange -------------------------------------------
  -- One shape, two meanings. ordering: items (words or pictures) put in
  -- order, a mark a position. rearrange (P23a): the chips of one sentence —
  -- always words, so a chip's text is never blank.
  IF v_type IN ('ordering', 'rearrange') THEN
    IF COALESCE(jsonb_typeof(p->'items'), '') <> 'array'
       OR COALESCE(jsonb_typeof(p->'correct_order'), '') <> 'array'
    THEN
      RETURN false;
    END IF;

    IF jsonb_array_length(p->'items') < 2 THEN RETURN false; END IF;
    IF jsonb_array_length(p->'correct_order') <> jsonb_array_length(p->'items') THEN
      RETURN false;
    END IF;

    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'items') AS e(elem)
      WHERE COALESCE(jsonb_typeof(e.elem), '') <> 'object'
         OR COALESCE(jsonb_typeof(e.elem->'id'), '') <> 'string'
         OR COALESCE(e.elem->>'id', '') !~ c_shown
         OR COALESCE(jsonb_typeof(e.elem->'text'), '') <> 'string'
         -- P23a: optional per-item image, same rule as the question-level one.
         OR (v_type = 'ordering'
             AND (e.elem ? 'image_path')
             AND NOT (
               jsonb_typeof(e.elem->'image_path') = 'null'
               OR (jsonb_typeof(e.elem->'image_path') = 'string'
                   AND COALESCE(e.elem->>'image_path', '') ~ c_shown)
             ))
         OR (v_type = 'rearrange' AND COALESCE(e.elem->>'text', '') !~ c_shown)
    ) THEN RETURN false; END IF;

    IF (SELECT count(DISTINCT e.elem->>'id') FROM jsonb_array_elements(p->'items') AS e(elem))
       <> jsonb_array_length(p->'items')
    THEN RETURN false; END IF;

    -- correct_order is a permutation of the item ids
    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'correct_order') AS e(elem)
      WHERE COALESCE(jsonb_typeof(e.elem), '') <> 'string'
         OR NOT EXISTS (
              SELECT 1 FROM jsonb_array_elements(p->'items') AS i(elem)
              WHERE i.elem->>'id' = e.elem #>> '{}'
            )
    ) THEN RETURN false; END IF;

    IF (SELECT count(DISTINCT e.elem #>> '{}') FROM jsonb_array_elements(p->'correct_order') AS e(elem))
       <> jsonb_array_length(p->'correct_order')
    THEN RETURN false; END IF;

    RETURN true;
  END IF;

  -- ---- tick_table / classify (P23a) -----------------------------------
  -- Both put every item under one of a few named groups. A tick table draws
  -- the groups as columns and the items as rows of text: two to five
  -- columns, one row or more. Classify sorts items — words or pictures —
  -- into two to four groups, and takes two items to be a sort at all.
  IF v_type IN ('tick_table', 'classify') THEN
    IF COALESCE(jsonb_typeof(p->'groups'), '') <> 'array'
       OR COALESCE(jsonb_typeof(p->'items'), '') <> 'array'
    THEN RETURN false; END IF;

    IF jsonb_array_length(p->'groups') NOT BETWEEN 2 AND (CASE v_type WHEN 'tick_table' THEN 5 ELSE 4 END) THEN
      RETURN false;
    END IF;
    IF jsonb_array_length(p->'items') < (CASE v_type WHEN 'tick_table' THEN 1 ELSE 2 END) THEN
      RETURN false;
    END IF;

    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'groups') AS e(elem)
      WHERE (
        jsonb_typeof(e.elem) = 'object'
        AND jsonb_typeof(e.elem->'id') = 'string'
        AND e.elem->>'id' ~ c_shown
        AND jsonb_typeof(e.elem->'text') = 'string'
        AND e.elem->>'text' ~ c_shown
      ) IS NOT TRUE
    ) THEN RETURN false; END IF;

    IF (SELECT count(DISTINCT e.elem->>'id') FROM jsonb_array_elements(p->'groups') AS e(elem))
       <> jsonb_array_length(p->'groups')
    THEN RETURN false; END IF;

    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'items') AS e(elem)
      WHERE (
        jsonb_typeof(e.elem) = 'object'
        AND jsonb_typeof(e.elem->'id') = 'string'
        AND e.elem->>'id' ~ c_shown
        AND jsonb_typeof(e.elem->'text') = 'string'
        -- the item's group is one of the groups
        AND jsonb_typeof(e.elem->'group_id') = 'string'
        AND EXISTS (
          SELECT 1 FROM jsonb_array_elements(p->'groups') AS g(elem)
          WHERE g.elem->>'id' = e.elem->>'group_id'
        )
        AND CASE
              WHEN v_type = 'tick_table' THEN e.elem->>'text' ~ c_shown
              -- classify: optional image, same rule as the question-level
              -- one, and an item needs text or an image.
              WHEN NOT (e.elem ? 'image_path') OR jsonb_typeof(e.elem->'image_path') = 'null'
                THEN e.elem->>'text' ~ c_shown
              ELSE jsonb_typeof(e.elem->'image_path') = 'string'
                   AND e.elem->>'image_path' ~ c_shown
            END
      ) IS NOT TRUE
    ) THEN RETURN false; END IF;

    IF (SELECT count(DISTINCT e.elem->>'id') FROM jsonb_array_elements(p->'items') AS e(elem))
       <> jsonb_array_length(p->'items')
    THEN RETURN false; END IF;

    RETURN true;
  END IF;

  -- ---- label_picture (P23a) -------------------------------------------
  -- Numbered markers on a picture, each named by typing or from a word bank.
  IF v_type = 'label_picture' THEN
    -- The picture is the question, so here image_path is required. That it
    -- is not blank was checked with the common keys.
    IF COALESCE(jsonb_typeof(p->'image_path'), '') <> 'string' THEN RETURN false; END IF;

    IF NOT (p ? 'mode') OR p->'mode' NOT IN ('"bank"'::jsonb, '"typing"'::jsonb) THEN
      RETURN false;
    END IF;

    IF COALESCE(jsonb_typeof(p->'labels'), '') <> 'array' THEN RETURN false; END IF;
    IF jsonb_array_length(p->'labels') < 1 THEN RETURN false; END IF;

    -- x and y place the marker: percent of the picture's width and height.
    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p->'labels') AS e(elem)
      WHERE (
        jsonb_typeof(e.elem) = 'object'
        AND jsonb_typeof(e.elem->'id') = 'string'
        AND e.elem->>'id' ~ c_shown
        AND jsonb_typeof(e.elem->'text') = 'string'
        AND e.elem->>'text' ~ c_shown
        AND jsonb_typeof(e.elem->'x') = 'number'
        AND e.elem->'x' >= '0'::jsonb
        AND e.elem->'x' <= '100'::jsonb
        AND jsonb_typeof(e.elem->'y') = 'number'
        AND e.elem->'y' >= '0'::jsonb
        AND e.elem->'y' <= '100'::jsonb
      ) IS NOT TRUE
    ) THEN RETURN false; END IF;

    IF (SELECT count(DISTINCT e.elem->>'id') FROM jsonb_array_elements(p->'labels') AS e(elem))
       <> jsonb_array_length(p->'labels')
    THEN RETURN false; END IF;

    -- bank: extra words beside the labels. Shape checked whatever the mode.
    IF p ? 'distractors' THEN
      IF jsonb_typeof(p->'distractors') <> 'array' THEN RETURN false; END IF;

      IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(p->'distractors') AS e(elem)
        WHERE (jsonb_typeof(e.elem) = 'string' AND e.elem #>> '{}' ~ c_shown) IS NOT TRUE
      ) THEN RETURN false; END IF;
    END IF;

    RETURN true;
  END IF;

  -- Unknown type.
  RETURN false;
END;
$$;

COMMENT ON FUNCTION public.item_payload_is_valid(jsonb) IS
  'Structural validation of an item payload — the schema a practice question stores. Fourteen types: mcq, mrq, pick_words, true_false, tick_table, cloze, short_answer, word_completion, numeric (forms number, money, fraction, mixed, ratio, time, measure), matching, ordering, rearrange, classify, label_picture. The question and every tip are formatted text, HTML of paragraphs, bold, italic, underline, strikethrough and lists, held to four times the length the app counts as it reads (8000 and 2000). Optional image_path and tip on every type (image_path is required for label_picture). An mcq or mrq may set fixed_order: true to keep its options as written; false is stored as the key left out. A short_answer holds accepted_answers, or marking: "teacher" with a model_answer (up to 2000 characters) and no accepted_answers; marked against its answers is stored as the key left out. Backs the payload CHECK on questions. Mirrored by the app''s zod schema (src/lib/items/schema.ts). Never raises: an unrecognised or malformed payload is simply invalid.';


-- ------------------------------------------------------------
-- 3. The sanitizer (D2)
--
-- Its latest definition (P41a) with what a Short Answer is served with.
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION app.sanitize_item_payload(p_payload jsonb, p_seed text, p_image_bucket text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $$
  SELECT
    jsonb_build_object(
      'type', p_payload->>'type',
      'question', p_payload->>'question',
      'options', (
          SELECT COALESCE(
            jsonb_agg(
              jsonb_build_object('number', e.ord::integer, 'text', e.elem->>'text')
              || app.item_image(e.elem, p_image_bucket)
              -- P41a: the options of a choice are in an order of the seed's,
              -- unless it keeps them as written. Pick Words keeps its sentence.
              ORDER BY
                CASE WHEN p_payload->>'type' IN ('mcq', 'mrq')
                      AND p_payload->'fixed_order' IS DISTINCT FROM 'true'::jsonb
                     THEN md5(COALESCE(p_seed, '') || e.ord::text) END,
                e.ord
            ),
            '[]'::jsonb
          )
          FROM jsonb_array_elements(
            CASE
              WHEN jsonb_typeof(p_payload->'options') = 'array' THEN p_payload->'options'
              ELSE '[]'::jsonb
            END
          ) WITH ORDINALITY AS e(elem, ord)
          WHERE jsonb_typeof(e.elem) = 'object'
      )
    )
    || app.item_image(p_payload, p_image_bucket)
    || CASE p_payload->>'type'
         WHEN 'true_false' THEN
           jsonb_build_object(
             'labels', CASE
               WHEN jsonb_typeof(p_payload->'labels') = 'array'
                 THEN jsonb_build_array(p_payload->'labels'->>0, p_payload->'labels'->>1)
               ELSE NULL::jsonb
             END
           )

         WHEN 'numeric' THEN
           jsonb_build_object(
             'form', CASE
               WHEN p_payload->>'form' IN ('fraction', 'mixed', 'ratio', 'money', 'time', 'measure')
                 THEN p_payload->>'form'
               ELSE 'number'
             END,
             'unit', p_payload->>'unit',
             'units', CASE
               WHEN p_payload->>'form' = 'measure' AND jsonb_typeof(p_payload->'units') = 'array'
                 THEN jsonb_build_array(p_payload->'units'->>0, p_payload->'units'->>1)
               ELSE NULL::jsonb
             END,
             -- Which clock to draw, never which half of the day.
             'clock', CASE
               WHEN p_payload->>'form' = 'time'
                 THEN CASE WHEN p_payload->>'period' IN ('am', 'pm') THEN 12 ELSE 24 END
               ELSE NULL::integer
             END,
             -- How many boxes a ratio has.
             'terms', CASE
               WHEN p_payload->>'form' = 'ratio' AND jsonb_typeof(p_payload->'parts') = 'array'
                 THEN jsonb_array_length(p_payload->'parts')
               ELSE NULL::integer
             END
           )

         WHEN 'word_completion' THEN
           jsonb_build_object(
             'length', CASE
               WHEN jsonb_typeof(p_payload->'answer') = 'string'
                 THEN char_length(p_payload->>'answer')
               ELSE NULL::integer
             END,
             'first_letter', CASE
               WHEN jsonb_typeof(p_payload->'answer') = 'string'
                    AND p_payload->'reveal_first' = 'true'::jsonb
                 THEN left(p_payload->>'answer', 1)
               ELSE NULL::text
             END
           )

         WHEN 'cloze' THEN
           jsonb_build_object(
             'text', p_payload->>'text',
             'mode', CASE
               WHEN p_payload->>'mode' IN ('bank', 'choices') THEN p_payload->>'mode'
               ELSE 'typing'
             END,
             'reuse', COALESCE(p_payload->'reuse' = 'true'::jsonb, false),
             'blanks', (
               SELECT COALESCE(
                 jsonb_agg(
                   jsonb_build_object(
                     'index', CASE WHEN jsonb_typeof(e.elem->'index') = 'number' THEN e.elem->'index' END
                   )
                   || CASE
                        WHEN p_payload->>'mode' = 'choices' THEN
                          jsonb_build_object(
                            'choices', (
                              SELECT COALESCE(
                                jsonb_agg(
                                  c.word
                                  ORDER BY
                                    md5(COALESCE(p_seed, '') || COALESCE(e.elem->>'index', '') || c.word),
                                    c.word
                                ),
                                '[]'::jsonb
                              )
                              FROM jsonb_array_elements_text(
                                CASE WHEN jsonb_typeof(e.elem->'choices') = 'array'
                                     THEN e.elem->'choices' ELSE '[]'::jsonb END
                              ) AS c(word)
                            )
                          )
                        ELSE '{}'::jsonb
                      END
                   ORDER BY e.ord
                 ),
                 '[]'::jsonb
               )
               FROM jsonb_array_elements(
                 CASE WHEN jsonb_typeof(p_payload->'blanks') = 'array'
                      THEN p_payload->'blanks' ELSE '[]'::jsonb END
               ) WITH ORDINALITY AS e(elem, ord)
               WHERE jsonb_typeof(e.elem) = 'object'
             ),
             -- Each blank's answer once (its first accepted spelling) plus
             -- the extra words. UNION drops a word that is there twice.
             'bank', CASE
               WHEN p_payload->>'mode' = 'bank' THEN (
                 SELECT COALESCE(
                   jsonb_agg(w.word ORDER BY md5(COALESCE(p_seed, '') || w.word), w.word),
                   '[]'::jsonb
                 )
                 FROM (
                   SELECT b.elem->'accepted'->>0 AS word
                   FROM jsonb_array_elements(
                     CASE WHEN jsonb_typeof(p_payload->'blanks') = 'array'
                          THEN p_payload->'blanks' ELSE '[]'::jsonb END
                   ) AS b(elem)
                   UNION
                   SELECT d.word
                   FROM jsonb_array_elements_text(
                     CASE WHEN jsonb_typeof(p_payload->'distractors') = 'array'
                          THEN p_payload->'distractors' ELSE '[]'::jsonb END
                   ) AS d(word)
                 ) AS w
                 WHERE w.word IS NOT NULL
               )
               ELSE NULL::jsonb
             END
           )

         WHEN 'matching' THEN
           jsonb_build_object(
             'left', app.sanitize_item_list(p_payload->'left', NULL, p_image_bucket),
             -- Never dealt with every answer beside its own item.
             'right', app.item_unsolved(
               app.sanitize_item_list(p_payload->'right', COALESCE(p_seed, ''), p_image_bucket),
               'id',
               ARRAY(
                 SELECT (
                   SELECT min(pr.elem->>'right_id')
                   FROM jsonb_array_elements(
                     CASE WHEN jsonb_typeof(p_payload->'pairs') = 'array'
                        THEN p_payload->'pairs' ELSE '[]'::jsonb END
                   ) AS pr(elem)
                   WHERE pr.elem->>'left_id' = l.elem->>'id'
                 )
                 FROM jsonb_array_elements(
                   CASE WHEN jsonb_typeof(p_payload->'left') = 'array'
                        THEN p_payload->'left' ELSE '[]'::jsonb END
                 ) WITH ORDINALITY AS l(elem, ord)
                 ORDER BY l.ord
               )
             )
           )

         WHEN 'ordering' THEN
           jsonb_build_object(
             -- Never dealt already in order.
             'items', app.item_unsolved(
               app.sanitize_item_list(p_payload->'items', COALESCE(p_seed, ''), p_image_bucket),
               'id',
               ARRAY(
                 SELECT o.elem #>> '{}'
                 FROM jsonb_array_elements(
                   CASE WHEN jsonb_typeof(p_payload->'correct_order') = 'array'
                        THEN p_payload->'correct_order' ELSE '[]'::jsonb END
                 ) WITH ORDINALITY AS o(elem, ord)
                 ORDER BY o.ord
               )
             )
           )

         WHEN 'rearrange' THEN
           jsonb_build_object(
             -- Never dealt already reading as the sentence: by the chips'
             -- words, since two chips can carry the same word.
             'items', app.item_unsolved(
               app.sanitize_item_list(p_payload->'items', COALESCE(p_seed, ''), NULL),
               'text',
               ARRAY(
                 SELECT (
                   SELECT min(c.elem->>'text')
                   FROM jsonb_array_elements(
                     CASE WHEN jsonb_typeof(p_payload->'items') = 'array'
                        THEN p_payload->'items' ELSE '[]'::jsonb END
                   ) AS c(elem)
                   WHERE c.elem->>'id' = o.elem #>> '{}'
                 )
                 FROM jsonb_array_elements(
                   CASE WHEN jsonb_typeof(p_payload->'correct_order') = 'array'
                        THEN p_payload->'correct_order' ELSE '[]'::jsonb END
                 ) WITH ORDINALITY AS o(elem, ord)
                 ORDER BY o.ord
               )
             )
           )

         WHEN 'tick_table' THEN
           jsonb_build_object(
             'groups', app.sanitize_item_list(p_payload->'groups', NULL, NULL),
             'items', app.sanitize_item_list(p_payload->'items', NULL, NULL)
           )

         WHEN 'classify' THEN
           jsonb_build_object(
             'groups', app.sanitize_item_list(p_payload->'groups', NULL, NULL),
             'items', app.sanitize_item_list(p_payload->'items', COALESCE(p_seed, ''), p_image_bucket)
           )

         WHEN 'label_picture' THEN
           jsonb_build_object(
             'mode', CASE
               WHEN p_payload->>'mode' IN ('bank', 'typing') THEN p_payload->>'mode'
               ELSE NULL::text
             END,
             -- Where to draw each numbered marker. The label's name stays
             -- behind: in bank mode it is one of the bank's words.
             'markers', (
               SELECT COALESCE(
                 jsonb_agg(
                   jsonb_build_object(
                     'id', e.elem->>'id',
                     'number', e.ord::integer,
                     'x', CASE WHEN jsonb_typeof(e.elem->'x') = 'number' THEN e.elem->'x' END,
                     'y', CASE WHEN jsonb_typeof(e.elem->'y') = 'number' THEN e.elem->'y' END
                   )
                   ORDER BY e.ord
                 ),
                 '[]'::jsonb
               )
               FROM jsonb_array_elements(
                 CASE WHEN jsonb_typeof(p_payload->'labels') = 'array'
                      THEN p_payload->'labels' ELSE '[]'::jsonb END
               ) WITH ORDINALITY AS e(elem, ord)
               WHERE jsonb_typeof(e.elem) = 'object'
             ),
             -- One word a label, so two parts with the same name give the
             -- bank that name twice, plus the extra words.
             'bank', CASE
               WHEN p_payload->>'mode' = 'bank' THEN (
                 SELECT COALESCE(
                   jsonb_agg(w.word ORDER BY md5(COALESCE(p_seed, '') || w.word), w.word),
                   '[]'::jsonb
                 )
                 FROM (
                   SELECT l.elem->>'text' AS word
                   FROM jsonb_array_elements(
                     CASE WHEN jsonb_typeof(p_payload->'labels') = 'array'
                          THEN p_payload->'labels' ELSE '[]'::jsonb END
                   ) AS l(elem)
                   WHERE jsonb_typeof(l.elem) = 'object'
                   UNION ALL
                   SELECT d.word
                   FROM jsonb_array_elements_text(
                     CASE WHEN jsonb_typeof(p_payload->'distractors') = 'array'
                          THEN p_payload->'distractors' ELSE '[]'::jsonb END
                   ) AS d(word)
                 ) AS w
                 WHERE w.word IS NOT NULL
               )
               ELSE NULL::jsonb
             END
           )

         -- P47a: who marks it, which is how it is answered. Never the model
         -- answer, which is its key.
         WHEN 'short_answer' THEN
           jsonb_build_object(
             'marking', CASE WHEN app.item_teacher_marked(p_payload) THEN 'teacher' ELSE 'key' END
           )

         ELSE '{}'::jsonb
       END;
$$;

COMMENT ON FUNCTION app.sanitize_item_payload(jsonb, text, text) IS
  'The one item sanitizer (P21-D6, P23b): the content a runner may show, and never a key or a tip. Emits type, question, image_path + image_bucket, options[{number, text, image_path, image_bucket}], plus by type: labels (true_false); form, unit, units, clock, terms (numeric); length, first_letter (word_completion); marking, key or teacher (short_answer); text, mode, reuse, blanks[{index, choices?}], bank (cloze); left, right (matching); items (ordering, rearrange); groups, items (tick_table, classify); markers[{id, number, x, y}], mode, bank (label_picture). Lists a pupil must not see in the builder''s order are scrambled by md5(seed || id), and the options of an mcq or mrq by md5(seed || their place) unless it sets fixed_order. Internal to the practice content RPCs.';


-- ------------------------------------------------------------
-- 4. An answer that waits (D3)
-- ------------------------------------------------------------

ALTER TABLE public.practice_answers ALTER COLUMN marks DROP NOT NULL;

COMMENT ON COLUMN public.practice_answers.marks IS
  'Server-owned share of the question''s one mark. Set by '
  'grade_practice_answer(): parts right / parts in the question, to four '
  'decimals, for a question marked by its key; for one a teacher marks, '
  'NULL while the answer waits and then the mark the teacher gave '
  '(mark_practice_answer). 1 = full marks, 0 = nothing right, ungradable or '
  'left empty. Not readable by authenticated (no column grant), like '
  'is_correct.';

COMMENT ON COLUMN public.practice_sessions.marks IS
  'The session''s score: the sum of its answers'' marks, out of '
  'total_questions at one mark a question. An answer waiting for a teacher '
  'adds nothing until it is marked.';

CREATE OR REPLACE FUNCTION public.grade_practice_answer()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_payload jsonb;
  v_correct integer;
  v_total integer;
  -- What the write itself put in `marks`, before it is discarded below.
  v_given numeric := NEW.marks;
BEGIN
  -- A question deleted after it was answered: question_id is ON DELETE SET
  -- NULL, and that is all that changed. The answer was marked when it was
  -- given and keeps that mark, whatever the caller sent in the mark columns.
  -- One that was still waiting for a teacher has nothing left to be marked
  -- against, and earns nothing.
  IF TG_OP = 'UPDATE'
     AND NEW.question_id IS NULL
     AND OLD.question_id IS NOT NULL
     AND NEW.selected_options IS NOT DISTINCT FROM OLD.selected_options
     AND NEW.text_answer IS NOT DISTINCT FROM OLD.text_answer
     AND NEW.response IS NOT DISTINCT FROM OLD.response
  THEN
    NEW.is_correct := OLD.is_correct;
    NEW.marks := COALESCE(OLD.marks, 0);
    RETURN NEW;
  END IF;

  -- Default deny: whatever the caller sent in the mark columns is discarded.
  NEW.is_correct := FALSE;
  NEW.marks := 0;

  SELECT q.payload INTO v_payload
  FROM public.questions q
  WHERE q.id = NEW.question_id;

  -- An answer to no question cannot earn anything.
  IF NOT FOUND THEN
    RETURN NEW;
  END IF;

  -- P47a: an answer a teacher marks. Given, it waits; left empty, it has
  -- earned nothing. The mark comes later, as a write to `marks` that leaves
  -- the answer as it is: that write is kept. mark_practice_answer is the
  -- one that makes it, and no role of the API may update this table.
  IF app.item_teacher_marked(v_payload) THEN
    IF TG_OP = 'UPDATE'
       AND NEW.question_id IS NOT DISTINCT FROM OLD.question_id
       AND NEW.selected_options IS NOT DISTINCT FROM OLD.selected_options
       AND NEW.text_answer IS NOT DISTINCT FROM OLD.text_answer
       AND NEW.response IS NOT DISTINCT FROM OLD.response
    THEN
      NEW.marks := v_given;
    ELSIF app.item_typed(NEW.text_answer) <> '' THEN
      NEW.marks := NULL;
    END IF;

    NEW.is_correct := COALESCE(NEW.marks = 1, FALSE);
    RETURN NEW;
  END IF;

  SELECT g.correct, g.total
  INTO v_correct, v_total
  FROM app.grade_item_response(
    v_payload, NEW.selected_options, NEW.text_answer, NEW.response
  ) AS g;

  -- One mark a question, shared among its parts. An ungradable answer
  -- (0 of 0) keeps the default.
  IF v_total > 0 THEN
    NEW.marks := round(v_correct::numeric / v_total, 4);
    NEW.is_correct := (v_correct = v_total);
  END IF;

  RETURN NEW;
END;
$$;

COMMENT ON FUNCTION public.grade_practice_answer() IS
  'BEFORE INSERT/UPDATE grader for practice_answers. For a question marked '
  'by its key: from app.grade_item_response over the question''s payload, '
  'marks = parts right / parts in the question (one mark a question) and '
  'is_correct = full marks. For one a teacher marks: marks = NULL for an '
  'answer that was given, which waits, and 0 for one left empty; a later '
  'write to marks that leaves the answer as it is is the teacher''s mark, '
  'and is kept. Never raises.';


-- ------------------------------------------------------------
-- 5. The marked stage (D3, D5)
--
-- It takes the marks teachers have given, by the question's id. Without
-- them every answer a teacher marks is one that waits, as on the page a
-- pupil is shown on finishing.
-- ------------------------------------------------------------

DROP FUNCTION app.mark_stage_answers(uuid, jsonb);

CREATE FUNCTION app.mark_stage_answers(
  p_stage_id uuid,
  p_answers jsonb,
  p_given jsonb DEFAULT '{}'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path TO ''
AS $$
DECLARE
  v_result jsonb;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.stages s WHERE s.id = p_stage_id) THEN
    RAISE EXCEPTION 'Stage not found: %', p_stage_id;
  END IF;

  WITH read AS (
    SELECT
      a.number,
      a.question_id,
      a.payload,
      a.selected_options,
      app.item_teacher_marked(a.payload) AS by_teacher,
      -- A teacher's mark for an answer that was given: NULL while it waits.
      -- One left empty has earned nothing.
      CASE
        WHEN app.item_typed(a.text_answer) <> ''
          THEN (p_given->>(a.question_id::text))::numeric
        ELSE 0
      END AS given,
      g.correct,
      g.total,
      g.right_parts
    FROM app.stage_answers(p_stage_id, p_answers) AS a
    CROSS JOIN LATERAL app.grade_item_response(
      a.payload, a.selected_options, a.text_answer, a.response
    ) AS g
  ),
  marked AS (
    SELECT
      r.number,
      r.question_id,
      r.payload,
      r.selected_options,
      -- A teacher's question has one part, right when it has the whole mark.
      CASE WHEN r.by_teacher THEN (COALESCE(r.given, 0) = 1)::integer ELSE r.correct END AS correct,
      CASE WHEN r.by_teacher THEN 1 ELSE r.total END AS total,
      CASE WHEN r.by_teacher THEN '{}'::text[] ELSE r.right_parts END AS right_parts,
      -- One mark a question, shared among its parts; an ungradable answer
      -- (0 of 0) earns nothing.
      CASE
        WHEN r.by_teacher THEN r.given
        WHEN r.total > 0 THEN round(r.correct::numeric / r.total, 4)
        ELSE 0
      END AS marks
    FROM read r
  )
  SELECT jsonb_build_object(
    -- An answer that waits adds nothing.
    'marks', COALESCE(sum(m.marks), 0),
    'total', count(*),
    'questions', COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'question_id', m.question_id,
          'correct', m.correct,
          'total', m.total,
          'right', to_jsonb(m.right_parts),
          'marks', m.marks,
          -- Tips are for an answer that fell short. One that earned the
          -- whole mark gets none, and one that waits gets none yet.
          'tips', CASE
            WHEN m.marks < 1 THEN app.item_tips(m.payload, m.selected_options)
            ELSE '[]'::jsonb
          END
        )
        ORDER BY m.number
      ),
      '[]'::jsonb
    )
  )
  INTO v_result
  FROM marked m;

  RETURN v_result;
END;
$$;

ALTER FUNCTION app.mark_stage_answers(uuid, jsonb, jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION app.mark_stage_answers(uuid, jsonb, jsonb) FROM PUBLIC, anon, authenticated;

COMMENT ON FUNCTION app.mark_stage_answers(uuid, jsonb, jsonb) IS
  'A finished stage marked without being recorded (P23c, P28a, P47a). '
  'p_answers = [{question_id, selected_options, text_answer, response}], any '
  'key absent or null. Returns {marks, total, questions: [{question_id, '
  'correct, total, right, marks, tips}]}: EVERY question of the stage in the '
  'builder''s order, the unanswered ones with 0; correct of total and right '
  '(the parts of the answer that were right, as app.grade_item_response names '
  'them) from the grader, marks = round(correct / total, 4) (0 when '
  'ungradable), tips = app.item_tips for an answer short of the whole mark, '
  '[] otherwise. An answer to a question a teacher marks '
  '(app.item_teacher_marked) is not graded: its marks are the ones p_given '
  'holds for the question, {question_id: marks}, and NULL where it holds '
  'none, which is an answer that waits; it is 0 or 1 of 1, and has no tips '
  'while it waits. The stage''s marks are the sum of the marks given. No '
  'payload and no answer key is returned: a pupil is told which parts of '
  'their own answer were right, never the right answer to one got wrong. The '
  'answers are read by app.stage_answers. Raises when the stage does not '
  'exist. Writes nothing. Internal to the marking RPCs.';

COMMENT ON FUNCTION public.submit_practice_session(uuid, uuid, jsonb) IS
  'Records one finished practice session of the caller on a stage, in a '
  'classroom, and hands back how it was marked. p_answers = [{question_id, '
  'selected_options, text_answer, response}], read as app.stage_answers reads '
  'them: every question of the stage counts and one left out earns nothing. '
  'Returns app.mark_stage_answers'' {marks, total, questions: [{question_id, '
  'correct, total, right, marks, tips}]}, never a right answer; an answer a '
  'teacher is to mark has marks = null and adds nothing to the session yet. '
  'The session does every assignment of the stage the caller was given in the '
  'classroom and had yet to do. Refused unless the caller is a student of the '
  'classroom, the classroom is live and the stage is of its subject.';


-- ------------------------------------------------------------
-- 6. A teacher marks an answer (D4)
-- ------------------------------------------------------------

CREATE FUNCTION public.mark_practice_answer(
  p_session_id uuid,
  p_question_id uuid,
  p_marks numeric
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_answer_id uuid;
BEGIN
  IF p_marks IS NULL OR p_marks NOT IN (0, 0.5, 1) THEN
    RAISE EXCEPTION 'A mark is 0, 0.5 or 1' USING ERRCODE = '22023';
  END IF;

  -- The session is held first, so two marks given to it at once are summed
  -- one after the other.
  PERFORM 1
  FROM public.practice_sessions ps
  WHERE ps.id = p_session_id
  FOR UPDATE;

  SELECT pa.id
  INTO v_answer_id
  FROM public.practice_answers pa
  JOIN public.practice_sessions ps ON ps.id = pa.session_id
  JOIN public.questions q ON q.id = pa.question_id
  WHERE pa.session_id = p_session_id
    AND pa.question_id = p_question_id
    AND ps.completed_at IS NOT NULL
    AND app.is_classroom_teacher(ps.classroom_id)
    AND app.item_teacher_marked(q.payload)
    AND app.item_typed(pa.text_answer) <> '';

  -- Said the same whichever of them it was, so a refusal tells nothing of a
  -- session the caller may not read.
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No answer to mark' USING ERRCODE = '42501';
  END IF;

  UPDATE public.practice_answers
  SET marks = p_marks
  WHERE id = v_answer_id;

  UPDATE public.practice_sessions ps
  SET marks = (
    SELECT COALESCE(sum(pa.marks), 0)
    FROM public.practice_answers pa
    WHERE pa.session_id = ps.id
  )
  WHERE ps.id = p_session_id;
END;
$$;

ALTER FUNCTION public.mark_practice_answer(uuid, uuid, numeric) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.mark_practice_answer(uuid, uuid, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_practice_answer(uuid, uuid, numeric)
  TO authenticated, service_role;

COMMENT ON FUNCTION public.mark_practice_answer(uuid, uuid, numeric) IS
  'A teacher''s mark for one answer of a finished practice session: 0, 0.5 or '
  '1, the share of the question''s one mark. It may be given again, which '
  'replaces it. The session''s marks become the sum of its answers'' marks. '
  'Refused unless the caller teaches the session''s classroom, the question '
  'is one a teacher marks (app.item_teacher_marked) and the answer was given.';


-- ------------------------------------------------------------
-- 7. A finished session read back (D5)
--
-- As P31a wrote it, and marked with the marks teachers have given.
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.review_practice_session(p_session_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_session public.practice_sessions;
  v_answers jsonb;
  v_given jsonb;
  v_marked jsonb;
  v_key jsonb;
BEGIN
  -- Whoever the read policy on practice_sessions lets read the session.
  SELECT ps.*
  INTO v_session
  FROM public.practice_sessions ps
  WHERE ps.id = p_session_id
    AND ps.completed_at IS NOT NULL
    AND (
      ps.student_id = (SELECT auth.uid())
      OR (SELECT app.is_admin())
      OR app.is_classroom_staff(ps.classroom_id)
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
        jsonb_build_object('question_id', pa.question_id)
        || CASE WHEN pa.selected_options IS NULL THEN '{}'::jsonb
                ELSE jsonb_build_object('selected_options', to_jsonb(pa.selected_options)) END
        || CASE WHEN pa.text_answer IS NULL THEN '{}'::jsonb
                ELSE jsonb_build_object('text_answer', pa.text_answer) END
        || CASE WHEN pa.response IS NULL THEN '{}'::jsonb
                ELSE jsonb_build_object('response', pa.response) END
      ),
      '[]'::jsonb
    ),
    COALESCE(
      jsonb_object_agg(pa.question_id, pa.marks) FILTER (WHERE pa.marks IS NOT NULL),
      '{}'::jsonb
    )
  INTO v_answers, v_given
  FROM public.practice_answers pa
  WHERE pa.session_id = p_session_id
    AND pa.question_id IS NOT NULL;

  -- Marked again, for which parts were right and for the tips, neither of
  -- which is stored. A question that came into the stage after the session
  -- is not one of the session's.
  v_marked := app.mark_stage_answers(v_session.stage_id, v_answers, v_given);

  -- The answer key is for the staff who follow the session. Its student is
  -- never handed the answer to a question, here or anywhere.
  IF v_session.student_id IS DISTINCT FROM (SELECT auth.uid())
     AND ((SELECT app.is_admin()) OR app.is_classroom_staff(v_session.classroom_id))
  THEN
    SELECT COALESCE(jsonb_object_agg(q.id, q.payload), '{}'::jsonb)
    INTO v_key
    FROM public.questions q
    WHERE q.id IN (
      SELECT pa.question_id
      FROM public.practice_answers pa
      WHERE pa.session_id = p_session_id
    );
  END IF;

  RETURN jsonb_build_object(
    'student_id', v_session.student_id,
    'classroom_id', v_session.classroom_id,
    'completed_at', v_session.completed_at,
    -- Dealt by the session's own id, so it reads the same every time.
    'run', app.serve_stage(v_session.stage_id, p_session_id::text),
    'answers', v_answers,
    'key', v_key,
    'marked', jsonb_build_object(
      -- The score is the one on record.
      'marks', v_session.marks,
      'total', v_session.total_questions,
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

COMMENT ON FUNCTION public.review_practice_session(uuid) IS
  'A finished practice session as the page a pupil is shown on finishing: '
  '{student_id, classroom_id, completed_at, run (app.serve_stage), answers '
  '(as submit_practice_session takes them), marked (app.mark_stage_answers), '
  'key}. NULL unless the caller may read the session: its student, a teacher '
  'of its classroom, a manager of its organization or an admin. The score is '
  'the one on record; the questions are read as they stand now, so one changed '
  'since is marked by what it now says and one deleted since is left out. An '
  'answer to a question a teacher marks has the mark on record for it, and '
  'marks = null while it waits. `key` is the payload of each question the '
  'session answered, by its id, answer key included: it is handed to staff '
  'and is NULL for the student, who is never handed a right answer.';


-- ------------------------------------------------------------
-- 8. Learning points are scored by marked answers (D6)
--
-- dashboard_learning_points as P45a wrote it. An answer that waits says
-- nothing yet of what its student knows, so the question counts by the last
-- answer to it that has been marked.
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.dashboard_learning_points(p_classroom_ids uuid[])
RETURNS TABLE (
  classroom_id uuid,
  student_id uuid,
  learning_point_id uuid,
  name text,
  score numeric,
  questions integer
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  WITH latest AS (
    -- Each question a student has answered, by the answer they gave last
    -- of those that have been marked.
    SELECT DISTINCT ON (ps.classroom_id, ps.student_id, pa.question_id)
      ps.classroom_id,
      ps.student_id,
      pa.question_id,
      pa.marks,
      ps.completed_at
    FROM public.practice_answers pa
    JOIN public.practice_sessions ps ON ps.id = pa.session_id
    JOIN public.classroom_students cs
      ON cs.classroom_id = ps.classroom_id AND cs.student_id = ps.student_id
    WHERE ps.classroom_id IN (SELECT app.dashboard_classrooms(p_classroom_ids))
      AND ps.completed_at IS NOT NULL
      AND pa.question_id IS NOT NULL
      AND pa.marks IS NOT NULL
    ORDER BY ps.classroom_id, ps.student_id, pa.question_id, ps.completed_at DESC
  ),
  recent AS (
    -- Of those, the ten answered last on each learning point, by the
    -- learning points the questions are filed under now.
    SELECT
      l.classroom_id,
      l.student_id,
      qt.tag_id,
      l.marks,
      row_number() OVER (
        PARTITION BY l.classroom_id, l.student_id, qt.tag_id
        ORDER BY l.completed_at DESC, l.question_id
      ) AS place
    FROM latest l
    JOIN public.question_tags qt ON qt.question_id = l.question_id
  )
  SELECT
    r.classroom_id,
    r.student_id,
    r.tag_id,
    t.name,
    avg(r.marks),
    count(*)::integer
  FROM recent r
  JOIN public.tags t ON t.id = r.tag_id
  WHERE r.place <= 10
  GROUP BY r.classroom_id, r.student_id, r.tag_id, t.name;
$$;

COMMENT ON FUNCTION public.dashboard_learning_points(uuid[]) IS
  'How each enrolled student does on each learning point, in the caller''s '
  'live classrooms among those named: the share of the marks earned on the '
  'ten questions of it they answered last, each question by its latest answer '
  'that has been marked (one waiting for a teacher is passed over). '
  '`questions` is how many counted, up to ten.';
