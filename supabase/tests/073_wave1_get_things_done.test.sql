-- Runnable check for migration 073.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/073_wave1_get_things_done.test.sql
-- Runs inside one transaction and rolls back.

BEGIN;

ALTER TABLE public.profiles ALTER COLUMN age_confirmed_at SET DEFAULT now();
INSERT INTO auth.users (id, email, email_confirmed_at)
SELECT ('00000000-0000-4000-8000-00000000073' || n)::uuid, 'wave1-' || n || '@example.invalid', now()
FROM generate_series(0, 3) n;
INSERT INTO public.memberships (user_id, plan, status, access_until)
SELECT ('00000000-0000-4000-8000-00000000073' || n)::uuid, 'yearly', 'active', now() + interval '30 days'
FROM generate_series(1, 3) n;
UPDATE public.rooms SET finished_at = now() WHERE starts_at IS NULL AND finished_at IS NULL;

CREATE TEMP TABLE t (k TEXT PRIMARY KEY, v UUID);
GRANT ALL ON t TO authenticated;
CREATE FUNCTION pg_temp.as_user(n INT) RETURNS VOID LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-00000000073' || n || '","role":"authenticated"}', true);
$$;
CREATE FUNCTION pg_temp.u(n INT) RETURNS UUID LANGUAGE sql AS $$
  SELECT ('00000000-0000-4000-8000-00000000073' || n)::uuid;
$$;

SET LOCAL role authenticated;
DO $$
DECLARE n INT;
BEGIN
  FOR n IN 1..3 LOOP
    PERFORM pg_temp.as_user(n);
    PERFORM public.get_my_cabin();
  END LOOP;
END;
$$;
RESET role;
INSERT INTO public.crew (a, b) VALUES (LEAST(pg_temp.u(1), pg_temp.u(2)), GREATEST(pg_temp.u(1), pg_temp.u(2)));
INSERT INTO t SELECT 'p' || n, public_id FROM public.member_profiles p
JOIN generate_series(1, 3) n ON p.user_id = pg_temp.u(n);
DO $$
BEGIN
  IF has_table_privilege('authenticated', 'public.barometer', 'SELECT')
     OR has_table_privilege('authenticated', 'public.untangles', 'SELECT')
     OR has_table_privilege('authenticated', 'public.routines', 'SELECT')
     OR has_table_privilege('authenticated', 'public.chores', 'SELECT')
     OR NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'remind-routines')
     OR NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'erase-old-untangles') THEN
    RAISE EXCEPTION 'BUG: grants or crons';
  END IF;
  -- 067's checks: right number of keys, wrong names, must be FALSE, not NULL.
  IF public.valid_avatar('{"a":1,"b":2,"c":3,"d":4,"e":5,"f":6,"g":7}') IS DISTINCT FROM FALSE
     OR public.valid_cabin('{"x":1,"y":2}') IS DISTINCT FROM FALSE
     OR NOT public.valid_avatar('{"species":"seal","coat":0,"eyes":"dot","hat":"none","neck":"none","accent":"sky","blush":true}')
     OR NOT public.valid_cabin('{"wood":"teak","blanket":"sky"}') THEN
    RAISE EXCEPTION 'BUG: NULL-safe avatar/cabin checks';
  END IF;
END;
$$;

-- ── Barometer ──
SET LOCAL role authenticated;
SELECT pg_temp.as_user(0);
DO $$
BEGIN
  BEGIN
    PERFORM public.set_barometer('clear');
    RAISE EXCEPTION 'BUG: free user set a barometer';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  b JSONB := public.set_barometer('storm');
BEGIN
  IF b -> 'today' ->> 'weather' <> 'storm' OR (b -> 'today' ->> 'shared')::boolean OR (b ->> 'care')::boolean THEN
    RAISE EXCEPTION 'BUG: barometer %', b;
  END IF;
  BEGIN
    PERFORM public.set_barometer('hail');
    RAISE EXCEPTION 'BUG: bad weather';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
END;
$$;
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF (SELECT c ->> 'weather' FROM jsonb_array_elements(public.get_crew() -> 'crew') c) IS NOT NULL THEN
    RAISE EXCEPTION 'BUG: unshared weather visible to crew';
  END IF;
