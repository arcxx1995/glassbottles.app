-- Runnable check for migration 076.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/076_wave3a_play_together.test.sql
-- Runs inside one transaction and rolls back.

BEGIN;

ALTER TABLE public.profiles ALTER COLUMN age_confirmed_at SET DEFAULT now();
INSERT INTO auth.users (id, email, email_confirmed_at)
SELECT ('00000000-0000-4000-8000-00000000076' || n)::uuid, 'wave3a-' || n || '@example.invalid', now()
FROM generate_series(1, 6) n;
INSERT INTO public.memberships (user_id, plan, status, access_until)
SELECT ('00000000-0000-4000-8000-00000000076' || n)::uuid, 'yearly', 'active', now() + interval '30 days'
FROM generate_series(1, 6) n;
UPDATE public.rooms SET finished_at = now() WHERE finished_at IS NULL;

CREATE TEMP TABLE t (k TEXT PRIMARY KEY, v UUID);
GRANT ALL ON t TO authenticated;
CREATE FUNCTION pg_temp.as_user(n INT) RETURNS VOID LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-00000000076' || n || '","role":"authenticated"}', true);
$$;
CREATE FUNCTION pg_temp.u(n INT) RETURNS UUID LANGUAGE sql AS $$
  SELECT ('00000000-0000-4000-8000-00000000076' || n)::uuid;
$$;
-- A fixed-offset zone where the local hour is h right now.
CREATE FUNCTION pg_temp.zone_at(h INT) RETURNS TEXT LANGUAGE sql AS $$
  SELECT 'Etc/GMT' || CASE WHEN o > 0 THEN '-' || o WHEN o < 0 THEN '+' || (-o) ELSE '' END
  FROM (SELECT ((h - extract(hour FROM now() AT TIME ZONE 'UTC')::int + 36) % 24) - 12 AS o) x;
$$;
-- Members 1–5 are up in the night; 6 is in the middle of the day.
UPDATE public.profiles
SET timezone = CASE WHEN id = pg_temp.u(6) THEN pg_temp.zone_at(13) ELSE pg_temp.zone_at(1) END,
    timezone_changed_at = now() - interval '2 days'
WHERE id::text LIKE '00000000-0000-4000-8000-00000000076%';

SET LOCAL role authenticated;
DO $$
DECLARE n INT;
BEGIN
  FOR n IN 1..6 LOOP
    PERFORM pg_temp.as_user(n);
    PERFORM public.get_my_cabin();
  END LOOP;
END;
$$;
RESET role;
DO $$
BEGIN
  IF has_table_privilege('authenticated', 'public.blackout_pages', 'SELECT')
     OR has_table_privilege('authenticated', 'public.blackout_poems', 'SELECT')
     OR has_table_privilege('authenticated', 'public.shanty_rows', 'SELECT')
     OR has_table_privilege('authenticated', 'public.constellations', 'SELECT')
     OR has_function_privilege('authenticated', 'public.page_words(integer)', 'EXECUTE')
     OR (SELECT count(*) FROM public.blackout_pages) < 30 THEN
    RAISE EXCEPTION 'BUG: grants or pages';
  END IF;
END;
$$;

-- ── Night Watch ──
SET LOCAL role authenticated;
SELECT pg_temp.as_user(6);
DO $$
BEGIN
  IF (public.get_night_watch() ->> 'open')::boolean THEN RAISE EXCEPTION 'BUG: open at midday'; END IF;
  BEGIN
    PERFORM public.join_night_watch();
    RAISE EXCEPTION 'BUG: joined by day';
  EXCEPTION WHEN invalid_parameter_value THEN
    IF SQLERRM <> 'not_night' THEN RAISE; END IF;
  END;
END;
$$;
SELECT pg_temp.as_user(1);
INSERT INTO t SELECT 'nw', public.join_night_watch();
SELECT public.post_watch_line((SELECT v FROM t WHERE k = 'nw'), 2, NULL);
DO $$
BEGIN
  BEGIN
    PERFORM public.post_watch_line((SELECT v FROM t WHERE k = 'nw'), 3, NULL);
    RAISE EXCEPTION 'BUG: presets not paced';
  EXCEPTION WHEN program_limit_exceeded THEN NULL;
  END;
  BEGIN
    PERFORM public.post_watch_line((SELECT v FROM t WHERE k = 'nw'), 12, NULL);
    RAISE EXCEPTION 'BUG: preset out of range';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  PERFORM public.post_watch_line((SELECT v FROM t WHERE k = 'nw'), NULL, 'Listening to the kettle tick.');
  BEGIN
    PERFORM public.post_watch_line((SELECT v FROM t WHERE k = 'nw'), NULL, 'And another.');
    RAISE EXCEPTION 'BUG: two free lines';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;
