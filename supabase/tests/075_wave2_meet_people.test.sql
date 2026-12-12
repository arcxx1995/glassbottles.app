-- Runnable check for migration 075.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/075_wave2_meet_people.test.sql
-- Runs inside one transaction and rolls back.

BEGIN;

ALTER TABLE public.profiles ALTER COLUMN age_confirmed_at SET DEFAULT now();
INSERT INTO auth.users (id, email, email_confirmed_at)
SELECT ('00000000-0000-4000-8000-00000000075' || n)::uuid, 'wave2-' || n || '@example.invalid', now()
FROM generate_series(1, 5) n;
INSERT INTO public.memberships (user_id, plan, status, access_until)
SELECT ('00000000-0000-4000-8000-00000000075' || n)::uuid, 'yearly', 'active', now() + interval '30 days'
FROM generate_series(1, 5) n;
UPDATE public.profiles SET timezone = 'UTC', timezone_changed_at = now() - interval '2 days'
WHERE id::text LIKE '00000000-0000-4000-8000-00000000075%';
UPDATE public.rooms SET finished_at = now() WHERE finished_at IS NULL;

CREATE TEMP TABLE t (k TEXT PRIMARY KEY, v UUID);
GRANT ALL ON t TO authenticated;
CREATE FUNCTION pg_temp.as_user(n INT) RETURNS VOID LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-00000000075' || n || '","role":"authenticated"}', true);
$$;
CREATE FUNCTION pg_temp.u(n INT) RETURNS UUID LANGUAGE sql AS $$
  SELECT ('00000000-0000-4000-8000-00000000075' || n)::uuid;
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
-- 1 and 2 are crew; 3, 4, 5 are strangers to them.
INSERT INTO public.crew (a, b) VALUES (LEAST(pg_temp.u(1), pg_temp.u(2)), GREATEST(pg_temp.u(1), pg_temp.u(2)));
INSERT INTO t SELECT 'p' || n, public_id FROM public.member_profiles p JOIN generate_series(1, 5) n ON p.user_id = pg_temp.u(n);
DO $$
BEGIN
  IF has_table_privilege('authenticated', 'public.notices', 'SELECT') OR has_table_privilege('authenticated', 'public.pebbles', 'SELECT')
     OR has_table_privilege('authenticated', 'public.penpal_pairs', 'SELECT')
     OR has_function_privilege('authenticated', 'public.send_digests()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.match_penpals()', 'EXECUTE')
     OR (SELECT count(*) FROM cron.job WHERE jobname IN ('match-penpals', 'send-digests', 'remind-notices')) <> 3 THEN
    RAISE EXCEPTION 'BUG: grants or crons';
  END IF;
END;
$$;

-- ── Untangler: deleting no longer gives a use back ──
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
DO $$
DECLARE u JSONB := public.save_untangle('task', '["step"]');
BEGIN
  PERFORM public.delete_untangle((u ->> 'id')::uuid);
  IF (public.get_untangles() ->> 'left')::int <> 9 THEN RAISE EXCEPTION 'BUG: delete refunded a use'; END IF;
  RAISE NOTICE 'ok: untangle uses';
END;
$$;

-- ── Interests ──
DO $$
BEGIN
  PERFORM public.set_interests(ARRAY['books', 'the_sea', 'tea']);
  BEGIN
    PERFORM public.set_interests(ARRAY['books', 'skydiving']);
    RAISE EXCEPTION 'BUG: unknown tag';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  BEGIN
    PERFORM public.set_interests(ARRAY['books', 'films', 'tv', 'anime', 'tea', 'baking']);
    RAISE EXCEPTION 'BUG: six tags';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  IF jsonb_array_length(public.get_wave2_prefs() -> 'tags') <> 30 THEN RAISE EXCEPTION 'BUG: tag list'; END IF;
END;
$$;
SELECT pg_temp.as_user(3);
SELECT public.set_interests(ARRAY['books', 'the_sea']);
SELECT pg_temp.as_user(4);
SELECT public.set_interests(ARRAY['anime']);
RESET role;
DO $$
BEGIN
  IF public.interest_overlap(pg_temp.u(1), pg_temp.u(3)) <> 2 OR public.interest_overlap(pg_temp.u(1), pg_temp.u(4)) <> 0 THEN
    RAISE EXCEPTION 'BUG: overlap';
  END IF;
  RAISE NOTICE 'ok: interests';
