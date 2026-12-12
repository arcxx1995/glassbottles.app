-- Runnable check for migration 072.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/072_sand_drawing.test.sql
-- Runs inside one transaction and rolls back.

BEGIN;

ALTER TABLE public.profiles ALTER COLUMN age_confirmed_at SET DEFAULT now();
INSERT INTO auth.users (id, email, email_confirmed_at)
SELECT ('00000000-0000-4000-8000-00000000072' || n)::uuid, 'sand-' || n || '@example.invalid', now()
FROM generate_series(1, 3) n;
INSERT INTO public.memberships (user_id, plan, status, access_until)
SELECT ('00000000-0000-4000-8000-00000000072' || n)::uuid, 'yearly', 'active', now() + interval '30 days'
FROM generate_series(1, 3) n;
UPDATE public.rooms SET finished_at = now() WHERE starts_at IS NULL AND finished_at IS NULL;

CREATE TEMP TABLE t (k TEXT PRIMARY KEY, v UUID);
GRANT ALL ON t TO authenticated;
CREATE FUNCTION pg_temp.as_user(n INT) RETURNS VOID LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-00000000072' || n || '","role":"authenticated"}', true);
$$;

DO $$
BEGIN
  IF has_table_privilege('authenticated', 'public.room_strokes', 'SELECT')
     OR has_table_privilege('authenticated', 'public.drawings', 'SELECT')
     OR has_function_privilege('authenticated', 'public.apply_drawing_screen(uuid, text, text)', 'EXECUTE')
     OR NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'rescreen-drawings') THEN
    RAISE EXCEPTION 'BUG: grants or cron';
  END IF;
END;
$$;

SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
INSERT INTO t SELECT 'room', public.find_table('sand_drawing');
DO $$
BEGIN
  BEGIN
    PERFORM public.add_stroke((SELECT v FROM t WHERE k = 'room'), 0, '[[1,2]]');
    RAISE EXCEPTION 'BUG: drew before the table began';
  EXCEPTION WHEN invalid_parameter_value THEN
    IF SQLERRM <> 'not_now' THEN RAISE; END IF;
  END;
END;
$$;
SELECT pg_temp.as_user(2);
SELECT public.find_table('sand_drawing');
SELECT public.begin_table((SELECT v FROM t WHERE k = 'room'));

-- Strokes: validated, live, undoable by their own drawer only.
DO $$
DECLARE
  room UUID := (SELECT v FROM t WHERE k = 'room');
  bad  JSONB;
BEGIN
  IF public.get_room(room) ->> 'prompt' IS NULL THEN
    RAISE EXCEPTION 'BUG: no prompt';
  END IF;
  FOREACH bad IN ARRAY ARRAY['[]', '[[1]]', '[[1,2,3]]', '[[1.5,2]]', '[[-1,2]]', '[[1,1001]]', '[["1",2]]', '{"a":1}',
                            (SELECT jsonb_agg(jsonb_build_array(i, i)) FROM generate_series(1, 201) i)::text]::jsonb[] LOOP
    BEGIN
      PERFORM public.add_stroke(room, 0, bad);
      RAISE EXCEPTION 'BUG: bad stroke % accepted', bad;
    EXCEPTION WHEN invalid_parameter_value THEN
      IF SQLERRM <> 'bad_stroke' THEN RAISE; END IF;
    END;
  END LOOP;
  BEGIN
    PERFORM public.add_stroke(room, 6, '[[1,2]]');
    RAISE EXCEPTION 'BUG: colour 6';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  PERFORM public.add_stroke(room, 2, '[[100,100],[200,200]]');
  PERFORM public.add_stroke(room, 3, '[[300,300]]');
END;
$$;
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  room UUID := (SELECT v FROM t WHERE k = 'room');
  s    JSONB;
BEGIN
  PERFORM public.add_stroke(room, 0, '[[500,500],[600,650]]');
  PERFORM public.undo_stroke(room); -- undoes 1's own stroke, not 2's
  s := public.get_strokes(room);
  IF jsonb_array_length(s) <> 2 OR EXISTS (SELECT 1 FROM jsonb_array_elements(s) x WHERE (x ->> 'mine')::boolean) THEN
    RAISE EXCEPTION 'BUG: strokes after undo %', s;
  END IF;
  RAISE NOTICE 'ok: strokes';
END;
$$;
SELECT pg_temp.as_user(3);
DO $$
BEGIN
  BEGIN
    PERFORM public.get_strokes((SELECT v FROM t WHERE k = 'room'));
    RAISE EXCEPTION 'BUG: outsider read strokes';
  EXCEPTION WHEN insufficient_privilege THEN
    IF SQLERRM <> 'not_in_room' THEN RAISE; END IF;
  END;
END;
$$;

-- The table ends: a drawing is made, screened, and only then kept.
RESET role;
UPDATE public.rooms SET starts_at = now() - interval '15 minutes', ends_at = now() - interval '1 minute'
WHERE id = (SELECT v FROM t WHERE k = 'room');
SELECT public.close_rooms();
DO $$
DECLARE
  d public.drawings%ROWTYPE;
BEGIN
  SELECT * INTO d FROM public.drawings WHERE room_id = (SELECT v FROM t WHERE k = 'room');
  IF d.id IS NULL OR jsonb_array_length(d.strokes) <> 2 OR d.strokes -> 0 ->> 'c' <> '2' OR d.prompt IS NULL THEN
    RAISE EXCEPTION 'BUG: drawing snapshot %', d.strokes;
  END IF;
  INSERT INTO t VALUES ('drawing', d.id);
END;
$$;
SET LOCAL role authenticated;
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF jsonb_array_length(public.get_keepsakes() -> 'drawings') <> 0 THEN
    RAISE EXCEPTION 'BUG: unscreened drawing kept';
  END IF;
END;
$$;
RESET role;
SELECT public.apply_drawing_screen((SELECT v FROM t WHERE k = 'drawing'), 'ok');
SET LOCAL role authenticated;
DO $$
BEGIN
  IF jsonb_array_length(public.get_keepsakes() -> 'drawings') <> 1 THEN
    RAISE EXCEPTION 'BUG: passed drawing not kept';
  END IF;
  RAISE NOTICE 'ok: drawing screened then kept';
END;
$$;

-- Unscreened drawings are held for review after six tries.
RESET role;
INSERT INTO public.rooms (kind, length_min, starts_at, ends_at, finished_at) VALUES
  ('sand_drawing', 10, now() - interval '1 hour', now() - interval '50 minutes', now());
INSERT INTO public.drawings (room_id, strokes, created_at, screen_attempts)
SELECT id, '[]', now() - interval '10 minutes', 6 FROM public.rooms WHERE kind = 'sand_drawing' AND ends_at = now() - interval '50 minutes';
SELECT public.rescreen_drawings();
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.drawings WHERE screen = 'held' AND screen_reason = 'review') THEN
    RAISE EXCEPTION 'BUG: stuck drawing not held';
  END IF;
  RAISE NOTICE 'ok: rescreen';
END;
$$;

ROLLBACK;
