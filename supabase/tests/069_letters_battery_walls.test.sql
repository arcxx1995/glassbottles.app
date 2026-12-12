-- Runnable check for migration 069.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/069_letters_battery_walls.test.sql
-- Runs inside one transaction and rolls back.

BEGIN;

ALTER TABLE public.profiles ALTER COLUMN age_confirmed_at SET DEFAULT now();

-- 1–5 are members; 5 is nobody's crew.
INSERT INTO auth.users (id, email, email_confirmed_at)
SELECT ('00000000-0000-4000-8000-00000000069' || n)::uuid, 'letters-' || n || '@example.invalid', now()
FROM generate_series(1, 5) n;
INSERT INTO public.memberships (user_id, plan, status, access_until)
SELECT ('00000000-0000-4000-8000-00000000069' || n)::uuid, 'yearly', 'active', now() + interval '30 days'
FROM generate_series(1, 5) n;
UPDATE public.profiles SET timezone = 'Asia/Kolkata', timezone_changed_at = now() - interval '2 days'
WHERE id = '00000000-0000-4000-8000-000000000692';

CREATE TEMP TABLE t (k TEXT PRIMARY KEY, v UUID);
GRANT ALL ON t TO authenticated;
CREATE FUNCTION pg_temp.as_user(n INT) RETURNS VOID LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-00000000069' || n || '","role":"authenticated"}', true);
$$;
CREATE FUNCTION pg_temp.u(n INT) RETURNS UUID LANGUAGE sql AS $$
  SELECT ('00000000-0000-4000-8000-00000000069' || n)::uuid;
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
-- 1 is crew with 2, 3 and 4.
INSERT INTO public.crew (a, b) VALUES
  (pg_temp.u(1), pg_temp.u(2)), (pg_temp.u(1), pg_temp.u(3)), (pg_temp.u(1), pg_temp.u(4));
INSERT INTO t SELECT 'p' || n, public_id FROM public.member_profiles p
JOIN generate_series(1, 5) n ON p.user_id = pg_temp.u(n);