END;
$$;

-- ── Open House ──
SET LOCAL role authenticated;
SELECT pg_temp.as_user(3);
DO $$
BEGIN
  IF public.wander() IS NOT NULL THEN RAISE EXCEPTION 'BUG: wandered into a closed Cabin'; END IF;
  BEGIN
    PERFORM public.leave_pebble((SELECT v FROM t WHERE k = 'p1'), 'shell');
    RAISE EXCEPTION 'BUG: pebble at a closed Cabin';
  EXCEPTION WHEN insufficient_privilege THEN
    IF SQLERRM <> 'not_open' THEN RAISE; END IF;
  END;
END;
$$;
SELECT pg_temp.as_user(1);
SELECT public.set_open_house(TRUE);
SELECT pg_temp.as_user(3);
DO $$
DECLARE w JSONB := public.wander();
BEGIN
  IF w ->> 'id' <> (SELECT v FROM t WHERE k = 'p1')::text OR w ? 'driftwood' OR w ? 'crew_wall' THEN
    RAISE EXCEPTION 'BUG: wander %', w;
  END IF;
  IF NOT public.leave_pebble((SELECT v FROM t WHERE k = 'p1'), 'star') OR public.leave_pebble((SELECT v FROM t WHERE k = 'p1'), 'shell') THEN
    RAISE EXCEPTION 'BUG: one pebble a day';
  END IF;
END;
$$;
-- Crew don't wander into each other's Cabins (they can visit).
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF public.wander() ->> 'id' = (SELECT v FROM t WHERE k = 'p1')::text THEN RAISE EXCEPTION 'BUG: wandered into crew'; END IF;
END;
$$;
SELECT pg_temp.as_user(1);
DO $$
BEGIN
  IF public.my_pebbles() -> 0 ->> 'kind' <> 'star' OR public.my_pebbles()::text LIKE '%00000000-0000-4000-8000%' THEN
    RAISE EXCEPTION 'BUG: pebbles %', public.my_pebbles();
  END IF;
  RAISE NOTICE 'ok: open house';
END;
$$;

-- ── The Deck ──
SELECT pg_temp.as_user(2);
SELECT public.check_in();
SELECT pg_temp.as_user(1);
DO $$
DECLARE d JSONB := public.get_deck();
BEGIN
  IF jsonb_array_length(d -> 'crew') <> 1 OR NOT (d -> 'crew' -> 0 ->> 'online')::boolean OR d::text LIKE '%00000000-0000-4000-8000%' THEN
    RAISE EXCEPTION 'BUG: deck %', d;
  END IF;
  IF NOT public.wave_to((SELECT v FROM t WHERE k = 'p2')) OR public.wave_to((SELECT v FROM t WHERE k = 'p2')) THEN
    RAISE EXCEPTION 'BUG: wave once per 10 minutes';
  END IF;
  BEGIN
    PERFORM public.wave_to((SELECT v FROM t WHERE k = 'p3'));
    RAISE EXCEPTION 'BUG: waved at a stranger';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
SELECT pg_temp.as_user(2);
SELECT public.set_deck_visible(FALSE);
SELECT pg_temp.as_user(1);
DO $$
BEGIN
  IF (public.get_deck() -> 'crew' -> 0 ->> 'online')::boolean THEN RAISE EXCEPTION 'BUG: hidden member online'; END IF;
  RAISE NOTICE 'ok: deck';
END;
$$;
SELECT pg_temp.as_user(2);
SELECT public.set_deck_visible(TRUE);

-- ── Noticeboard: a notice for now ──
SELECT pg_temp.as_user(1);
INSERT INTO t SELECT 'dw', public.find_table('deep_water');
DO $$
DECLARE
  n UUID := public.post_notice('deep_water', NULL, 15, 1);
BEGIN
  INSERT INTO t VALUES ('notice', n);
  BEGIN
    PERFORM public.post_notice('deep_water', NULL, 15, 1);
    RAISE EXCEPTION 'BUG: two now-notices in an hour';
  EXCEPTION WHEN program_limit_exceeded THEN NULL;
  END;
  -- 1 can invite crewmate 2 (free, not Low).
  IF NOT public.invite_crew((SELECT v FROM t WHERE k = 'p2')) THEN RAISE EXCEPTION 'BUG: invite'; END IF;
