-- Runnable check for migration 068.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/068_gatherings_quiet_shift.test.sql
-- Runs inside one transaction and rolls back.

BEGIN;

ALTER TABLE public.profiles ALTER COLUMN age_confirmed_at SET DEFAULT now();

-- 680 is free; 681–688 are members.
INSERT INTO auth.users (id, email, email_confirmed_at)
SELECT ('00000000-0000-4000-8000-00000000068' || n)::uuid, 'gather-' || n || '@example.invalid', now()
FROM generate_series(0, 8) n;
INSERT INTO public.memberships (user_id, plan, status, access_until)
SELECT ('00000000-0000-4000-8000-00000000068' || n)::uuid, 'yearly', 'active', now() + interval '30 days'
FROM generate_series(1, 8) n;

CREATE TEMP TABLE t (k TEXT PRIMARY KEY, v UUID);
GRANT ALL ON t TO authenticated;

CREATE FUNCTION pg_temp.as_user(n INT) RETURNS VOID LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-00000000068' || n || '","role":"authenticated"}', true);
$$;

DO $$
BEGIN
  IF has_table_privilege('authenticated', 'public.rooms', 'SELECT')
     OR has_table_privilege('authenticated', 'public.room_members', 'SELECT')
     OR has_table_privilege('authenticated', 'public.keep_in_touch', 'SELECT')
     OR has_table_privilege('authenticated', 'public.crew', 'SELECT')
     OR has_function_privilege('authenticated', 'public.close_rooms()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.take_seat(uuid, uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'BUG: clients can reach gathering tables or internals';
  END IF;
  IF extract(minute FROM public.next_shift_start()) NOT IN (0, 30) OR extract(second FROM public.next_shift_start()) <> 0
     OR public.next_shift_start() < now() - interval '10 minutes' OR public.next_shift_start() > now() + interval '30 minutes' THEN
    RAISE EXCEPTION 'BUG: next shift %', public.next_shift_start();
  END IF;
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'close-rooms') THEN
    RAISE EXCEPTION 'BUG: close-rooms not scheduled';
  END IF;
  RAISE NOTICE 'ok: closed tables, cron';
END;
$$;

SET LOCAL role authenticated;

-- A free user can't gather.
SELECT pg_temp.as_user(0);
DO $$
BEGIN
  BEGIN
    PERFORM public.join_next_shift(25);
    RAISE EXCEPTION 'BUG: free user joined a shift';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RAISE NOTICE 'ok: free user locked out';
END;
$$;

-- Six members fill one 25-minute room; the seventh gets a second room.
DO $$
DECLARE
  n    INT;
  room UUID;
  first_room UUID;
BEGIN
  FOR n IN 1..7 LOOP
    PERFORM pg_temp.as_user(n);
    room := public.join_next_shift(25);
    IF n = 1 THEN first_room := room; END IF;
    IF n <= 6 AND room <> first_room THEN
      RAISE EXCEPTION 'BUG: member % got another room before the first was full', n;
    END IF;
    IF n = 7 AND room = first_room THEN
      RAISE EXCEPTION 'BUG: a seventh seat in a room of six';
    END IF;
  END LOOP;
  INSERT INTO t VALUES ('room', first_room);
  -- The seventh joins a 50 instead: leaves the 25 they were in.
  PERFORM public.join_next_shift(50);
  IF public.get_gatherings() ->> 'current' = room::text THEN
    RAISE EXCEPTION 'BUG: still in the old room after joining another';
  END IF;
  RAISE NOTICE 'ok: rooms of six';
END;
$$;

-- Pin the room's start ahead (in an hour's first 10 minutes the next shift
-- has already begun).
RESET role;
UPDATE public.rooms SET starts_at = now() + interval '30 minutes', ends_at = now() + interval '55 minutes'
WHERE id = (SELECT v FROM t WHERE k = 'room');
SET LOCAL role authenticated;

-- Goals are private; the room sees aliases, never ids or goals.
SELECT pg_temp.as_user(1);
SELECT public.set_shift_goal((SELECT v FROM t WHERE k = 'room'), 'secret essay intro');
SELECT pg_temp.as_user(2);
DO $$
DECLARE
  r JSONB := public.get_room((SELECT v FROM t WHERE k = 'room'));
BEGIN
  IF r::text LIKE '%secret essay%' OR r::text LIKE '%00000000-0000-4000-8000-00000000068%' THEN
    RAISE EXCEPTION 'BUG: room leaks a goal or a user id: %', r;
  END IF;
  IF jsonb_array_length(r -> 'seats') <> 6 OR (r -> 'seats' -> 0 ->> 'alias') IS NULL THEN
    RAISE EXCEPTION 'BUG: seats %', r -> 'seats';
  END IF;
  BEGIN
    PERFORM public.tick_shift_goal((SELECT v FROM t WHERE k = 'room'), TRUE);
    RAISE EXCEPTION 'BUG: ticked before the start';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  RAISE NOTICE 'ok: goals private';
