-- Runnable check for migration 070.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/070_tables_deep_water.test.sql
-- Runs inside one transaction and rolls back.

BEGIN;

ALTER TABLE public.profiles ALTER COLUMN age_confirmed_at SET DEFAULT now();

-- 700 is free; 701–705 are members.
INSERT INTO auth.users (id, email, email_confirmed_at)
SELECT ('00000000-0000-4000-8000-00000000070' || n)::uuid, 'tables-' || n || '@example.invalid', now()
FROM generate_series(0, 5) n;
INSERT INTO public.memberships (user_id, plan, status, access_until)
SELECT ('00000000-0000-4000-8000-00000000070' || n)::uuid, 'yearly', 'active', now() + interval '30 days'
FROM generate_series(1, 5) n;

CREATE TEMP TABLE t (k TEXT PRIMARY KEY, v UUID);
GRANT ALL ON t TO authenticated;
CREATE FUNCTION pg_temp.as_user(n INT) RETURNS VOID LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-00000000070' || n || '","role":"authenticated"}', true);
$$;
CREATE FUNCTION pg_temp.u(n INT) RETURNS UUID LANGUAGE sql AS $$
  SELECT ('00000000-0000-4000-8000-00000000070' || n)::uuid;
$$;

DO $$
BEGIN
  IF (SELECT count(*) FROM public.deep_water_cards) <> 200
     OR (SELECT count(DISTINCT level) FROM public.deep_water_cards) <> 3 THEN
    RAISE EXCEPTION 'BUG: deck';
  END IF;
  IF has_table_privilege('authenticated', 'public.room_lines', 'SELECT')
     OR has_table_privilege('authenticated', 'public.deep_water_cards', 'SELECT')
     OR has_function_privilege('authenticated', 'public.begin_room(uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.wake_members(text, uuid, uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'BUG: clients reach table internals';
  END IF;
  RAISE NOTICE 'ok: deck and grants';
END;
$$;

SET LOCAL role authenticated;
DO $$
DECLARE n INT;
BEGIN
  FOR n IN 1..5 LOOP
    PERFORM pg_temp.as_user(n);
    PERFORM public.get_my_cabin();
  END LOOP;
END;
$$;
RESET role;
INSERT INTO t SELECT 'p' || n, public_id FROM public.member_profiles p
JOIN generate_series(1, 5) n ON p.user_id = pg_temp.u(n);
SET LOCAL role authenticated;

SELECT pg_temp.as_user(0);
DO $$
BEGIN
  BEGIN
    PERFORM public.find_table('deep_water');
    RAISE EXCEPTION 'BUG: free user opened a table';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;

-- 1 opens a Deep Water table; 2 is matched into it, and a full table begins.
SELECT pg_temp.as_user(1);
INSERT INTO t SELECT 'dw', public.find_table('deep_water');
DO $$
DECLARE
  r JSONB := public.get_room((SELECT v FROM t WHERE k = 'dw'));
BEGIN
  IF (r ->> 'begun')::boolean OR public.get_gatherings() -> 'waiting' ->> 'deep_water' <> '1' THEN
    RAISE EXCEPTION 'BUG: waiting table %', r;
  END IF;
  -- Asking again keeps you at the same table.
  IF public.find_table('deep_water') <> (SELECT v FROM t WHERE k = 'dw') THEN
    RAISE EXCEPTION 'BUG: second table for the same person';
  END IF;
END;
$$;
SELECT pg_temp.as_user(2);
DO $$
DECLARE
  room UUID := public.find_table('deep_water');
  r    JSONB;
BEGIN
  IF room <> (SELECT v FROM t WHERE k = 'dw') THEN
    RAISE EXCEPTION 'BUG: not matched into the waiting table';
  END IF;
  r := public.get_room(room);
  IF NOT (r ->> 'begun')::boolean OR (r ->> 'my_turn_to_draw')::boolean THEN
    RAISE EXCEPTION 'BUG: full table did not begin, or 2 drew first: %', r;
  END IF;
  BEGIN
    PERFORM public.draw_card(room, 'shallows');
    RAISE EXCEPTION 'BUG: drew out of turn';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  RAISE NOTICE 'ok: matched and begun';
END;
$$;

-- 1 draws; both answer (1 writes, 2 passes). 2 can't see 1's words until screened.
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  room UUID := (SELECT v FROM t WHERE k = 'dw');
BEGIN
  PERFORM public.draw_card(room, 'shallows');
  BEGIN
    PERFORM public.draw_card(room, 'deep');
    RAISE EXCEPTION 'BUG: drew twice before the card settled';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  BEGIN
    PERFORM public.answer_card(room, repeat('a', 501));
    RAISE EXCEPTION 'BUG: long answer';
  EXCEPTION WHEN string_data_right_truncation THEN NULL;
  END;
  PERFORM public.answer_card(room, 'Rain on a tin roof, always.');
  BEGIN
    PERFORM public.answer_card(room, 'again');
    RAISE EXCEPTION 'BUG: answered twice';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;
END;
$$;
SELECT pg_temp.as_user(2);
DO $$
DECLARE
  room UUID := (SELECT v FROM t WHERE k = 'dw');
  r    JSONB;
BEGIN
  PERFORM public.answer_card(room, NULL); -- pass
  r := public.get_room(room);
  IF r::text LIKE '%tin roof%' OR jsonb_array_length(r -> 'cards' -> 0 -> 'answers') <> 1 THEN
    RAISE EXCEPTION 'BUG: unscreened answer showed: %', r -> 'cards';
  END IF;
END;
$$;
RESET role;
SELECT public.apply_text_screen('room_lines',
  (SELECT id FROM public.room_lines WHERE user_id = pg_temp.u(1) AND kind = 'answer'), 'ok');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(2);
DO $$
DECLARE
  room UUID := (SELECT v FROM t WHERE k = 'dw');
  r    JSONB := public.get_room(room);
BEGIN
  IF r::text NOT LIKE '%tin roof%' OR NOT (r ->> 'my_turn_to_draw')::boolean THEN
    RAISE EXCEPTION 'BUG: screened answer or next turn: %', r;
  END IF;
  PERFORM public.draw_card(room, 'deep');
  IF public.get_room(room) -> 'cards' -> 1 ->> 'level' <> 'deep' THEN
    RAISE EXCEPTION 'BUG: wrong level';
  END IF;
  RAISE NOTICE 'ok: turns, answers, screening';
END;
$$;

-- A held answer is shown only to its writer, who may rewrite it.
SELECT pg_temp.as_user(1);
SELECT public.answer_card((SELECT v FROM t WHERE k = 'dw'), 'call me on 555 0100');
RESET role;
SELECT public.apply_text_screen('room_lines',
  (SELECT id FROM public.room_lines WHERE body = 'call me on 555 0100'), 'held', 'contact');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF public.get_room((SELECT v FROM t WHERE k = 'dw'))::text LIKE '%555%' THEN
    RAISE EXCEPTION 'BUG: held answer shown to the other';
  END IF;
END;
$$;
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  a JSONB;
BEGIN
  SELECT x INTO a FROM jsonb_array_elements(public.get_room((SELECT v FROM t WHERE k = 'dw')) -> 'cards' -> 1 -> 'answers') x
  WHERE (x ->> 'mine')::boolean;
  IF a ->> 'state' <> 'held' OR a ->> 'reason' <> 'contact' THEN
    RAISE EXCEPTION 'BUG: writer view of held answer %', a;
  END IF;
  PERFORM public.answer_card((SELECT v FROM t WHERE k = 'dw'), 'Something about the sea at night.');
  RAISE NOTICE 'ok: held answers';
END;
$$;

-- Tables that haven't begun: no Keep in touch, and Begin needs enough people.
SELECT pg_temp.as_user(3);
INSERT INTO t SELECT 'sand', public.find_table('sand_drawing');
DO $$
BEGIN
  BEGIN
    PERFORM public.begin_table((SELECT v FROM t WHERE k = 'sand'));
    RAISE EXCEPTION 'BUG: began alone';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
END;
$$;
SELECT pg_temp.as_user(4);
SELECT public.find_table('sand_drawing');
DO $$
BEGIN
  IF (public.get_room((SELECT v FROM t WHERE k = 'sand')) ->> 'begun')::boolean THEN
    RAISE EXCEPTION 'BUG: a table of 2 of 4 began by itself';
  END IF;
  BEGIN
    PERFORM public.keep_in_touch((SELECT v FROM t WHERE k = 'sand'), (SELECT v FROM t WHERE k = 'p3'));
    RAISE EXCEPTION 'BUG: keep in touch from a table that never began';
  EXCEPTION WHEN insufficient_privilege THEN
    IF SQLERRM <> 'not_offered' THEN RAISE; END IF;
  END;
  PERFORM public.begin_table((SELECT v FROM t WHERE k = 'sand'));
  IF NOT (public.get_room((SELECT v FROM t WHERE k = 'sand')) ->> 'begun')::boolean THEN
    RAISE EXCEPTION 'BUG: Begin did not begin';
  END IF;
  RAISE NOTICE 'ok: begin rules';
END;
$$;

-- A table nobody came to closes after 15 minutes, with no run.
SELECT pg_temp.as_user(5);
INSERT INTO t SELECT 'lonely', public.find_table('chain_story');
RESET role;
UPDATE public.rooms SET created_at = now() - interval '20 minutes' WHERE id = (SELECT v FROM t WHERE k = 'lonely');
-- And the Deep Water table ends.
UPDATE public.rooms SET starts_at = now() - interval '20 minutes', ends_at = now() - interval '5 minutes'
WHERE id = (SELECT v FROM t WHERE k = 'dw');
SELECT public.close_rooms();
DO $$
BEGIN
  IF (SELECT finished_at FROM public.rooms WHERE id = (SELECT v FROM t WHERE k = 'lonely')) IS NULL
     OR EXISTS (SELECT 1 FROM public.activity_runs WHERE room_id = (SELECT v FROM t WHERE k = 'lonely')) THEN
    RAISE EXCEPTION 'BUG: lonely table';
  END IF;
  IF (SELECT count(*) FROM public.activity_runs WHERE room_id = (SELECT v FROM t WHERE k = 'dw') AND kind = 'deep_water') <> 2 THEN
    RAISE EXCEPTION 'BUG: deep water runs';
  END IF;
  RAISE NOTICE 'ok: closing';
END;
$$;
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
DO $$
BEGIN
  IF public.keep_in_touch((SELECT v FROM t WHERE k = 'dw'), (SELECT v FROM t WHERE k = 'p2')) <> 'kept' THEN
    RAISE EXCEPTION 'BUG: keep in touch after Deep Water';
  END IF;
  RAISE NOTICE 'ok: keep in touch after a table';
END;
$$;

-- Unscreened room lines give up quickly: held for review after two tries.
RESET role;
INSERT INTO public.room_lines (room_id, user_id, kind, card_seq, body, created_at, screen_attempts)
VALUES ((SELECT v FROM t WHERE k = 'sand'), pg_temp.u(3), 'answer', 99, 'stuck line', now() - interval '1 minute', 2);
SELECT public.rescreen_pending();
DO $$
BEGIN
  IF (SELECT screen_reason FROM public.room_lines WHERE body = 'stuck line') <> 'review' THEN
    RAISE EXCEPTION 'BUG: stuck line not held';
  END IF;
  RAISE NOTICE 'ok: rescreen';
END;
$$;

ROLLBACK;
