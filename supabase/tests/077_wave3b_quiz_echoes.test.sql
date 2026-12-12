-- Runnable check for migration 077.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/077_wave3b_quiz_echoes.test.sql
-- Runs inside one transaction and rolls back.

BEGIN;

ALTER TABLE public.profiles ALTER COLUMN age_confirmed_at SET DEFAULT now();
INSERT INTO auth.users (id, email, email_confirmed_at)
SELECT ('00000000-0000-4000-8000-00000000077' || n)::uuid, 'wave3b-' || n || '@example.invalid', now()
FROM generate_series(1, 7) n;
INSERT INTO public.memberships (user_id, plan, status, access_until)
SELECT ('00000000-0000-4000-8000-00000000077' || n)::uuid, 'yearly', 'active', now() + interval '30 days'
FROM generate_series(1, 7) n;
UPDATE public.rooms SET finished_at = now() WHERE finished_at IS NULL;
UPDATE public.echo_chains SET finished_at = now() WHERE finished_at IS NULL;

CREATE TEMP TABLE t (k TEXT PRIMARY KEY, v UUID);
GRANT ALL ON t TO authenticated;
CREATE FUNCTION pg_temp.as_user(n INT) RETURNS VOID LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-00000000077' || n || '","role":"authenticated"}', true);
$$;
CREATE FUNCTION pg_temp.u(n INT) RETURNS UUID LANGUAGE sql AS $$
  SELECT ('00000000-0000-4000-8000-00000000077' || n)::uuid;
$$;
-- A whole-hour zone where it is 19:5x local now, so a slot (20:00) is minutes away.
CREATE FUNCTION pg_temp.zone_at(h INT) RETURNS TEXT LANGUAGE sql AS $$
  SELECT 'Etc/GMT' || CASE WHEN o > 0 THEN '-' || o WHEN o < 0 THEN '+' || (-o) ELSE '' END
  FROM (SELECT ((h - extract(hour FROM now() AT TIME ZONE 'UTC')::int + 36) % 24) - 12 AS o) x;
$$;
UPDATE public.profiles
SET timezone = CASE WHEN id = pg_temp.u(7) THEN pg_temp.zone_at(12) ELSE pg_temp.zone_at(19) END,
    timezone_changed_at = now() - interval '2 days'
WHERE id::text LIKE '00000000-0000-4000-8000-00000000077%';

SET LOCAL role authenticated;
DO $$
DECLARE n INT;
BEGIN
  FOR n IN 1..7 LOOP
    PERFORM pg_temp.as_user(n);
    PERFORM public.get_my_cabin();
  END LOOP;
END;
$$;
RESET role;
DO $$
BEGIN
  IF has_table_privilege('authenticated', 'public.quiz_questions', 'SELECT')
     OR has_table_privilege('authenticated', 'public.echo_turns', 'SELECT')
     OR has_function_privilege('authenticated', 'public.advance_echoes()', 'EXECUTE')
     OR (SELECT count(*) FROM public.quiz_questions WHERE NOT retired) < 400
     OR NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'advance-echoes') THEN
    RAISE EXCEPTION 'BUG: grants, bank or cron';
  END IF;
  -- Slots are 20:00 and 21:00 local.
  IF extract(minute FROM public.quiz_next_slot(pg_temp.u(1)) AT TIME ZONE pg_temp.zone_at(19)) <> 0
     OR extract(hour FROM public.quiz_next_slot(pg_temp.u(1)) AT TIME ZONE pg_temp.zone_at(19)) NOT IN (20, 21) THEN
    RAISE EXCEPTION 'BUG: slot %', public.quiz_next_slot(pg_temp.u(1));
  END IF;
END;
$$;

-- ── Quiz ──
SET LOCAL role authenticated;
SELECT pg_temp.as_user(7);
DO $$
BEGIN
  IF (public.get_quiz() ->> 'open')::boolean THEN RAISE EXCEPTION 'BUG: doors open at midday'; END IF;
  BEGIN
    PERFORM public.join_quiz();
    RAISE EXCEPTION 'BUG: joined early';
  EXCEPTION WHEN invalid_parameter_value THEN
    IF SQLERRM <> 'not_yet' THEN RAISE; END IF;
  END;
