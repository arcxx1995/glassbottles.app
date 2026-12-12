-- Migration 073: Wave 1, get things done (v3).
--
-- Ship's Barometer: a daily mind-weather, private by default; shared with crew
-- only if the member says so. Two stormy days running shows the member a care
-- card (client), never anyone else.
-- Task Untangler: the untangle edge function breaks a task into tiny steps;
-- 10 a day, private, deleted after 30 days.
-- Tidy Tide: a 15-minute chore sprint table (1–6 people). Chores are a private
-- list; the room only sees a category icon.
-- Anchor Routines: up to 3 routines of up to 10 steps, ticked per local day,
-- with an optional reminder push at a set local time.

-- ─── Barometer ──────────────────────────────────────────────────────────────
CREATE TABLE public.barometer (
  user_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  day        DATE NOT NULL,
  weather    TEXT NOT NULL CHECK (weather IN ('clear', 'breezy', 'fog', 'drizzle', 'storm', 'calm')),
  shared     BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, day)
);

-- Today's weather, if its owner shared it with crew.
CREATE OR REPLACE FUNCTION public.shared_weather(p_uid UUID)
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT weather FROM public.barometer WHERE user_id = p_uid AND day = public.user_local_date(p_uid) AND shared;
$$;

CREATE OR REPLACE FUNCTION public.set_barometer(p_weather TEXT, p_share BOOLEAN DEFAULT FALSE)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
BEGIN
  IF p_weather NOT IN ('clear', 'breezy', 'fog', 'drizzle', 'storm', 'calm') THEN
    RAISE EXCEPTION 'bad_weather' USING ERRCODE = '22023';
  END IF;
  INSERT INTO public.barometer (user_id, day, weather, shared)
  VALUES (uid, public.user_local_date(uid), p_weather, COALESCE(p_share, FALSE))
  ON CONFLICT (user_id, day) DO UPDATE SET weather = EXCLUDED.weather, shared = EXCLUDED.shared;
  RETURN public.get_barometer();
END;
$$;

-- Your own: today, the last 30 days, and whether to offer care.
CREATE OR REPLACE FUNCTION public.get_barometer()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid   UUID := auth.uid();
  today DATE;
BEGIN
  IF uid IS NULL THEN
    RAISE EXCEPTION 'not_signed_in' USING ERRCODE = '42501';
  END IF;
  today := public.user_local_date(uid);
  RETURN jsonb_build_object(
    'today', (SELECT jsonb_build_object('weather', weather, 'shared', shared)
              FROM public.barometer WHERE user_id = uid AND day = today),
    'history', COALESCE((SELECT jsonb_agg(jsonb_build_object('day', day, 'weather', weather) ORDER BY day)
                         FROM public.barometer WHERE user_id = uid AND day > today - 30), '[]'::jsonb),
    'care', (SELECT count(*) FROM public.barometer
             WHERE user_id = uid AND day IN (today, today - 1) AND weather = 'storm') = 2);
END;
$$;