END;
$$;
SELECT pg_temp.as_user(1);
DO $$
BEGIN
  IF public.get_room((SELECT v FROM t WHERE k = 'room')) -> 'me' ->> 'goal' <> 'secret essay intro' THEN
    RAISE EXCEPTION 'BUG: owner lost their goal';
  END IF;
END;
$$;

-- Outsiders can't read the room.
SELECT pg_temp.as_user(8);
DO $$
BEGIN
  BEGIN
    PERFORM public.get_room((SELECT v FROM t WHERE k = 'room'));
    RAISE EXCEPTION 'BUG: outsider read a room';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RAISE NOTICE 'ok: outsiders kept out';
END;
$$;

-- The shift starts; 1 ticks, 6 drifts away mid-shift.
RESET role;
UPDATE public.rooms SET starts_at = now() - interval '20 minutes', ends_at = now() + interval '5 minutes'
WHERE id = (SELECT v FROM t WHERE k = 'room');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
SELECT public.tick_shift_goal((SELECT v FROM t WHERE k = 'room'), TRUE);
SELECT pg_temp.as_user(6);
SELECT public.leave_room((SELECT v FROM t WHERE k = 'room'));
SELECT pg_temp.as_user(2);
DO $$
DECLARE
  r JSONB := public.get_room((SELECT v FROM t WHERE k = 'room'));
BEGIN
  IF jsonb_array_length(r -> 'seats') <> 5 THEN
    RAISE EXCEPTION 'BUG: drifted member still seated';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'seats') s WHERE (s ->> 'done')::boolean) THEN
    RAISE EXCEPTION 'BUG: lantern not lit';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(r -> 'seats') s WHERE (s ->> 'can_keep')::boolean) THEN
    RAISE EXCEPTION 'BUG: Keep in touch offered mid-shift';
  END IF;
  RAISE NOTICE 'ok: lanterns and drifting';
END;
$$;

-- The shift ends.
RESET role;
UPDATE public.rooms SET starts_at = now() - interval '30 minutes', ends_at = now() - interval '5 minutes'
WHERE id = (SELECT v FROM t WHERE k = 'room');
-- now() stands still in a transaction: put 6's drift-away back before the end.
UPDATE public.room_members SET left_at = now() - interval '15 minutes'
WHERE room_id = (SELECT v FROM t WHERE k = 'room') AND left_at IS NOT NULL;
SELECT public.close_rooms();
DO $$
BEGIN
  IF (SELECT count(*) FROM public.activity_runs WHERE room_id = (SELECT v FROM t WHERE k = 'room')) <> 5
     OR NOT (SELECT goal_done FROM public.activity_runs
             WHERE room_id = (SELECT v FROM t WHERE k = 'room') AND user_id = '00000000-0000-4000-8000-000000000681') THEN
    RAISE EXCEPTION 'BUG: activity runs wrong: % runs, members %', (SELECT count(*) FROM public.activity_runs WHERE room_id = (SELECT v FROM t WHERE k = 'room')),
      (SELECT jsonb_agg(jsonb_build_object('u', right(user_id::text, 3), 'left', left_at, 'done', done_at)) FROM public.room_members WHERE room_id = (SELECT v FROM t WHERE k = 'room'));
  END IF;
  INSERT INTO t SELECT 'p' || n, public_id FROM public.member_profiles p
  JOIN generate_series(1, 8) n ON p.user_id = ('00000000-0000-4000-8000-00000000068' || n)::uuid;
  RAISE NOTICE 'ok: runs logged for those who stayed';
END;
$$;
SET LOCAL role authenticated;

-- 1 taps 2: 2 sees nothing of it. 2 taps back: crew.
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  room UUID := (SELECT v FROM t WHERE k = 'room');
BEGIN
  IF public.keep_in_touch(room, (SELECT v FROM t WHERE k = 'p2')) <> 'kept' THEN
    RAISE EXCEPTION 'BUG: first tap';
  END IF;
  BEGIN
    PERFORM public.keep_in_touch(room, (SELECT v FROM t WHERE k = 'p6'));
    RAISE EXCEPTION 'BUG: offered someone who drifted away';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
SELECT pg_temp.as_user(2);
DO $$
DECLARE
  room UUID := (SELECT v FROM t WHERE k = 'room');
  r JSONB := public.get_room(room);
  s JSONB;
BEGIN
  SELECT x INTO s FROM jsonb_array_elements(r -> 'seats') x WHERE x ->> 'id' = (SELECT v FROM t WHERE k = 'p1')::text;
  IF (s ->> 'kept')::boolean OR (s ->> 'crew')::boolean OR NOT (s ->> 'can_keep')::boolean THEN
    RAISE EXCEPTION 'BUG: a one-sided tap shows to its target: %', s;
  END IF;
  IF public.keep_in_touch(room, (SELECT v FROM t WHERE k = 'p1')) <> 'crew' THEN
    RAISE EXCEPTION 'BUG: mutual taps did not make crew';
  END IF;
  IF public.get_crew() -> 'crew' -> 0 ->> 'id' <> (SELECT v FROM t WHERE k = 'p1')::text
     OR (public.get_crew() ->> 'cap')::int <> 5 THEN
    RAISE EXCEPTION 'BUG: crew list %', public.get_crew();
  END IF;
  RAISE NOTICE 'ok: keep in touch makes crew';