DO $$
BEGIN
  IF has_table_privilege('authenticated', 'public.letters', 'SELECT')
     OR has_table_privilege('authenticated', 'public.driftwood_notes', 'SELECT')
     OR has_table_privilege('authenticated', 'public.crew_wall', 'SELECT')
     OR has_function_privilege('authenticated', 'public.apply_text_screen(text, uuid, text, text)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.end_crew(uuid, uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'BUG: clients reach letter tables or internals';
  END IF;
  RAISE NOTICE 'ok: closed';
END;
$$;

-- Battery: set, then eased back to Half after the next local 6 am.
SET LOCAL role authenticated;
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF public.set_battery('low') <> 'low' OR public.get_my_cabin() ->> 'battery' <> 'low' THEN
    RAISE EXCEPTION 'BUG: battery not set';
  END IF;
END;
$$;
RESET role;
UPDATE public.member_profiles SET battery_set_at = now() - interval '2 days' WHERE user_id = pg_temp.u(2);
DO $$
BEGIN
  IF public.battery_of(pg_temp.u(2)) <> 'half' THEN
    RAISE EXCEPTION 'BUG: stale Low did not ease back to Half';
  END IF;
  UPDATE public.member_profiles SET battery_set_at = now() WHERE user_id = pg_temp.u(2);
  RAISE NOTICE 'ok: battery';
END;
$$;

-- Letters: crew only, screened, an hour in the water, one a day.
SET LOCAL role authenticated;
SELECT pg_temp.as_user(5);
DO $$
BEGIN
  BEGIN
    PERFORM public.send_letter((SELECT v FROM t WHERE k = 'p1'), 'hello stranger');
    RAISE EXCEPTION 'BUG: a non-crew letter was sent';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  th JSONB := public.send_letter((SELECT v FROM t WHERE k = 'p2'), 'Dear heron, the rain kept me company.');
  l  JSONB := th -> 'letters' -> 0;
BEGIN
  IF l ->> 'state' <> 'pending' OR (l ? 'unread') OR (th ->> 'can_write')::boolean THEN
    RAISE EXCEPTION 'BUG: sent letter view %', th;
  END IF;
  BEGIN
    PERFORM public.send_letter((SELECT v FROM t WHERE k = 'p2'), 'again');
    RAISE EXCEPTION 'BUG: two letters in a day';
  EXCEPTION WHEN program_limit_exceeded THEN NULL;
  END;
  BEGIN
    PERFORM public.send_letter((SELECT v FROM t WHERE k = 'p3'), repeat('a', 1001));
    RAISE EXCEPTION 'BUG: a long letter';
  EXCEPTION WHEN string_data_right_truncation THEN NULL;
  END;
  -- Slow: 8 am the reader's time (2 is in Asia/Kolkata), at least an hour away.
  th := public.send_letter((SELECT v FROM t WHERE k = 'p3'), 'slow one', TRUE);
  RAISE NOTICE 'ok: letters sent';
END;
$$;
RESET role;
DO $$
DECLARE
  d TIMESTAMPTZ := public.slow_delivery(pg_temp.u(2));
BEGIN
  IF d < now() + interval '1 hour' OR (extract(hour FROM d AT TIME ZONE 'Asia/Kolkata') <> 8
     AND d <> now() + interval '1 hour') THEN
    RAISE EXCEPTION 'BUG: slow delivery %', d;
  END IF;
  INSERT INTO t SELECT 'l1', id FROM public.letters WHERE from_id = pg_temp.u(1) AND to_id = pg_temp.u(2);
END;
$$;

-- Not screened, or screened but still floating: the reader sees nothing.
SET LOCAL role authenticated;
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF public.letters_unread() <> 0 OR jsonb_array_length(public.get_letter_thread((SELECT v FROM t WHERE k = 'p1')) -> 'letters') <> 0 THEN
    RAISE EXCEPTION 'BUG: an unscreened letter arrived';
  END IF;
END;
$$;
RESET role;
SELECT public.apply_text_screen('letters', (SELECT v FROM t WHERE k = 'l1'), 'ok');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF public.letters_unread() <> 0 THEN
    RAISE EXCEPTION 'BUG: a letter arrived before its hour';
  END IF;
END;
$$;
RESET role;
UPDATE public.letters SET deliver_at = now() - interval '1 minute' WHERE id = (SELECT v FROM t WHERE k = 'l1');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(2);
DO $$
DECLARE
  th JSONB := public.get_letter_thread((SELECT v FROM t WHERE k = 'p1'));
BEGIN
  IF public.letters_unread() <> 1 OR th -> 'letters' -> 0 ->> 'body' <> 'Dear heron, the rain kept me company.'
     OR th::text LIKE '%00000000-0000-4000-8000-000000000691%' THEN
    RAISE EXCEPTION 'BUG: arrived letter %', th;
  END IF;
  PERFORM public.mark_letters_read((SELECT v FROM t WHERE k = 'p1'));
  IF public.letters_unread() <> 0 THEN
    RAISE EXCEPTION 'BUG: still unread';
  END IF;
  RAISE NOTICE 'ok: letters arrive after screen and hour';
END;
$$;
-- The writer never learns it arrived or was read.
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  l JSONB := public.get_letter_thread((SELECT v FROM t WHERE k = 'p2')) -> 'letters' -> 0;
BEGIN
  IF l ->> 'state' <> 'sent' OR (l ? 'unread') OR (l ? 'read') THEN
    RAISE EXCEPTION 'BUG: receipt leaked %', l;
  END IF;
  RAISE NOTICE 'ok: no receipts';
END;
$$;

-- A held letter (crisis) never arrives, shows to its writer, and frees the day.
RESET role;
DO $$
BEGIN
  PERFORM public.apply_text_screen('letters',
    (SELECT id FROM public.letters WHERE from_id = pg_temp.u(1) AND to_id = pg_temp.u(3)), 'crisis');
END;
$$;
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  th JSONB := public.get_letter_thread((SELECT v FROM t WHERE k = 'p3'));
BEGIN
  IF th -> 'letters' -> 0 ->> 'state' <> 'held' OR th -> 'letters' -> 0 ->> 'reason' <> 'crisis'
     OR NOT (th ->> 'can_write')::boolean THEN
    RAISE EXCEPTION 'BUG: held letter view %', th;
  END IF;
  -- And 1 writes to 3 again.
  PERFORM public.send_letter((SELECT v FROM t WHERE k = 'p3'), 'a kinder letter');
  RAISE NOTICE 'ok: held letters';
END;
$$;

-- Crew wall: crew only, at most 8, mine only.
DO $$
BEGIN
  PERFORM public.set_crew_wall(ARRAY[(SELECT v FROM t WHERE k = 'p2'), (SELECT v FROM t WHERE k = 'p3')]);
  IF jsonb_array_length(public.get_my_cabin() -> 'crew_wall') <> 2 THEN
    RAISE EXCEPTION 'BUG: crew wall %', public.get_my_cabin() -> 'crew_wall';
  END IF;
  BEGIN
    PERFORM public.set_crew_wall(ARRAY[(SELECT v FROM t WHERE k = 'p5')]);
    RAISE EXCEPTION 'BUG: a stranger on the crew wall';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RAISE NOTICE 'ok: crew wall';
END;
$$;

-- Driftwood: 2 writes on 1's Cabin; screened before it shows; one a week.
SELECT pg_temp.as_user(2);
DO $$
DECLARE
  c JSONB := public.write_driftwood((SELECT v FROM t WHERE k = 'p1'), 'Thanks for the quiet company.');
BEGIN
  IF jsonb_array_length(c -> 'driftwood') <> 0 OR c -> 'my_note' ->> 'state' <> 'pending' OR (c ->> 'can_write')::boolean THEN
    RAISE EXCEPTION 'BUG: driftwood before screening %', c;
  END IF;
  IF jsonb_array_length(c -> 'crew_wall') <> 2 OR (c -> 'crew_wall' -> 0) ? 'id' THEN
    RAISE EXCEPTION 'BUG: visitor wall %', c -> 'crew_wall';
  END IF;
  BEGIN
    PERFORM public.write_driftwood((SELECT v FROM t WHERE k = 'p1'), 'again');
    RAISE EXCEPTION 'BUG: two notes a week';
  EXCEPTION WHEN program_limit_exceeded THEN NULL;
  END;
END;
$$;
SELECT pg_temp.as_user(5);
DO $$
BEGIN
  BEGIN
    PERFORM public.get_cabin((SELECT v FROM t WHERE k = 'p1'));
    RAISE EXCEPTION 'BUG: a stranger visited a Cabin';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
RESET role;
SELECT public.apply_text_screen('driftwood_notes',
  (SELECT id FROM public.driftwood_notes WHERE author_id = pg_temp.u(2)), 'ok');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  d JSONB := public.get_my_cabin() -> 'driftwood';
BEGIN
  IF jsonb_array_length(d) <> 1 OR d -> 0 ->> 'body' <> 'Thanks for the quiet company.' THEN
    RAISE EXCEPTION 'BUG: owner driftwood %', d;
  END IF;
  PERFORM public.hide_driftwood((d -> 0 ->> 'id')::uuid);
  IF jsonb_array_length(public.get_my_cabin() -> 'driftwood') <> 0 THEN
    RAISE EXCEPTION 'BUG: hidden note still up';
  END IF;
  RAISE NOTICE 'ok: driftwood';
END;
$$;

-- Removing crew: received letters stay, floating ones drop, the wall clears.
SELECT pg_temp.as_user(3);
SELECT public.remove_crew((SELECT v FROM t WHERE k = 'p1'));
RESET role;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.letters WHERE from_id = pg_temp.u(1) AND to_id = pg_temp.u(3)
                 AND body = 'a kinder letter' AND dropped_at IS NOT NULL) THEN
    RAISE EXCEPTION 'BUG: floating letter not dropped';
  END IF;
  IF EXISTS (SELECT 1 FROM public.crew_wall WHERE owner_id = pg_temp.u(1) AND member_id = pg_temp.u(3)) THEN
    RAISE EXCEPTION 'BUG: ex-crew still on the wall';
  END IF;
  RAISE NOTICE 'ok: crew ended';