END;
$$;
SELECT pg_temp.as_user(2);
DO $$
DECLARE r JSONB;
BEGIN
  IF public.join_night_watch() <> (SELECT v FROM t WHERE k = 'nw') THEN RAISE EXCEPTION 'BUG: second watcher in another room'; END IF;
  r := public.get_room((SELECT v FROM t WHERE k = 'nw'));
  IF jsonb_array_length(r -> 'lines') <> 1 OR (r -> 'lines' -> 0 ->> 'preset')::int <> 2 THEN
    RAISE EXCEPTION 'BUG: should see the preset, not the unscreened line: %', r -> 'lines';
  END IF;
  IF r::text LIKE '%00000000-0000-4000-8000%' THEN RAISE EXCEPTION 'BUG: user id in room'; END IF;
END;
$$;
RESET role;
SELECT public.apply_text_screen('room_lines', (SELECT id FROM public.room_lines WHERE kind = 'watch' AND user_id = pg_temp.u(1)), 'ok');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF jsonb_array_length(public.get_room((SELECT v FROM t WHERE k = 'nw')) -> 'lines') <> 2 THEN RAISE EXCEPTION 'BUG: screened line not shown'; END IF;
END;
$$;
SELECT public.post_watch_line((SELECT v FROM t WHERE k = 'nw'), NULL, 'I do not want to be here anymore.');
RESET role;
SELECT public.apply_text_screen('room_lines', (SELECT id FROM public.room_lines WHERE kind = 'watch' AND user_id = pg_temp.u(2)), 'crisis');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(2);
DO $$
DECLARE l JSONB;
BEGIN
  SELECT x INTO l FROM jsonb_array_elements(public.get_room((SELECT v FROM t WHERE k = 'nw')) -> 'lines') x WHERE (x ->> 'mine')::boolean AND x ->> 'body' IS NOT NULL;
  IF l ->> 'state' <> 'held' OR l ->> 'reason' <> 'crisis' THEN RAISE EXCEPTION 'BUG: crisis line %', l; END IF;
END;
$$;
SELECT pg_temp.as_user(1);
DO $$
BEGIN
  IF jsonb_array_length(public.get_room((SELECT v FROM t WHERE k = 'nw')) -> 'lines') <> 2 THEN RAISE EXCEPTION 'BUG: held line reached others'; END IF;
  RAISE NOTICE 'ok: night watch';
END;
$$;

-- ── Blackout Tide ──
SELECT pg_temp.as_user(1);
INSERT INTO t SELECT 'bt', public.find_table('blackout_tide');
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF public.find_table('blackout_tide') <> (SELECT v FROM t WHERE k = 'bt') THEN RAISE EXCEPTION 'BUG: separate tables'; END IF;
  PERFORM public.begin_table((SELECT v FROM t WHERE k = 'bt'));
  IF public.get_room((SELECT v FROM t WHERE k = 'bt')) -> 'page' ->> 'body' IS NULL THEN RAISE EXCEPTION 'BUG: no page'; END IF;
  BEGIN
    PERFORM public.save_blackout((SELECT v FROM t WHERE k = 'bt'), ARRAY[0, 9999]);
    RAISE EXCEPTION 'BUG: word out of range';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  PERFORM public.save_blackout((SELECT v FROM t WHERE k = 'bt'), ARRAY[3, 1, 1]);
  IF public.get_room((SELECT v FROM t WHERE k = 'bt')) -> 'my_words' <> '[1, 3]'::jsonb THEN RAISE EXCEPTION 'BUG: my words'; END IF;
END;
$$;
SELECT pg_temp.as_user(1);
DO $$
BEGIN
  PERFORM public.save_blackout((SELECT v FROM t WHERE k = 'bt'), ARRAY[0, 2, 4]);
  IF public.get_room((SELECT v FROM t WHERE k = 'bt')) -> 'gallery' <> 'null'::jsonb THEN RAISE EXCEPTION 'BUG: gallery before the end'; END IF;
END;
$$;

-- ── Sea Shanty ──
SELECT pg_temp.as_user(3);
INSERT INTO t SELECT 'ss', public.find_table('sea_shanty');
SELECT pg_temp.as_user(4);
DO $$
BEGIN
  PERFORM public.find_table('sea_shanty');
  PERFORM public.begin_table((SELECT v FROM t WHERE k = 'ss'));