END;
$$;
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(public.get_notices()) n WHERE n ->> 'id' = (SELECT v FROM t WHERE k = 'notice')::text AND (n ->> 'crew')::boolean) THEN
    RAISE EXCEPTION 'BUG: crew should see the notice at once';
  END IF;
END;
$$;
SELECT pg_temp.as_user(3);
DO $$
BEGIN
  IF jsonb_array_length(public.get_notices()) <> 0 THEN RAISE EXCEPTION 'BUG: stranger saw a fresh notice'; END IF;
END;
$$;
RESET role;
UPDATE public.notices SET created_at = now() - interval '5 minutes' WHERE id = (SELECT v FROM t WHERE k = 'notice');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(4);
SELECT public.set_battery('low');
DO $$
BEGIN
  IF jsonb_array_length(public.get_notices()) <> 0 THEN RAISE EXCEPTION 'BUG: Low battery saw a notice'; END IF;
END;
$$;
SELECT pg_temp.as_user(3);
DO $$
DECLARE
  room UUID;
BEGIN
  IF jsonb_array_length(public.get_notices()) <> 1 THEN RAISE EXCEPTION 'BUG: stranger after 3 minutes'; END IF;
  room := public.take_notice((SELECT v FROM t WHERE k = 'notice'));
  IF room <> (SELECT v FROM t WHERE k = 'dw') OR NOT (public.get_room(room) ->> 'begun')::boolean THEN
    RAISE EXCEPTION 'BUG: taking the notice should seat and begin the table';
  END IF;
  RAISE NOTICE 'ok: notice for now';
END;
$$;

-- ── Noticeboard: a Quiet Shift later today ──
SELECT pg_temp.as_user(2);
DO $$
DECLARE
  at TIMESTAMPTZ := date_trunc('hour', now()) + interval '2 hours';
  n  UUID;
BEGIN
  BEGIN
    PERFORM public.post_notice('quiet_shift', date_trunc('hour', now()) + interval '2 hours 15 minutes', 25, 2);
    RAISE EXCEPTION 'BUG: notice off the half hour';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  BEGIN
    PERFORM public.post_notice('deep_water', at, 25, 2);
    RAISE EXCEPTION 'BUG: later notice for a table';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  n := public.post_notice('quiet_shift', at, 25, 1);
  INSERT INTO t VALUES ('later', n);
END;
$$;
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  room UUID := public.take_notice((SELECT v FROM t WHERE k = 'later'));
  n    JSONB;
BEGIN
  SELECT x INTO n FROM jsonb_array_elements(public.get_notices()) x WHERE x ->> 'id' = (SELECT v FROM t WHERE k = 'later')::text;
  IF NOT (n ->> 'taken')::boolean OR (n ->> 'seats_left')::int <> 0 OR n ->> 'room' <> room::text THEN
    RAISE EXCEPTION 'BUG: later seat %', n;
  END IF;
  -- Holding a seat for later doesn't move you out of the room you're in now.
  IF public.get_gatherings() ->> 'current' <> (SELECT v FROM t WHERE k = 'dw')::text THEN
    RAISE EXCEPTION 'BUG: a later seat pulled 1 out of their table';
  END IF;
END;
$$;
SELECT pg_temp.as_user(5);
DO $$
BEGIN
  BEGIN
    PERFORM public.take_notice((SELECT v FROM t WHERE k = 'later'));
    RAISE EXCEPTION 'BUG: took a full notice';
  EXCEPTION WHEN insufficient_resources THEN NULL;
  END;
  RAISE NOTICE 'ok: notice for later';
END;
$$;
RESET role;
UPDATE public.notices SET starts_at = now() + interval '5 minutes' WHERE id = (SELECT v FROM t WHERE k = 'later');
DO $$
BEGIN
  IF public.remind_notices() <> 1 OR public.remind_notices() <> 0 THEN RAISE EXCEPTION 'BUG: notice reminders'; END IF;
END;
$$;

-- ── Strangers at Sea ──
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
SELECT public.set_penpal_optin(TRUE);
DO $$
BEGIN
  IF NOT (public.get_penpal() ->> 'opted_in')::boolean THEN RAISE EXCEPTION 'BUG: opt in'; END IF;
END;
$$;
RESET role;
-- This Monday's pool, first 1, 2 (crew with 1) and 4 (Low): no pair possible.
INSERT INTO public.penpal_optins (user_id, week)
SELECT pg_temp.u(n), date_trunc('week', now() AT TIME ZONE 'UTC')::date FROM unnest(ARRAY[1, 2, 4]) n;
DO $$
BEGIN
  IF public.match_penpals() <> 0 THEN RAISE EXCEPTION 'BUG: paired crew or someone on Low'; END IF;