END;
$$;
RESET role;
-- The slot maths is checked above; for joining, the next slot is five minutes
-- away (this transaction rolls back, taking the stand-in with it).
CREATE OR REPLACE FUNCTION public.quiz_next_slot(p_uid UUID) RETURNS TIMESTAMPTZ
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$ SELECT now() + interval '5 minutes' $$;
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
INSERT INTO t SELECT 'qz', public.join_quiz();
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF public.join_quiz() <> (SELECT v FROM t WHERE k = 'qz') THEN RAISE EXCEPTION 'BUG: two quiz rooms for one slot'; END IF;
END;
$$;
RESET role;
-- Pin the quiz so question 0 is up.
UPDATE public.rooms SET starts_at = now() - interval '5 seconds', ends_at = now() + interval '325 seconds'
WHERE id = (SELECT v FROM t WHERE k = 'qz');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
DO $$
DECLARE r JSONB;
BEGIN
  r := public.get_room((SELECT v FROM t WHERE k = 'qz'));
  IF (r ->> 'seq')::int <> 0 OR jsonb_array_length(r -> 'questions') <> 1 OR r -> 'questions' -> 0 ->> 'answer' IS NOT NULL THEN
    RAISE EXCEPTION 'BUG: quiz before answers %', r -> 'questions';
  END IF;
  BEGIN
    PERFORM public.pick_quiz((SELECT v FROM t WHERE k = 'qz'), 1, 0);
    RAISE EXCEPTION 'BUG: picked ahead';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  PERFORM public.pick_quiz((SELECT v FROM t WHERE k = 'qz'), 0, 2);
  PERFORM public.react_quiz((SELECT v FROM t WHERE k = 'qz'), 1);
  BEGIN
    PERFORM public.react_quiz((SELECT v FROM t WHERE k = 'qz'), 2);
    RAISE EXCEPTION 'BUG: reactions not paced';
  EXCEPTION WHEN program_limit_exceeded THEN NULL;
  END;
END;
$$;
SELECT pg_temp.as_user(2);
DO $$
DECLARE q JSONB;
BEGIN
  q := public.get_room((SELECT v FROM t WHERE k = 'qz')) -> 'questions' -> 0;
  IF q -> 'picks' -> 0 ->> 'choice' <> '2' OR jsonb_array_length(q -> 'reactions') <> 1 THEN RAISE EXCEPTION 'BUG: live picks %', q; END IF;
  IF q::text LIKE '%00000000-0000-4000-8000%' THEN RAISE EXCEPTION 'BUG: user id in quiz'; END IF;
  PERFORM public.pick_quiz((SELECT v FROM t WHERE k = 'qz'), 0, 1);
END;
$$;
RESET role;
-- Question 0 is over: tie between 2 (first) and 1 → the team answered 2.
UPDATE public.rooms SET starts_at = now() - interval '35 seconds', ends_at = now() + interval '295 seconds'
WHERE id = (SELECT v FROM t WHERE k = 'qz');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
DO $$
DECLARE r JSONB;
BEGIN
  r := public.get_room((SELECT v FROM t WHERE k = 'qz'));
  IF (r -> 'questions' -> 0 ->> 'team')::int <> 2 OR r -> 'questions' -> 0 ->> 'answer' IS NULL OR (r ->> 'seq')::int <> 1 THEN
    RAISE EXCEPTION 'BUG: after question 0 %', r -> 'questions' -> 0;
  END IF;
  IF (r ->> 'score')::int <> (CASE WHEN (r -> 'questions' -> 0 ->> 'answer')::int = 2 THEN 1 ELSE 0 END) THEN
    RAISE EXCEPTION 'BUG: score';
  END IF;
  RAISE NOTICE 'ok: quiz';
END;
$$;

-- ── Echoes ──
DO $$
DECLARE n INT;
BEGIN
  FOR n IN 1..3 LOOP
    PERFORM pg_temp.as_user(n);
    PERFORM public.join_echoes();
  END LOOP;
END;
$$;
SELECT pg_temp.as_user(1);
INSERT INTO t SELECT 'ec', (public.get_echoes() -> 0 ->> 'id')::uuid;
DO $$
BEGIN
  IF (public.get_echoes() -> 0 ->> 'begun')::boolean THEN RAISE EXCEPTION 'BUG: began with three'; END IF;
END;
$$;
SELECT pg_temp.as_user(4);
DO $$
DECLARE e JSONB;
BEGIN
  IF public.join_echoes() <> (SELECT v FROM t WHERE k = 'ec') THEN RAISE EXCEPTION 'BUG: fourth in another chain'; END IF;
  e := public.get_echoes() -> 0;
  IF NOT (e ->> 'begun')::boolean OR e -> 'my_turn' <> 'null'::jsonb THEN RAISE EXCEPTION 'BUG: begin %', e; END IF;