END;
$$;
RESET role;
INSERT INTO public.barometer (user_id, day, weather) VALUES (pg_temp.u(1), public.user_local_date(pg_temp.u(1)) - 1, 'storm');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
DO $$
BEGIN
  IF NOT (public.get_barometer() ->> 'care')::boolean OR jsonb_array_length(public.get_barometer() -> 'history') <> 2 THEN
    RAISE EXCEPTION 'BUG: two stormy days %', public.get_barometer();
  END IF;
  PERFORM public.set_barometer('fog', TRUE);
END;
$$;
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF (SELECT c ->> 'weather' FROM jsonb_array_elements(public.get_crew() -> 'crew') c) <> 'fog'
     OR public.get_cabin((SELECT v FROM t WHERE k = 'p1')) ->> 'weather' <> 'fog' THEN
    RAISE EXCEPTION 'BUG: shared weather not visible to crew';
  END IF;
  RAISE NOTICE 'ok: barometer';
END;
$$;

-- ── Untangler ──
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  u JSONB;
  i INT;
BEGIN
  IF NOT public.can_untangle() THEN RAISE EXCEPTION 'BUG: can_untangle'; END IF;
  BEGIN
    PERFORM public.save_untangle('write essay', '[]');
    RAISE EXCEPTION 'BUG: empty steps';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  BEGIN
    PERFORM public.save_untangle('write essay', '[1, 2]');
    RAISE EXCEPTION 'BUG: non-string steps';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  u := public.save_untangle('write essay', '["Open the laptop", "Write one sentence"]');
  PERFORM public.tick_untangle((u ->> 'id')::uuid, 0, TRUE);
  IF public.get_untangles() -> 'items' -> 0 -> 'steps' -> 0 ->> 'done' <> 'true' OR (public.get_untangles() ->> 'left')::int <> 9 THEN
    RAISE EXCEPTION 'BUG: untangle tick %', public.get_untangles();
  END IF;
  FOR i IN 1..9 LOOP
    PERFORM public.save_untangle('task ' || i, '["step"]');
  END LOOP;
  IF public.can_untangle() THEN RAISE EXCEPTION 'BUG: 11th untangle allowed'; END IF;
  BEGIN
    PERFORM public.save_untangle('one more', '["step"]');
    RAISE EXCEPTION 'BUG: saved past the cap';
  EXCEPTION WHEN program_limit_exceeded THEN NULL;
  END;
  PERFORM public.delete_untangle((u ->> 'id')::uuid);
  IF jsonb_array_length(public.get_untangles() -> 'items') <> 9 THEN RAISE EXCEPTION 'BUG: delete'; END IF;
END;
$$;
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF jsonb_array_length(public.get_untangles() -> 'items') <> 0 THEN RAISE EXCEPTION 'BUG: untangles leak'; END IF;
END;
$$;
RESET role;
UPDATE public.untangles SET created_at = now() - interval '31 days' WHERE task = 'task 1';
DO $$
BEGIN
  IF public.erase_old_untangles() <> 1 THEN RAISE EXCEPTION 'BUG: 30-day erase'; END IF;
  RAISE NOTICE 'ok: untangler';
END;
$$;

-- ── Tidy Tide ──
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  c JSONB := public.add_chore('Dishes after dinner', 'dishes');
BEGIN
  IF jsonb_array_length(c) <> 1 THEN RAISE EXCEPTION 'BUG: chores'; END IF;
  PERFORM public.remove_chore((c -> 0 ->> 'id')::uuid);
  PERFORM public.add_chore('Desk drawer', 'desk');
END;
$$;
INSERT INTO t SELECT 'tidy', public.find_table('tidy_tide');
SELECT pg_temp.as_user(2);
SELECT public.find_table('tidy_tide');
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  room UUID := (SELECT v FROM t WHERE k = 'tidy');
BEGIN
  PERFORM public.begin_table(room);
  PERFORM public.set_shift_goal(room, 'the drawer with the cables');
  PERFORM public.set_tidy_icon(room, 'desk');
END;
$$;
SELECT pg_temp.as_user(2);
DO $$
DECLARE
  r JSONB := public.get_room((SELECT v FROM t WHERE k = 'tidy'));