END;
$$;

-- Reporting a letter: hidden, crew ends, a report waits for an admin.
RESET role;
INSERT INTO public.letters (from_id, to_id, body, deliver_at, screen)
VALUES (pg_temp.u(4), pg_temp.u(1), 'give me your number', now() - interval '1 minute', 'ok');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  l UUID := (public.get_letter_thread((SELECT v FROM t WHERE k = 'p4')) -> 'letters' -> 0 ->> 'id')::uuid;
BEGIN
  IF NOT public.report_letter(l, 'contact') THEN
    RAISE EXCEPTION 'BUG: report refused';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(public.get_crew() -> 'crew') c WHERE c ->> 'id' = (SELECT v FROM t WHERE k = 'p4')::text) THEN
    RAISE EXCEPTION 'BUG: crew kept after a report';
  END IF;
  RAISE NOTICE 'ok: report sent';
END;
$$;
RESET role;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.user_reports WHERE kind = 'letter' AND subject_id = pg_temp.u(4) AND evidence = 'give me your number')
     OR (SELECT hidden_at FROM public.letters WHERE body = 'give me your number') IS NULL THEN
    RAISE EXCEPTION 'BUG: report not filed or letter not hidden';
  END IF;
  RAISE NOTICE 'ok: report filed';
END;
$$;