END;
$$;
SELECT pg_temp.as_user(1);
DO $$
DECLARE m JSONB;
BEGIN
  m := public.get_echoes() -> 0 -> 'my_turn';
  IF m ->> 'kind' <> 'draw' OR m -> 'respond_to' ->> 'kind' <> 'prompt' THEN RAISE EXCEPTION 'BUG: first turn %', m; END IF;
  BEGIN
    PERFORM public.submit_echo_drawing((SELECT v FROM t WHERE k = 'ec'), '[{"c": 9, "p": [[0,0],[10,10]]}]');
    RAISE EXCEPTION 'BUG: bad colour accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  BEGIN
    PERFORM public.submit_echo_drawing((SELECT v FROM t WHERE k = 'ec'), '[{"c": 1, "p": [["a",0],[10,10]]}]');
    RAISE EXCEPTION 'BUG: text point accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  PERFORM public.submit_echo_drawing((SELECT v FROM t WHERE k = 'ec'), '[{"c": 1, "p": [[100,100],[900,800],[500,200]]}]');
  IF public.get_echoes() -> 0 -> 'my_turn' ->> 'state' <> 'pending' THEN RAISE EXCEPTION 'BUG: pending'; END IF;
END;
$$;
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  BEGIN
    PERFORM public.submit_echo_line((SELECT v FROM t WHERE k = 'ec'), 'Not my turn yet.');
    RAISE EXCEPTION 'BUG: wrote out of turn';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
END;
$$;
RESET role;
SELECT public.apply_text_screen('echo_turns', (SELECT id FROM public.echo_turns WHERE seq = 0 AND chain_id = (SELECT v FROM t WHERE k = 'ec')), 'ok');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(2);
DO $$
DECLARE m JSONB;
BEGIN
  m := public.get_echoes() -> 0 -> 'my_turn';
  IF m ->> 'kind' <> 'describe' OR m -> 'respond_to' ->> 'kind' <> 'draw' OR m -> 'respond_to' -> 'strokes' IS NULL THEN
    RAISE EXCEPTION 'BUG: second turn %', m;
  END IF;
  PERFORM public.submit_echo_line((SELECT v FROM t WHERE k = 'ec'), 'A gull asleep on a wave.');
END;
$$;
RESET role;
-- Held: player 2 may try again; others still see nothing new.
SELECT public.apply_text_screen('echo_turns', (SELECT id FROM public.echo_turns WHERE seq = 1 AND chain_id = (SELECT v FROM t WHERE k = 'ec')), 'held', 'contact');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF public.get_echoes() -> 0 -> 'my_turn' ->> 'state' <> 'held' THEN RAISE EXCEPTION 'BUG: held state'; END IF;
  PERFORM public.submit_echo_line((SELECT v FROM t WHERE k = 'ec'), 'A gull asleep on a wave, dreaming.');
END;
$$;
SELECT pg_temp.as_user(3);
DO $$
BEGIN
  IF public.get_echoes() -> 0 -> 'my_turn' <> 'null'::jsonb THEN RAISE EXCEPTION 'BUG: 3 has a turn early'; END IF;
END;
$$;
RESET role;
SELECT public.apply_text_screen('echo_turns', (SELECT id FROM public.echo_turns WHERE seq = 1 AND chain_id = (SELECT v FROM t WHERE k = 'ec')), 'ok');
-- Player 3 lets 24 hours pass: skipped; player 4 draws from 2's line.
UPDATE public.echo_turns SET due_at = now() - interval '1 minute' WHERE seq = 2 AND chain_id = (SELECT v FROM t WHERE k = 'ec');
SELECT public.advance_echoes();
SET LOCAL role authenticated;
SELECT pg_temp.as_user(4);
DO $$
DECLARE m JSONB;
BEGIN
  m := public.get_echoes() -> 0 -> 'my_turn';
  IF m ->> 'kind' <> 'draw' OR m -> 'respond_to' ->> 'body' <> 'A gull asleep on a wave, dreaming.' THEN RAISE EXCEPTION 'BUG: after a skip %', m; END IF;
  PERFORM public.submit_echo_drawing((SELECT v FROM t WHERE k = 'ec'), '[{"c": 0, "p": [[1,1],[2,2]]}]');
END;
$$;
RESET role;
SELECT public.apply_text_screen('echo_turns', (SELECT id FROM public.echo_turns WHERE seq = 3 AND chain_id = (SELECT v FROM t WHERE k = 'ec')), 'ok');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(3);
DO $$
DECLARE e JSONB := public.get_echoes() -> 0;
BEGIN
  IF NOT (e ->> 'finished')::boolean OR jsonb_array_length(e -> 'reel' -> 'items') <> 3 THEN RAISE EXCEPTION 'BUG: reel %', e; END IF;
  IF e::text LIKE '%00000000-0000-4000-8000%' THEN RAISE EXCEPTION 'BUG: user id in echoes'; END IF;
  IF jsonb_array_length(public.get_keepsakes() -> 'reels') <> 1 THEN RAISE EXCEPTION 'BUG: reel keepsake'; END IF;
  RAISE NOTICE 'ok: echoes';
END;
$$;

ROLLBACK;
