-- Runnable check for migration 071.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/071_chain_story.test.sql
-- Runs inside one transaction and rolls back.

BEGIN;

ALTER TABLE public.profiles ALTER COLUMN age_confirmed_at SET DEFAULT now();
INSERT INTO auth.users (id, email, email_confirmed_at)
SELECT ('00000000-0000-4000-8000-00000000071' || n)::uuid, 'story-' || n || '@example.invalid', now()
FROM generate_series(1, 4) n;
INSERT INTO public.memberships (user_id, plan, status, access_until)
SELECT ('00000000-0000-4000-8000-00000000071' || n)::uuid, 'yearly', 'active', now() + interval '30 days'
FROM generate_series(1, 4) n;
-- No other tables waiting.
UPDATE public.rooms SET finished_at = now() WHERE starts_at IS NULL AND finished_at IS NULL;

CREATE TEMP TABLE t (k TEXT PRIMARY KEY, v UUID);
GRANT ALL ON t TO authenticated;
CREATE FUNCTION pg_temp.as_user(n INT) RETURNS VOID LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-00000000071' || n || '","role":"authenticated"}', true);
$$;

DO $$
BEGIN
  IF (SELECT count(*) FROM public.story_openers) <> 30 OR (SELECT count(*) FROM public.sand_prompts) <> 40 THEN
    RAISE EXCEPTION 'BUG: seeds';
  END IF;
END;
$$;

SET LOCAL role authenticated;
SELECT pg_temp.as_user(1);
INSERT INTO t SELECT 'room', public.find_table('chain_story');
SELECT pg_temp.as_user(2);
SELECT public.find_table('chain_story');
SELECT pg_temp.as_user(3);
DO $$
DECLARE
  room UUID := public.find_table('chain_story');
  r    JSONB;
BEGIN
  IF room <> (SELECT v FROM t WHERE k = 'room') THEN
    RAISE EXCEPTION 'BUG: not matched';
  END IF;
  PERFORM public.begin_table(room);
  r := public.get_room(room);
  IF NOT (r ->> 'begun')::boolean OR r ->> 'prompt' IS NULL OR (r ->> 'turns')::int <> 18 OR (r ->> 'turn')::int <> 0
     OR (r ->> 'length')::int <> 18 THEN
    RAISE EXCEPTION 'BUG: begun story %', r;
  END IF;
  -- 3 isn't first: not their turn.
  BEGIN
    PERFORM public.post_story_line(room, 'out of turn');
    RAISE EXCEPTION 'BUG: wrote out of turn';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  RAISE NOTICE 'ok: begun with a prompt';
END;
$$;

-- A late arrival can't walk into a story that began.
SELECT pg_temp.as_user(4);
DO $$
BEGIN
  BEGIN
    PERFORM public.join_room((SELECT v FROM t WHERE k = 'room'));
    RAISE EXCEPTION 'BUG: joined a begun table through join_room';
  EXCEPTION WHEN no_data_found THEN NULL;
  END;
  RAISE NOTICE 'ok: no late joins';
END;
$$;

-- 1 writes turn 0. The others see it once screened.
SELECT pg_temp.as_user(1);
DO $$
DECLARE
  room UUID := (SELECT v FROM t WHERE k = 'room');
BEGIN
  BEGIN
    PERFORM public.post_story_line(room, repeat('a', 141));
    RAISE EXCEPTION 'BUG: long line';
  EXCEPTION WHEN string_data_right_truncation THEN NULL;
  END;
  PERFORM public.post_story_line(room, 'She opened the jar, and the fog said thank you.');
  BEGIN
    PERFORM public.post_story_line(room, 'again');
    RAISE EXCEPTION 'BUG: two lines in one turn';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;
  IF NOT (public.get_room(room) ->> 'wrote_this_turn')::boolean THEN
    RAISE EXCEPTION 'BUG: wrote_this_turn';
  END IF;
END;
$$;
SELECT pg_temp.as_user(2);
DO $$
BEGIN
  IF public.get_room((SELECT v FROM t WHERE k = 'room'))::text LIKE '%fog said%' THEN
    RAISE EXCEPTION 'BUG: unscreened line shown';
  END IF;
END;
$$;
RESET role;
SELECT public.apply_text_screen('room_lines', (SELECT id FROM public.room_lines WHERE kind = 'story' AND turn = 0
  AND room_id = (SELECT v FROM t WHERE k = 'room')), 'ok');
-- A minute later it's 2's turn.
UPDATE public.rooms SET starts_at = starts_at - interval '61 seconds', ends_at = ends_at - interval '61 seconds'
WHERE id = (SELECT v FROM t WHERE k = 'room');
SET LOCAL role authenticated;
SELECT pg_temp.as_user(2);
DO $$
DECLARE
  room UUID := (SELECT v FROM t WHERE k = 'room');
  r    JSONB := public.get_room(room);
BEGIN
  IF r::text NOT LIKE '%fog said%' OR (r ->> 'turn')::int <> 1 OR r ->> 'writer' <> (r -> 'me' ->> 'id') THEN
    RAISE EXCEPTION 'BUG: turn 1 %', r;
  END IF;
  PERFORM public.post_story_line(room, 'The fog had been waiting a long time for someone to ask.');
  RAISE NOTICE 'ok: turns and screening';
END;
$$;

-- The story ends; it's a keepsake for everyone who stayed.
RESET role;
SELECT public.apply_text_screen('room_lines', (SELECT id FROM public.room_lines WHERE kind = 'story' AND turn = 1
  AND room_id = (SELECT v FROM t WHERE k = 'room')), 'ok');
UPDATE public.rooms SET starts_at = now() - interval '20 minutes', ends_at = now() - interval '1 minute'
WHERE id = (SELECT v FROM t WHERE k = 'room');
SELECT public.close_rooms();
SET LOCAL role authenticated;
SELECT pg_temp.as_user(3);
DO $$
DECLARE
  k JSONB := public.get_keepsakes() -> 'stories' -> 0;
BEGIN
  IF jsonb_array_length(k -> 'lines') <> 2 OR k -> 'lines' -> 1 ->> 'body' NOT LIKE 'The fog had been%' OR k ->> 'prompt' IS NULL THEN
    RAISE EXCEPTION 'BUG: keepsake %', k;
  END IF;
  RAISE NOTICE 'ok: keepsakes';
END;
$$;

ROLLBACK;