-- ─── Task Untangler ─────────────────────────────────────────────────────────
CREATE TABLE public.untangles (
  id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  task       TEXT NOT NULL CHECK (char_length(task) BETWEEN 1 AND 200),
  steps      JSONB NOT NULL, -- [{text, done}]
  created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX untangles_user_idx ON public.untangles (user_id, created_at DESC);

CREATE OR REPLACE FUNCTION public.untangles_today(p_uid UUID)
RETURNS INTEGER
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT count(*)::INT FROM public.untangles
  WHERE user_id = p_uid
    AND (created_at AT TIME ZONE COALESCE((SELECT timezone FROM public.profiles WHERE id = p_uid), 'UTC'))::date
        = public.user_local_date(p_uid);
$$;

-- Asked by the edge function before it calls the model.
CREATE OR REPLACE FUNCTION public.can_untangle()
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
BEGIN
  RETURN public.untangles_today(uid) < 10;
END;
$$;

CREATE OR REPLACE FUNCTION public.save_untangle(p_task TEXT, p_steps JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid  UUID := public.gathering_member();
  task TEXT := btrim(COALESCE(p_task, ''));
  v_row public.untangles%ROWTYPE;
BEGIN
  IF public.untangles_today(uid) >= 10 THEN
    RAISE EXCEPTION 'rate_limited' USING ERRCODE = '54000';
  END IF;
  IF task = '' OR char_length(task) > 200 OR jsonb_typeof(p_steps) <> 'array'
     OR jsonb_array_length(p_steps) NOT BETWEEN 1 AND 8
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_steps) s
                WHERE jsonb_typeof(s) <> 'string' OR char_length(s #>> '{}') NOT BETWEEN 1 AND 120) THEN
    RAISE EXCEPTION 'bad_untangle' USING ERRCODE = '22023';
  END IF;
  INSERT INTO public.untangles (user_id, task, steps)
  VALUES (uid, task, (SELECT jsonb_agg(jsonb_build_object('text', s #>> '{}', 'done', FALSE)) FROM jsonb_array_elements(p_steps) s))
  RETURNING * INTO v_row;
  RETURN jsonb_build_object('id', v_row.id, 'task', v_row.task, 'steps', v_row.steps, 'at', v_row.created_at);
END;
$$;

CREATE OR REPLACE FUNCTION public.get_untangles()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := auth.uid();
BEGIN
  IF uid IS NULL THEN
    RAISE EXCEPTION 'not_signed_in' USING ERRCODE = '42501';
  END IF;
  RETURN jsonb_build_object(
    'left', GREATEST(0, 10 - public.untangles_today(uid)),
    'items', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', id, 'task', task, 'steps', steps, 'at', created_at) ORDER BY created_at DESC)
      FROM public.untangles WHERE user_id = uid), '[]'::jsonb));
END;
$$;

CREATE OR REPLACE FUNCTION public.tick_untangle(p_id UUID, p_step INT, p_done BOOLEAN)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  UPDATE public.untangles
  SET steps = jsonb_set(steps, ARRAY[p_step::text, 'done'], to_jsonb(COALESCE(p_done, FALSE)))
  WHERE id = p_id AND user_id = auth.uid() AND p_step >= 0 AND p_step < jsonb_array_length(steps);
$$;

CREATE OR REPLACE FUNCTION public.delete_untangle(p_id UUID)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  DELETE FROM public.untangles WHERE id = p_id AND user_id = auth.uid();
$$;

-- ─── Tidy Tide ──────────────────────────────────────────────────────────────
ALTER TABLE public.rooms DROP CONSTRAINT IF EXISTS rooms_kind_check;
ALTER TABLE public.rooms ADD CONSTRAINT rooms_kind_check
  CHECK (kind IN ('quiet_shift', 'deep_water', 'chain_story', 'sand_drawing', 'tidy_tide'));
-- What a member is tidying, as a category only: the chore itself stays private.
ALTER TABLE public.room_members ADD COLUMN tidy_icon TEXT
  CHECK (tidy_icon IN ('dishes', 'laundry', 'desk', 'floor', 'bins', 'bed', 'plants', 'other'));

CREATE TABLE public.chores (
  id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  label      TEXT NOT NULL CHECK (char_length(label) BETWEEN 1 AND 60),
  category   TEXT NOT NULL CHECK (category IN ('dishes', 'laundry', 'desk', 'floor', 'bins', 'bed', 'plants', 'other')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX chores_user_idx ON public.chores (user_id);

CREATE OR REPLACE FUNCTION public.get_chores()
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'label', label, 'category', category) ORDER BY created_at), '[]'::jsonb)
  FROM public.chores WHERE user_id = auth.uid();
$$;

CREATE OR REPLACE FUNCTION public.add_chore(p_label TEXT, p_category TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
BEGIN
  IF (SELECT count(*) FROM public.chores WHERE user_id = uid) >= 30 THEN
    RAISE EXCEPTION 'too_many' USING ERRCODE = '54000';
  END IF;
  INSERT INTO public.chores (user_id, label, category) VALUES (uid, btrim(p_label), p_category);
  RETURN public.get_chores();
END;
$$;

CREATE OR REPLACE FUNCTION public.remove_chore(p_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  DELETE FROM public.chores WHERE id = p_id AND user_id = auth.uid();
  RETURN public.get_chores();
END;
$$;

CREATE OR REPLACE FUNCTION public.set_tidy_icon(p_room UUID, p_category TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
BEGIN
  UPDATE public.room_members m SET tidy_icon = p_category
  FROM public.rooms r
  WHERE m.room_id = p_room AND r.id = p_room AND r.kind = 'tidy_tide' AND m.user_id = uid
    AND m.left_at IS NULL AND public.room_live(r);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_now' USING ERRCODE = '22023';
  END IF;
  PERFORM public.room_ping(p_room);
END;
$$;

-- ─── Anchor Routines ────────────────────────────────────────────────────────
CREATE TABLE public.routines (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  name        TEXT NOT NULL CHECK (char_length(name) BETWEEN 1 AND 40),
  steps       JSONB NOT NULL, -- [{label, minutes}]
  remind_at   TIME,           -- the member's local time
  reminded_on DATE,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX routines_user_idx ON public.routines (user_id);
CREATE INDEX routines_remind_idx ON public.routines (remind_at) WHERE remind_at IS NOT NULL;

CREATE TABLE public.routine_days (
  routine_id UUID NOT NULL REFERENCES public.routines(id) ON DELETE CASCADE,
  day        DATE NOT NULL,
  done       SMALLINT[] NOT NULL DEFAULT '{}',
  PRIMARY KEY (routine_id, day)
);

CREATE OR REPLACE FUNCTION public.get_routines()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := auth.uid();
BEGIN
  IF uid IS NULL THEN
    RAISE EXCEPTION 'not_signed_in' USING ERRCODE = '42501';
  END IF;
  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
      'id', r.id, 'name', r.name, 'steps', r.steps, 'remind_at', to_char(r.remind_at, 'HH24:MI'),
      'done', COALESCE((SELECT to_jsonb(d.done) FROM public.routine_days d
                        WHERE d.routine_id = r.id AND d.day = public.user_local_date(uid)), '[]'::jsonb))
      ORDER BY r.created_at)
    FROM public.routines r WHERE r.user_id = uid), '[]'::jsonb);
END;
$$;

-- Create (p_id NULL) or replace a routine. Up to 3, up to 10 steps.
CREATE OR REPLACE FUNCTION public.save_routine(p_id UUID, p_name TEXT, p_steps JSONB, p_remind_at TEXT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid  UUID := public.gathering_member();
  v_name TEXT := btrim(COALESCE(p_name, ''));
  v_at   TIME;
BEGIN
  IF v_name = '' OR char_length(v_name) > 40 OR jsonb_typeof(p_steps) <> 'array'
     OR jsonb_array_length(p_steps) NOT BETWEEN 1 AND 10
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_steps) s
                -- IS DISTINCT FROM: a missing key gives NULL, which <> lets through.
                WHERE jsonb_typeof(s) IS DISTINCT FROM 'object'
                   OR jsonb_typeof(s -> 'label') IS DISTINCT FROM 'string'
                   OR char_length(s ->> 'label') NOT BETWEEN 1 AND 60
                   OR jsonb_typeof(s -> 'minutes') IS DISTINCT FROM 'number'
                   OR (s ->> 'minutes')::numeric NOT IN (SELECT generate_series(0, 60)::numeric)) THEN
    RAISE EXCEPTION 'bad_routine' USING ERRCODE = '22023';
  END IF;
  BEGIN
    v_at := NULLIF(p_remind_at, '')::TIME;
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'bad_routine' USING ERRCODE = '22023';
  END;
  IF p_id IS NULL THEN
    IF (SELECT count(*) FROM public.routines WHERE user_id = uid) >= 3 THEN
      RAISE EXCEPTION 'too_many' USING ERRCODE = '54000';
    END IF;
    INSERT INTO public.routines (user_id, name, steps, remind_at)
    SELECT uid, v_name, jsonb_agg(jsonb_build_object('label', s ->> 'label', 'minutes', (s ->> 'minutes')::int)), v_at
    FROM jsonb_array_elements(p_steps) s;
  ELSE
    UPDATE public.routines
    SET name = v_name,
        steps = (SELECT jsonb_agg(jsonb_build_object('label', s ->> 'label', 'minutes', (s ->> 'minutes')::int))
                 FROM jsonb_array_elements(p_steps) s),
        remind_at = v_at
    WHERE id = p_id AND user_id = uid;
    -- Steps changed: the ticks for today no longer line up.
    DELETE FROM public.routine_days WHERE routine_id = p_id;
  END IF;
  RETURN public.get_routines();
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_routine(p_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  DELETE FROM public.routines WHERE id = p_id AND user_id = auth.uid();
  RETURN public.get_routines();
END;
$$;

CREATE OR REPLACE FUNCTION public.tick_routine(p_id UUID, p_step INT, p_done BOOLEAN)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := auth.uid();
  r   public.routines%ROWTYPE;
  d   DATE;
BEGIN
  SELECT * INTO r FROM public.routines WHERE id = p_id AND user_id = uid;
  IF NOT FOUND OR p_step < 0 OR p_step >= jsonb_array_length(r.steps) THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;
  d := public.user_local_date(uid);
  INSERT INTO public.routine_days (routine_id, day, done) VALUES (p_id, d, '{}') ON CONFLICT DO NOTHING;
  UPDATE public.routine_days
  SET done = CASE WHEN p_done THEN (SELECT array_agg(DISTINCT x ORDER BY x) FROM unnest(done || p_step::smallint) x)
                  ELSE array_remove(done, p_step::smallint) END
  WHERE routine_id = p_id AND day = d;
  RETURN public.get_routines();
END;
$$;

-- Every 5 minutes: routines whose reminder time has come today, once a day.
CREATE OR REPLACE FUNCTION public.remind_routines()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_ids UUID[];
  v_url TEXT;
  v_key TEXT;
BEGIN
  WITH due AS (
    UPDATE public.routines r SET reminded_on = public.user_local_date(r.user_id)
    FROM public.profiles p
    WHERE p.id = r.user_id AND r.remind_at IS NOT NULL
      AND r.reminded_on IS DISTINCT FROM public.user_local_date(r.user_id)
      AND (now() AT TIME ZONE COALESCE(p.timezone, 'UTC'))::time >= r.remind_at
      AND (now() AT TIME ZONE COALESCE(p.timezone, 'UTC'))::time < r.remind_at + interval '15 minutes'
      AND public.is_keeper(r.user_id)
    RETURNING r.user_id)
  SELECT array_agg(DISTINCT user_id) INTO v_ids FROM due;
  IF v_ids IS NOT NULL THEN
    SELECT c.supabase_url, c.service_role_key INTO v_url, v_key FROM public._notify_config() c;
    IF v_url IS NOT NULL AND v_key IS NOT NULL THEN
      PERFORM net.http_post(
        url     := v_url || '/functions/v1/push-gathering',
        headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_key),
        body    := jsonb_build_object('kind', 'routine', 'user_ids', to_jsonb(v_ids)));
    END IF;
  END IF;
  RETURN COALESCE(array_length(v_ids, 1), 0);
END;
$$;

-- Untangles are kept 30 days.
CREATE OR REPLACE FUNCTION public.erase_old_untangles()
RETURNS INTEGER
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  WITH gone AS (DELETE FROM public.untangles WHERE created_at < now() - interval '30 days' RETURNING 1)
  SELECT count(*)::INT FROM gone;
$$;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'remind-routines') THEN
    PERFORM cron.unschedule('remind-routines');
  END IF;
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'erase-old-untangles') THEN
    PERFORM cron.unschedule('erase-old-untangles');
  END IF;
  PERFORM cron.schedule('remind-routines', '*/5 * * * *', 'SELECT public.remind_routines()');
  PERFORM cron.schedule('erase-old-untangles', '41 3 * * *', 'SELECT public.erase_old_untangles()');