-- 2 ends the crew and keeps the letter 1 sent.
SET LOCAL role authenticated;
SELECT pg_temp.as_user(2);
SELECT public.remove_crew((SELECT v FROM t WHERE k = 'p1'));
DO $$
DECLARE
  th JSONB := public.get_letter_thread((SELECT v FROM t WHERE k = 'p1'));
BEGIN
  IF jsonb_array_length(th -> 'letters') <> 1 OR (th -> 'member' ->> 'crew')::boolean OR (th ->> 'can_write')::boolean
     OR th -> 'member' ->> 'battery' IS NOT NULL THEN
    RAISE EXCEPTION 'BUG: kept letters after crew ended %', th;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(public.get_letters()) x WHERE NOT (x ->> 'crew')::boolean) THEN
    RAISE EXCEPTION 'BUG: ex-crew thread missing from the list';
  END IF;
  RAISE NOTICE 'ok: received letters kept';
END;
$$;

-- Low battery: not woken.
SELECT pg_temp.as_user(4);
SELECT public.set_wake_me(TRUE);
SELECT public.set_battery('low');
SELECT pg_temp.as_user(3);
SELECT public.set_wake_me(TRUE);
SELECT pg_temp.as_user(5);
SELECT public.start_shift_now(25);
RESET role;
DO $$
BEGIN
  IF (SELECT woken_at FROM public.member_profiles WHERE user_id = pg_temp.u(4)) IS NOT NULL
     OR (SELECT woken_at FROM public.member_profiles WHERE user_id = pg_temp.u(3)) IS NULL THEN
    RAISE EXCEPTION 'BUG: Low battery woken, or Half not';
  END IF;
  RAISE NOTICE 'ok: low battery not woken';
END;
$$;

-- Three harmful letters count as strikes.
DO $$
DECLARE
  i INT;
  l UUID;
BEGIN
  FOR i IN 1..3 LOOP
    INSERT INTO public.letters (from_id, to_id, body, deliver_at) VALUES (pg_temp.u(5), pg_temp.u(1), 'bad ' || i, now())
    RETURNING id INTO l;
    PERFORM public.apply_text_screen('letters', l, 'held', 'harm');
  END LOOP;
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = pg_temp.u(5) AND suspended_at IS NOT NULL)
     AND NOT EXISTS (SELECT 1 FROM public.user_reports WHERE kind = 'strikes' AND subject_id = pg_temp.u(5)) THEN
    RAISE EXCEPTION 'BUG: harmful letters did not count';
  END IF;
  RAISE NOTICE 'ok: strikes';
END;
$$;

ROLLBACK;