BEGIN
  IF (r ->> 'length')::int <> 15 OR NOT (r ->> 'begun')::boolean
     OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'seats') s WHERE s ->> 'icon' = 'desk')
     OR r::text LIKE '%cables%' OR r::text LIKE '%Desk drawer%' THEN
    RAISE EXCEPTION 'BUG: tidy room %', r;
  END IF;
  IF jsonb_array_length(public.get_chores()) <> 0 THEN RAISE EXCEPTION 'BUG: chores leak'; END IF;
  RAISE NOTICE 'ok: tidy tide';
END;
$$;
-- One more: opening again within the hour works, and wakes nobody twice.
SELECT pg_temp.as_user(3);
SELECT public.set_wake_me(TRUE);
SELECT pg_temp.as_user(1);
SELECT public.leave_room((SELECT v FROM t WHERE k = 'tidy'));
RESET role;
UPDATE public.rooms SET finished_at = now() WHERE starts_at IS NULL AND finished_at IS NULL;
UPDATE public.member_profiles SET woken_at = NULL WHERE user_id = pg_temp.u(3);
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
SELECT public.find_table('tidy_tide');
RESET role;
DO $$
BEGIN
  IF (SELECT woken_at FROM public.member_profiles WHERE user_id = pg_temp.u(3)) IS NOT NULL THEN
    RAISE EXCEPTION 'BUG: second opening within the hour woke people';
  END IF;
  RAISE NOTICE 'ok: one more';
END;
$$;

-- ── Anchor Routines ──
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  r JSONB;
  bad JSONB;
BEGIN
  FOREACH bad IN ARRAY ARRAY['[]', '[{"label":"x","minutes":61}]', '[{"label":"","minutes":1}]', '[{"label":"x"}]',
                            (SELECT jsonb_agg(jsonb_build_object('label', 'x', 'minutes', 1)) FROM generate_series(1, 11))::text]::jsonb[] LOOP
    BEGIN
      PERFORM public.save_routine(NULL, 'Morning', bad);
      RAISE EXCEPTION 'BUG: bad routine %', bad;
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
  END LOOP;
  BEGIN
    PERFORM public.save_routine(NULL, 'Morning', '[{"label":"Water","minutes":1}]', 'soon');
    RAISE EXCEPTION 'BUG: bad time';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  r := public.save_routine(NULL, 'Morning', '[{"label":"Water","minutes":1},{"label":"Stretch","minutes":5}]', '07:30');
  PERFORM public.save_routine(NULL, 'Evening', '[{"label":"Teeth","minutes":2}]');
  PERFORM public.save_routine(NULL, 'Work start', '[{"label":"Open the list","minutes":0}]');
  BEGIN
    PERFORM public.save_routine(NULL, 'Fourth', '[{"label":"x","minutes":0}]');
    RAISE EXCEPTION 'BUG: fourth routine';
  EXCEPTION WHEN program_limit_exceeded THEN NULL;
  END;
  r := public.tick_routine((r -> 0 ->> 'id')::uuid, 1, TRUE);
  IF r -> 0 -> 'done' <> '[1]'::jsonb OR r -> 0 ->> 'remind_at' <> '07:30' THEN
    RAISE EXCEPTION 'BUG: routine %', r -> 0;
  END IF;
  r := public.tick_routine((r -> 0 ->> 'id')::uuid, 1, FALSE);
  IF r -> 0 -> 'done' <> '[]'::jsonb THEN RAISE EXCEPTION 'BUG: untick'; END IF;
END;
$$;
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF jsonb_array_length(public.get_routines()) <> 0 THEN RAISE EXCEPTION 'BUG: routines leak'; END IF;
END;
$$;
-- Reminders fire once a day, at the member's own time.
RESET role;
UPDATE public.routines SET remind_at = ((now() AT TIME ZONE 'UTC') - interval '2 minutes')::time, reminded_on = NULL
WHERE user_id = pg_temp.u(1) AND name = 'Morning';
UPDATE public.profiles SET timezone = 'UTC' WHERE id = pg_temp.u(1);
DO $$
BEGIN
  IF public.remind_routines() <> 1 OR public.remind_routines() <> 0 THEN
    RAISE EXCEPTION 'BUG: reminders';
  END IF;
  RAISE NOTICE 'ok: routines';
END;
$$;

ROLLBACK;