END;
$$;
-- Then 2 drops out and 3 joins: 1 and 3 pair.
DELETE FROM public.penpal_optins WHERE user_id = pg_temp.u(2);
INSERT INTO public.penpal_optins (user_id, week) VALUES (pg_temp.u(3), date_trunc('week', now() AT TIME ZONE 'UTC')::date);
DO $$
DECLARE k INT;
BEGIN
  k := public.match_penpals();
  -- Separate statements: the check must see the pair the call just wrote.
  IF k <> 1
     OR NOT EXISTS (SELECT 1 FROM public.penpal_pairs WHERE a = LEAST(pg_temp.u(1), pg_temp.u(3)) AND b = GREATEST(pg_temp.u(1), pg_temp.u(3))) THEN
    RAISE EXCEPTION 'BUG: 1 and 3 should pair';
  END IF;
END;
$$;
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  p JSONB := public.send_penpal_letter('Hello from the lighthouse side.') -> 'pair';
BEGIN
  IF (p ->> 'can_write')::boolean OR (p ->> 'sent')::int <> 1 OR p ->> 'prompt' IS NULL THEN RAISE EXCEPTION 'BUG: pen pal %', p; END IF;
  IF jsonb_array_length(public.get_letters()) <> 1 THEN RAISE EXCEPTION 'BUG: pen pal in crew letters'; END IF;
END;
$$;
RESET role;
UPDATE public.letters SET screen = 'ok', deliver_at = now() - interval '1 minute' WHERE pair_id IS NOT NULL;
SET LOCAL role authenticated;
SELECT pg_temp.as_user(3);
DO $$
DECLARE
  p JSONB := public.get_penpal() -> 'pair';
BEGIN
  IF p -> 'letters' -> 0 ->> 'body' <> 'Hello from the lighthouse side.' OR p::text LIKE '%00000000-0000-4000-8000%' THEN
    RAISE EXCEPTION 'BUG: pen pal read %', p;
  END IF;
  IF jsonb_array_length(public.get_letters()) <> 0 THEN RAISE EXCEPTION 'BUG: pen-pal letter in kept letters'; END IF;
  IF public.keep_penpal() <> 'kept' THEN RAISE EXCEPTION 'BUG: first keep'; END IF;
END;
$$;
SELECT pg_temp.as_user(1);
DO $$
BEGIN
  IF public.keep_penpal() <> 'crew' THEN RAISE EXCEPTION 'BUG: mutual keep'; END IF;
  RAISE NOTICE 'ok: strangers at sea';
END;
$$;

-- ── Digest ──
RESET role;
UPDATE public.member_profiles SET digest_hour = extract(hour FROM now() AT TIME ZONE 'UTC'), digest_sent_on = NULL, digest_sent_at = NULL
WHERE user_id = pg_temp.u(3);
UPDATE public.member_profiles SET digest_hour = NULL WHERE user_id <> pg_temp.u(3);
DO $$
DECLARE l TEXT[];
BEGIN
  -- 3 has an unread pen-pal letter (reading the pairing doesn't mark it read).
  l := public.digest_lines(pg_temp.u(3));
  IF NOT ('Your pen pal wrote back.' = ANY (l)) THEN RAISE EXCEPTION 'BUG: digest lines %', l; END IF;
  IF public.send_digests() <> 1 OR public.send_digests() <> 0 THEN RAISE EXCEPTION 'BUG: digest once a day'; END IF;
  RAISE NOTICE 'ok: digest';
END;
$$;

-- Reporting a pen-pal letter ends the pairing.
INSERT INTO t SELECT 'penletter', id FROM public.letters WHERE pair_id IS NOT NULL LIMIT 1;
SET LOCAL role authenticated;
SELECT pg_temp.as_user(3);
SELECT public.report_letter((SELECT v FROM t WHERE k = 'penletter'), 'other');
RESET role;
DO $$
BEGIN
  IF (SELECT ended_at FROM public.penpal_pairs LIMIT 1) IS NULL THEN RAISE EXCEPTION 'BUG: report kept the pairing'; END IF;
  RAISE NOTICE 'ok: report ends pairing';
END;
$$;

ROLLBACK;