END;
$$;

-- Crew is removed silently, from either side.
SELECT pg_temp.as_user(1);
DO $$
BEGIN
  IF jsonb_array_length(public.get_crew() -> 'crew') <> 1 THEN
    RAISE EXCEPTION 'BUG: crew not mutual';
  END IF;
  PERFORM public.remove_crew((SELECT v FROM t WHERE k = 'p2'));
END;
$$;
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF jsonb_array_length(public.get_crew() -> 'crew') <> 0 THEN
    RAISE EXCEPTION 'BUG: removed crew still listed';
  END IF;
  RAISE NOTICE 'ok: crew removed';
END;
$$;

-- A full first-week crew (5) leaves the taps waiting instead.
RESET role;
INSERT INTO auth.users (id, email, email_confirmed_at)
SELECT ('00000000-0000-4000-8000-0000000069' || lpad(n::text, 2, '0'))::uuid, 'gather-x' || n || '@example.invalid', now()
FROM generate_series(1, 5) n;
INSERT INTO public.crew (a, b)
SELECT LEAST('00000000-0000-4000-8000-000000000683'::uuid, u), GREATEST('00000000-0000-4000-8000-000000000683'::uuid, u)
FROM (SELECT ('00000000-0000-4000-8000-0000000069' || lpad(n::text, 2, '0'))::uuid u FROM generate_series(1, 5) n) s;
SET LOCAL role authenticated;
SELECT pg_temp.as_user(4);
SELECT public.keep_in_touch((SELECT v FROM t WHERE k = 'room'), (SELECT v FROM t WHERE k = 'p3'));
SELECT pg_temp.as_user(3);
DO $$
BEGIN
  IF public.keep_in_touch((SELECT v FROM t WHERE k = 'room'), (SELECT v FROM t WHERE k = 'p4')) <> 'kept' THEN
    RAISE EXCEPTION 'BUG: crew past the first-week cap';
  END IF;
  RAISE NOTICE 'ok: crew cap';
END;
$$;

-- Start one now: wakes opted-in members once, not the starter, not anyone busy.
SELECT pg_temp.as_user(5);
SELECT public.set_wake_me(TRUE);
SELECT pg_temp.as_user(8);
SELECT public.set_wake_me(TRUE);
SELECT pg_temp.as_user(7); -- busy in the 50-minute room
SELECT public.set_wake_me(TRUE);
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  room UUID := public.start_shift_now(25);
BEGIN
  IF public.get_gatherings() ->> 'current' <> room::text THEN
    RAISE EXCEPTION 'BUG: starter not seated';
  END IF;
  BEGIN
    PERFORM public.start_shift_now(25);
    RAISE EXCEPTION 'BUG: two starts in an hour';
  EXCEPTION WHEN program_limit_exceeded THEN NULL;
  END;
  INSERT INTO t VALUES ('now', room);
END;
$$;
RESET role;
DO $$
BEGIN
  IF (SELECT array_agg(user_id ORDER BY user_id) FROM public.member_profiles WHERE woken_at IS NOT NULL)
     <> ARRAY['00000000-0000-4000-8000-000000000685'::uuid, '00000000-0000-4000-8000-000000000688'::uuid] THEN
    RAISE EXCEPTION 'BUG: woke %', (SELECT array_agg(user_id) FROM public.member_profiles WHERE woken_at IS NOT NULL);
  END IF;
  RAISE NOTICE 'ok: wake-me';
END;
$$;

-- Realtime: members hear their room, others don't.
SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
DO $$
BEGIN
  IF NOT public.hears_room('room:' || (SELECT v FROM t WHERE k = 'now')) THEN
    RAISE EXCEPTION 'BUG: member cannot hear their room';
  END IF;
END;
$$;
SELECT pg_temp.as_user(8);
DO $$
BEGIN
  IF public.hears_room('room:' || (SELECT v FROM t WHERE k = 'now')) THEN
    RAISE EXCEPTION 'BUG: outsider hears a room';
  END IF;
  -- And the woken member walks in from the lobby.
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(public.get_gatherings() -> 'rooms') x
                 WHERE x ->> 'id' = (SELECT v FROM t WHERE k = 'now')::text AND (x ->> 'started_by_member')::boolean) THEN
    RAISE EXCEPTION 'BUG: started room not in the lobby';
  END IF;
  PERFORM public.join_room((SELECT v FROM t WHERE k = 'now'));
  IF NOT public.hears_room('room:' || (SELECT v FROM t WHERE k = 'now')) THEN
    RAISE EXCEPTION 'BUG: joined member cannot hear';
  END IF;
  RAISE NOTICE 'ok: realtime policy helper and lobby';
END;
$$;

ROLLBACK;