END $$;

ALTER TABLE public.barometer    ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.untangles    ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.chores       ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.routines     ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.routine_days ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.barometer, public.untangles, public.chores, public.routines, public.routine_days FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.barometer, public.untangles, public.chores, public.routines,
  public.routine_days TO service_role;

-- ─── redefined: tables learn Tidy Tide; rooms show its icons; crew and Cabin
--     visits show a shared mind-weather ───────────────────────────────────────
CREATE OR REPLACE FUNCTION public.table_spec(p_kind TEXT, OUT cap INT, OUT min INT, OUT length INT)
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
  SELECT c, m, l FROM (VALUES
    ('deep_water', 2, 2, 15),
    ('chain_story', 5, 3, 30),
    ('sand_drawing', 4, 2, 10),
    ('tidy_tide', 6, 1, 15)) v(k, c, m, l)
  WHERE k = p_kind;
$$;

CREATE OR REPLACE FUNCTION public.find_table(p_kind TEXT)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid    UUID := public.gathering_member();
  spec   RECORD;
  v_room UUID;
  v_woke BOOLEAN;
BEGIN
  SELECT * INTO spec FROM public.table_spec(p_kind);
  IF spec.cap IS NULL THEN
    RAISE EXCEPTION 'bad_kind' USING ERRCODE = '22023';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('table:' || p_kind));
  -- Already waiting at one? Stay there.
  SELECT r.id INTO v_room FROM public.rooms r JOIN public.room_members m ON m.room_id = r.id
  WHERE r.kind = p_kind AND r.starts_at IS NULL AND r.finished_at IS NULL
    AND m.user_id = uid AND m.left_at IS NULL;
  IF v_room IS NOT NULL THEN
    RETURN v_room;
  END IF;
  SELECT r.id INTO v_room FROM public.rooms r
  WHERE r.kind = p_kind AND r.starts_at IS NULL AND r.finished_at IS NULL
    AND r.created_at > now() - interval '15 minutes'
    AND public.room_headcount(r.id) BETWEEN 1 AND spec.cap - 1
  ORDER BY r.created_at
  LIMIT 1;
  IF v_room IS NOT NULL THEN
    PERFORM public.take_seat(uid, v_room);
    RETURN v_room;
  END IF;
  -- 073: opening again within the hour is fine ("one more" Tidy Tide); it
  -- just wakes nobody the second time.
  v_woke := NOT EXISTS (SELECT 1 FROM public.rooms WHERE opened_by = uid AND created_at > now() - interval '1 hour');
  INSERT INTO public.rooms (kind, length_min, opened_by) VALUES (p_kind, spec.length, uid) RETURNING id INTO v_room;
  PERFORM public.take_seat(uid, v_room);
  IF v_woke THEN
    PERFORM public.wake_members(p_kind, v_room, uid);
  END IF;
  RETURN v_room;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_room(p_room UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid   UUID := auth.uid();
  r     public.rooms%ROWTYPE;
  me    public.room_members%ROWTYPE;
  ended BOOLEAN;
  spec  RECORD;
  extra JSONB := '{}'::jsonb;
BEGIN
  SELECT * INTO r FROM public.rooms WHERE id = p_room;
  SELECT * INTO me FROM public.room_members WHERE room_id = p_room AND user_id = uid;
  IF r.id IS NULL OR me.room_id IS NULL THEN
    RAISE EXCEPTION 'not_in_room' USING ERRCODE = '42501';
  END IF;
  ended := COALESCE(now() >= r.ends_at, FALSE) OR (r.starts_at IS NULL AND r.finished_at IS NOT NULL);
  SELECT * INTO spec FROM public.table_spec(r.kind);

  IF r.kind = 'deep_water' THEN
    extra := jsonb_build_object(
      'my_turn_to_draw', public.room_live(r) AND r.starts_at IS NOT NULL
                         AND public.deep_water_drawer(p_room) = uid AND public.deep_water_settled(p_room),
      'cards', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'seq', c.seq, 'level', d.level, 'body', d.body, 'mine', c.drawn_by = uid,
          'answers', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
              'mine', l.user_id = uid, 'pass', l.kind = 'pass',
              'body', CASE WHEN l.user_id = uid OR l.screen = 'ok' THEN l.body END,
              'state', CASE WHEN l.screen IS NULL THEN 'pending' ELSE l.screen END,
              'reason', CASE WHEN l.user_id = uid THEN l.screen_reason END) ORDER BY l.created_at)
            FROM public.room_lines l
            WHERE l.room_id = p_room AND l.card_seq = c.seq
              AND (l.user_id = uid OR l.screen = 'ok')), '[]'::jsonb))
          ORDER BY c.seq)
        FROM public.room_cards c JOIN public.deep_water_cards d ON d.id = c.card_id
        WHERE c.room_id = p_room), '[]'::jsonb));
  END IF;

  IF r.kind = 'chain_story' AND r.starts_at IS NOT NULL THEN
    extra := jsonb_build_object(
      'prompt', r.prompt,
      'turn', public.story_turn(p_room),
      'turns', public.story_turns(p_room),
      'writer', (SELECT p.public_id FROM public.room_members m JOIN public.member_profiles p ON p.user_id = m.user_id
                 WHERE m.room_id = p_room AND m.turn_order = public.story_turn(p_room) % public.story_seats(p_room)),
      'wrote_this_turn', EXISTS (SELECT 1 FROM public.room_lines l WHERE l.room_id = p_room
                                 AND l.kind = 'story' AND l.turn = public.story_turn(p_room) AND l.user_id = uid),
      'lines', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'turn', l.turn, 'alias', p.alias, 'mine', l.user_id = uid,
          'body', l.body, 'state', CASE WHEN l.screen IS NULL THEN 'pending' ELSE l.screen END,
          'reason', CASE WHEN l.user_id = uid THEN l.screen_reason END) ORDER BY l.turn)
        FROM public.room_lines l JOIN public.member_profiles p ON p.user_id = l.user_id
        WHERE l.room_id = p_room AND l.kind = 'story' AND (l.user_id = uid OR l.screen = 'ok')), '[]'::jsonb));
  ELSIF r.kind = 'sand_drawing' AND r.starts_at IS NOT NULL THEN
    extra := jsonb_build_object('prompt', r.prompt);
  END IF;

  RETURN jsonb_build_object(
    'id', r.id, 'kind', r.kind, 'length', r.length_min,
    'starts_at', r.starts_at, 'ends_at', r.ends_at, 'server_now', now(),
    'begun', r.starts_at IS NOT NULL, 'closed', r.starts_at IS NULL AND r.finished_at IS NOT NULL,
    'cap', COALESCE(spec.cap, r.cap), 'min', COALESCE(spec.min, 1),
    'me', jsonb_build_object(
      'id', (SELECT public_id FROM public.member_profiles WHERE user_id = uid),
      'goal', me.goal, 'done', me.done_at IS NOT NULL, 'here', me.left_at IS NULL,
      'stayed', r.starts_at IS NOT NULL AND public.stayed(me, r)),
    'seats', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', p.public_id, 'alias', p.alias, 'avatar', p.avatar,
        'done', m.done_at IS NOT NULL, 'me', m.user_id = uid,
        'icon', m.tidy_icon,
        'can_keep', ended AND r.starts_at IS NOT NULL AND public.stayed(me, r) AND public.stayed(m, r) AND m.user_id <> uid
                    AND NOT public.is_crew(uid, m.user_id),
        'kept', EXISTS (SELECT 1 FROM public.keep_in_touch k WHERE k.from_id = uid AND k.to_id = m.user_id),
        'crew', public.is_crew(uid, m.user_id))
        ORDER BY m.joined_at)
      FROM public.room_members m JOIN public.member_profiles p ON p.user_id = m.user_id
      WHERE m.room_id = p_room
        AND (CASE WHEN ended AND r.starts_at IS NOT NULL THEN public.stayed(m, r) ELSE m.left_at IS NULL END)),
      '[]'::jsonb)) || extra;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_crew()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := auth.uid();