END;
$$;
SELECT pg_temp.as_user(3);
SELECT public.set_shanty_row((SELECT v FROM t WHERE k = 'ss'), 2, 4369);
SELECT pg_temp.as_user(4);
DO $$
DECLARE r JSONB;
BEGIN
  BEGIN
    PERFORM public.set_shanty_row((SELECT v FROM t WHERE k = 'ss'), 2, 1);
    RAISE EXCEPTION 'BUG: two players on one instrument';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;
  BEGIN
    PERFORM public.set_shanty_row((SELECT v FROM t WHERE k = 'ss'), 0, 70000);
    RAISE EXCEPTION 'BUG: steps beyond 16 bits';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  PERFORM public.set_shanty_row((SELECT v FROM t WHERE k = 'ss'), 0, 257);
  r := public.get_room((SELECT v FROM t WHERE k = 'ss'));
  IF jsonb_array_length(r -> 'rows') <> 2 OR (r -> 'rows' -> 1 ->> 'steps')::int <> 4369 THEN RAISE EXCEPTION 'BUG: rows %', r -> 'rows'; END IF;
END;
$$;

-- ── Constellation Night ──
SELECT pg_temp.as_user(5);
INSERT INTO t SELECT 'cn', public.find_table('constellation');
SELECT pg_temp.as_user(6);
SELECT public.find_table('constellation');
DO $$
BEGIN
  BEGIN
    PERFORM public.begin_table((SELECT v FROM t WHERE k = 'cn'));
    RAISE EXCEPTION 'BUG: began with two';
  EXCEPTION WHEN invalid_parameter_value THEN
    IF SQLERRM <> 'not_enough' THEN RAISE; END IF;
  END;
END;
$$;
SELECT pg_temp.as_user(1);
SELECT public.find_table('constellation');
SELECT public.begin_table((SELECT v FROM t WHERE k = 'cn'));
DO $$
BEGIN
  BEGIN
    PERFORM public.save_constellation((SELECT v FROM t WHERE k = 'cn'), ARRAY[1, 40]);
    RAISE EXCEPTION 'BUG: star 40';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  PERFORM public.save_constellation((SELECT v FROM t WHERE k = 'cn'), ARRAY[1, 5, 9]);
  PERFORM public.name_constellation((SELECT v FROM t WHERE k = 'cn'), 'The Kettle', 'It boils once a year, when the sea is cold.');
  BEGIN
    PERFORM public.save_constellation((SELECT v FROM t WHERE k = 'cn'), ARRAY[2, 3]);
    RAISE EXCEPTION 'BUG: redrew after naming';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;
END;
$$;
SELECT pg_temp.as_user(5);
DO $$
DECLARE s JSONB;
BEGIN
  SELECT x INTO s FROM jsonb_array_elements(public.get_room((SELECT v FROM t WHERE k = 'cn')) -> 'shapes') x WHERE NOT (x ->> 'mine')::boolean;
  IF s ->> 'myth' IS NOT NULL OR s -> 'stars' <> '[1, 5, 9]'::jsonb THEN RAISE EXCEPTION 'BUG: unscreened myth shown %', s; END IF;
END;
$$;
RESET role;
SELECT public.apply_text_screen('room_lines', (SELECT id FROM public.room_lines WHERE kind = 'myth' AND user_id = pg_temp.u(1)), 'ok');

-- ── the end: keepsakes ──
UPDATE public.rooms SET starts_at = now() - interval '20 minutes', ends_at = now() - interval '1 minute'
WHERE id IN (SELECT v FROM t WHERE k IN ('bt', 'ss', 'cn'));
SELECT public.close_rooms();
SET LOCAL role authenticated;
SELECT pg_temp.as_user(2);
DO $$
DECLARE ks JSONB := public.get_keepsakes();
BEGIN
  IF jsonb_array_length(public.get_room((SELECT v FROM t WHERE k = 'bt')) -> 'gallery') <> 2 THEN RAISE EXCEPTION 'BUG: gallery after the end'; END IF;
  IF jsonb_array_length(ks -> 'poems') <> 1 OR jsonb_array_length(ks -> 'poems' -> 0 -> 'poems') <> 2 THEN RAISE EXCEPTION 'BUG: poems keepsake %', ks -> 'poems'; END IF;
  IF ks::text LIKE '%00000000-0000-4000-8000%' THEN RAISE EXCEPTION 'BUG: user id in keepsakes'; END IF;
END;
$$;
SELECT pg_temp.as_user(3);
DO $$
BEGIN
  IF jsonb_array_length(public.get_keepsakes() -> 'loops' -> 0 -> 'rows') <> 2 THEN RAISE EXCEPTION 'BUG: loop keepsake'; END IF;
END;
$$;
SELECT pg_temp.as_user(6);
DO $$
DECLARE ks JSONB := public.get_keepsakes();
BEGIN
  IF ks -> 'skies' -> 0 -> 'shapes' -> 0 ->> 'myth' <> E'The Kettle\nIt boils once a year, when the sea is cold.' THEN RAISE EXCEPTION 'BUG: sky keepsake %', ks -> 'skies'; END IF;
  RAISE NOTICE 'ok: blackout, shanty, constellation keepsakes';
END;
$$;

ROLLBACK;