BEGIN
  IF uid IS NULL THEN
    RAISE EXCEPTION 'not_signed_in' USING ERRCODE = '42501';
  END IF;
  RETURN jsonb_build_object(
    'cap', public.crew_cap(uid),
    'crew', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', p.public_id, 'alias', p.alias, 'avatar', p.avatar, 'since', c.created_at,
        'battery', public.battery_of(p.user_id),
        'weather', public.shared_weather(p.user_id),
        'on_wall', EXISTS (SELECT 1 FROM public.crew_wall w WHERE w.owner_id = uid AND w.member_id = p.user_id))
        ORDER BY c.created_at)
      FROM public.crew c
      JOIN public.member_profiles p ON p.user_id = CASE WHEN c.a = uid THEN c.b ELSE c.a END
      WHERE c.a = uid OR c.b = uid), '[]'::jsonb));
END;
$$;

CREATE OR REPLACE FUNCTION public.get_cabin(p_member UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid   UUID := auth.uid();
  owner UUID := public.member_uid(p_member);
BEGIN
  IF uid IS NULL OR owner IS NULL OR NOT public.is_crew(uid, owner) THEN
    RAISE EXCEPTION 'crew_only' USING ERRCODE = '42501';
  END IF;
  RETURN (
    SELECT jsonb_build_object(
      'id', m.public_id, 'alias', m.alias, 'avatar', m.avatar, 'cabin', m.cabin,
      'battery', public.battery_of(owner),
      'weather', public.shared_weather(owner),
      'note', (SELECT n.body FROM public.cabin_notes n
               WHERE n.owner_id = owner AND n.superseded_at IS NULL AND n.screen = 'ok'
               ORDER BY n.created_at DESC LIMIT 1),
      'crew_wall', public.crew_wall_view(owner, FALSE),
      'driftwood', public.driftwood_view(owner, uid),
      -- Your own latest note here, so you see if it's waiting or held.
      'my_note', (SELECT jsonb_build_object('body', d.body, 'state', COALESCE(d.screen, 'pending'), 'reason', d.screen_reason)
                  FROM public.driftwood_notes d WHERE d.owner_id = owner AND d.author_id = uid
                  ORDER BY d.created_at DESC LIMIT 1),
      'can_write', NOT EXISTS (SELECT 1 FROM public.driftwood_notes d
                               WHERE d.owner_id = owner AND d.author_id = uid AND d.screen IS DISTINCT FROM 'held'
                                 AND d.created_at > now() - interval '7 days'))
    FROM public.member_profiles m WHERE m.user_id = owner);
END;
$$;

-- ─── 067's checks, NULL-safe ───────────────────────────────────────────────
-- A JSON object with the right number of keys but the wrong names made these
-- NULL, and `IF NOT NULL` doesn't raise: junk could be saved. Now it is FALSE.
CREATE OR REPLACE FUNCTION public.valid_avatar(p JSONB)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(jsonb_typeof(p) = 'object'
    AND (SELECT count(*) FROM jsonb_object_keys(p)) = 7
    AND p ->> 'species' = ANY (ARRAY['otter', 'seal', 'heron', 'puffin', 'crab', 'octopus', 'turtle', 'walrus'])
    AND jsonb_typeof(p -> 'coat') = 'number' AND (p ->> 'coat') IN ('0', '1', '2', '3')
    AND p ->> 'eyes' = ANY (ARRAY['dot', 'shine', 'sleepy', 'happy'])
    AND p ->> 'hat' = ANY (ARRAY['none', 'beanie', 'souwester', 'captain', 'bucket', 'beret', 'shells'])
    AND p ->> 'neck' = ANY (ARRAY['none', 'scarf', 'bandana', 'bowtie', 'collar', 'necklace'])
    AND p ->> 'accent' = ANY (ARRAY['seafoam', 'coral', 'butter', 'lilac', 'sky', 'rose', 'sage', 'rust'])
    AND jsonb_typeof(p -> 'blush') = 'boolean', FALSE);
$$;

CREATE OR REPLACE FUNCTION public.valid_cabin(p JSONB)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(jsonb_typeof(p) = 'object'
    AND (SELECT count(*) FROM jsonb_object_keys(p)) = 2
    AND p ->> 'wood' = 'teak'
    AND p ->> 'blanket' = ANY (ARRAY['seafoam', 'coral', 'butter', 'lilac', 'sky', 'rose', 'sage', 'rust']), FALSE);
$$;

-- ─── grants ─────────────────────────────────────────────────────────────────
REVOKE EXECUTE ON FUNCTION
  public.shared_weather(UUID), public.untangles_today(UUID), public.remind_routines(), public.erase_old_untangles(),
  public.set_barometer(TEXT, BOOLEAN), public.get_barometer(), public.can_untangle(), public.save_untangle(TEXT, JSONB),
  public.get_untangles(), public.tick_untangle(UUID, INT, BOOLEAN), public.delete_untangle(UUID),
  public.get_chores(), public.add_chore(TEXT, TEXT), public.remove_chore(UUID), public.set_tidy_icon(UUID, TEXT),
  public.get_routines(), public.save_routine(UUID, TEXT, JSONB, TEXT), public.delete_routine(UUID),
  public.tick_routine(UUID, INT, BOOLEAN)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION
  public.set_barometer(TEXT, BOOLEAN), public.get_barometer(), public.can_untangle(), public.save_untangle(TEXT, JSONB),
  public.get_untangles(), public.tick_untangle(UUID, INT, BOOLEAN), public.delete_untangle(UUID),
  public.get_chores(), public.add_chore(TEXT, TEXT), public.remove_chore(UUID), public.set_tidy_icon(UUID, TEXT),
  public.get_routines(), public.save_routine(UUID, TEXT, JSONB, TEXT), public.delete_routine(UUID),
  public.tick_routine(UUID, INT, BOOLEAN)
TO authenticated;
