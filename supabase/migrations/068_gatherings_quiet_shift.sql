-- Migration 068: gatherings, Quiet Shift and crew (v3, step C3).
--
-- A gathering is a small time-boxed room (up to 6). The first kind is the
-- Quiet Shift: body doubling, 25 or 50 minutes, starting every :00 and :30
-- UTC, or now when a member starts one (opted-in members get woken). Each
-- person sets a private goal; the room only sees a lantern light when it's
-- ticked. No talking.
--
-- At the end, everyone who stayed can tap "Keep in touch" on the others.
-- Mutual taps make crew; one-sided taps are never shown and expire in 7 days.
--
-- People are addressed by member_profiles.public_id, a pseudonymous id that is
-- not their user id. Nothing here touches bottles.

-- ─── who's who ──────────────────────────────────────────────────────────────
ALTER TABLE public.member_profiles
  ADD COLUMN public_id UUID NOT NULL DEFAULT gen_random_uuid() UNIQUE,
  ADD COLUMN wake_me   BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN woken_at  TIMESTAMPTZ;

-- ─── tables ─────────────────────────────────────────────────────────────────
CREATE TABLE public.rooms (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  kind        TEXT NOT NULL CHECK (kind IN ('quiet_shift')),
  length_min  SMALLINT NOT NULL CHECK (length_min IN (25, 50)),
  starts_at   TIMESTAMPTZ NOT NULL,
  ends_at     TIMESTAMPTZ NOT NULL,
  cap         SMALLINT NOT NULL DEFAULT 6,
  -- Set for "start one now" rooms; never leaves the database.
  opened_by   UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  finished_at TIMESTAMPTZ,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX rooms_open_idx ON public.rooms (kind, starts_at) WHERE finished_at IS NULL;

CREATE TABLE public.room_members (
  room_id   UUID NOT NULL REFERENCES public.rooms(id) ON DELETE CASCADE,
  user_id   UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  joined_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  left_at   TIMESTAMPTZ,
  goal      TEXT CHECK (char_length(goal) <= 140), -- private: only its owner reads it
  done_at   TIMESTAMPTZ,
  PRIMARY KEY (room_id, user_id)
);
CREATE INDEX room_members_user_idx ON public.room_members (user_id, joined_at DESC);

-- One row per person per finished gathering. Wave 5 rewards read it.
CREATE TABLE public.activity_runs (
  user_id     UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  room_id     UUID NOT NULL REFERENCES public.rooms(id) ON DELETE CASCADE,
  kind        TEXT NOT NULL,
  goal_done   BOOLEAN NOT NULL,
  finished_at TIMESTAMPTZ NOT NULL,
  PRIMARY KEY (user_id, room_id)
);

CREATE TABLE public.keep_in_touch (
  from_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  to_id      UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  room_id    UUID NOT NULL REFERENCES public.rooms(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (from_id, to_id)
);

CREATE TABLE public.crew (
  a          UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  b          UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (a, b),
  CHECK (a < b)
);
CREATE INDEX crew_b_idx ON public.crew (b);

ALTER TABLE public.rooms         ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.room_members  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.activity_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.keep_in_touch ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.crew          ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.rooms, public.room_members, public.activity_runs, public.keep_in_touch, public.crew
  FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.rooms, public.room_members, public.activity_runs,
  public.keep_in_touch, public.crew TO service_role;

-- ─── helpers ────────────────────────────────────────────────────────────────
-- Every gathering RPC starts here: a live member with a Cabin, not suspended.
CREATE OR REPLACE FUNCTION public.gathering_member()
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := auth.uid();
BEGIN
  IF uid IS NULL OR NOT public.is_keeper(uid) THEN
    RAISE EXCEPTION 'members_only' USING ERRCODE = '42501';
  END IF;
  IF EXISTS (SELECT 1 FROM public.profiles WHERE id = uid AND suspended_at IS NOT NULL) THEN
    RAISE EXCEPTION 'account_suspended' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.member_profiles WHERE user_id = uid) THEN
    PERFORM public.get_my_cabin(); -- a first gathering makes the Cabin too
  END IF;
  RETURN uid;
END;
$$;

-- Joinable until 10 minutes after the start: late is fine.
CREATE OR REPLACE FUNCTION public.room_open(r public.rooms)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SET search_path = public, pg_temp
AS $$
  SELECT now() < r.starts_at + interval '10 minutes' AND r.finished_at IS NULL;
$$;

CREATE OR REPLACE FUNCTION public.room_headcount(p_room UUID)
RETURNS INTEGER
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT count(*)::INT FROM public.room_members WHERE room_id = p_room AND left_at IS NULL;
$$;

-- Stayed to the end: never drifted away before the timer ran out.
CREATE OR REPLACE FUNCTION public.stayed(m public.room_members, r public.rooms)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SET search_path = public, pg_temp
AS $$
  SELECT m.left_at IS NULL OR m.left_at >= r.ends_at;
$$;

-- The next shift: they start every :00 and :30 UTC, so half-hour timezones
-- (India, parts of Australia) also get one on their own hour. This slot's
-- while its doors are still open (10 minutes), else the next.
CREATE OR REPLACE FUNCTION public.next_shift_start()
RETURNS TIMESTAMPTZ
LANGUAGE sql
STABLE
SET search_path = public, pg_temp
AS $$
  WITH s AS (
    SELECT date_trunc('hour', now())
           + make_interval(mins => (floor(extract(minute FROM now()) / 30) * 30)::INT) AS slot)
  SELECT CASE WHEN now() < slot + interval '10 minutes' THEN slot ELSE slot + interval '30 minutes' END FROM s;
$$;

CREATE OR REPLACE FUNCTION public.room_ping(p_room UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  -- A hint only: clients re-read get_room. Never carries who did what.
  PERFORM realtime.send(jsonb_build_object('room', p_room), 'room_changed', 'room:' || p_room::text, TRUE);
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'room_ping(%): %', p_room, SQLERRM;
END;
$$;

-- Members may hear their room's hints, nobody else's.
CREATE OR REPLACE FUNCTION public.hears_room(p_topic TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.room_members m
    WHERE m.user_id = auth.uid() AND p_topic = 'room:' || m.room_id::text);
$$;

DROP POLICY IF EXISTS "members receive their room's broadcasts" ON realtime.messages;
CREATE POLICY "members receive their room's broadcasts" ON realtime.messages
  FOR SELECT TO authenticated
  USING (extension = 'broadcast' AND realtime.topic() LIKE 'room:%' AND public.hears_room(realtime.topic()));

-- Leave whatever room you're in now (one gathering at a time).
CREATE OR REPLACE FUNCTION public.leave_current_rooms(p_uid UUID, p_except UUID DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  r UUID;
BEGIN
  FOR r IN
    UPDATE public.room_members m SET left_at = now()
    FROM public.rooms o
    WHERE m.room_id = o.id AND m.user_id = p_uid AND m.left_at IS NULL
      AND now() < o.ends_at AND o.id IS DISTINCT FROM p_except
    RETURNING o.id
  LOOP
    PERFORM public.room_ping(r);
  END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION public.take_seat(p_uid UUID, p_room UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.leave_current_rooms(p_uid, p_room);
  INSERT INTO public.room_members (room_id, user_id) VALUES (p_room, p_uid)
  ON CONFLICT (room_id, user_id) DO UPDATE SET left_at = NULL; -- came back
  PERFORM public.room_ping(p_room);
END;
$$;

-- ─── the lobby ──────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.get_gatherings()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
BEGIN
  RETURN jsonb_build_object(
    'server_now', now(),
    'next_shift', public.next_shift_start(),
    'wake_me', (SELECT wake_me FROM public.member_profiles WHERE user_id = uid),
    'current', (
      SELECT m.room_id FROM public.room_members m JOIN public.rooms r ON r.id = m.room_id
      WHERE m.user_id = uid AND m.left_at IS NULL AND now() < r.ends_at
      ORDER BY r.starts_at LIMIT 1),
    -- Rooms a member can walk into now. Headcount is presence, not a score.
    'rooms', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', r.id, 'length', r.length_min, 'starts_at', r.starts_at, 'ends_at', r.ends_at,
        'here', public.room_headcount(r.id), 'started_by_member', r.opened_by IS NOT NULL)
        ORDER BY r.starts_at)
      FROM public.rooms r
      WHERE r.kind = 'quiet_shift' AND public.room_open(r)
        AND public.room_headcount(r.id) BETWEEN 1 AND r.cap - 1), '[]'::jsonb));
END;
$$;

-- Take a seat at the next shift: the fullest room of that length with
-- space, or a new one.
CREATE OR REPLACE FUNCTION public.join_next_shift(p_length INT)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid    UUID := public.gathering_member();
  v_at   TIMESTAMPTZ := public.next_shift_start();
  v_room UUID;
BEGIN
  IF p_length NOT IN (25, 50) THEN
    RAISE EXCEPTION 'bad_length' USING ERRCODE = '22023';
  END IF;
  -- Two people taking the last seat at once must not both get it.
  PERFORM pg_advisory_xact_lock(hashtext('quiet_shift:' || v_at || ':' || p_length));
  SELECT r.id INTO v_room FROM public.rooms r
  WHERE r.kind = 'quiet_shift' AND r.length_min = p_length AND r.starts_at = v_at
    AND r.opened_by IS NULL AND public.room_headcount(r.id) < r.cap
  ORDER BY public.room_headcount(r.id) DESC
  LIMIT 1;
  IF v_room IS NULL THEN
    INSERT INTO public.rooms (kind, length_min, starts_at, ends_at)
    VALUES ('quiet_shift', p_length, v_at, v_at + make_interval(mins => p_length))
    RETURNING id INTO v_room;
  END IF;
  PERFORM public.take_seat(uid, v_room);
  RETURN v_room;
END;
$$;

-- Walk into a room from the lobby.
CREATE OR REPLACE FUNCTION public.join_room(p_room UUID)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
  r   public.rooms%ROWTYPE;
BEGIN
  SELECT * INTO r FROM public.rooms WHERE id = p_room FOR UPDATE;
  IF NOT FOUND OR NOT public.room_open(r) THEN
    RAISE EXCEPTION 'room_closed' USING ERRCODE = 'P0002';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.room_members WHERE room_id = p_room AND user_id = uid AND left_at IS NULL)
     AND public.room_headcount(p_room) >= r.cap THEN
    RAISE EXCEPTION 'room_full' USING ERRCODE = '53400';
  END IF;
  PERFORM public.take_seat(uid, p_room);
  RETURN p_room;
END;
$$;

-- Start a shift now (in 2 minutes, so woken members can arrive). Members who
-- asked to be woken get a push, at most once every 3 hours each.
CREATE OR REPLACE FUNCTION public.start_shift_now(p_length INT)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid    UUID := public.gathering_member();
  v_room UUID;
  v_url  TEXT;
  v_key  TEXT;
  v_ids  UUID[];
BEGIN
  IF p_length NOT IN (25, 50) THEN
    RAISE EXCEPTION 'bad_length' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (SELECT 1 FROM public.rooms WHERE opened_by = uid AND created_at > now() - interval '1 hour') THEN
    RAISE EXCEPTION 'rate_limited' USING ERRCODE = '54000';
  END IF;
  INSERT INTO public.rooms (kind, length_min, starts_at, ends_at, opened_by)
  VALUES ('quiet_shift', p_length, now() + interval '2 minutes',
          now() + interval '2 minutes' + make_interval(mins => p_length), uid)
  RETURNING id INTO v_room;
  PERFORM public.take_seat(uid, v_room);

  WITH woken AS (
    UPDATE public.member_profiles p SET woken_at = now()
    WHERE p.wake_me AND p.user_id <> uid
      AND (p.woken_at IS NULL OR p.woken_at < now() - interval '3 hours')
      AND public.is_keeper(p.user_id)
      AND NOT EXISTS (SELECT 1 FROM public.profiles x WHERE x.id = p.user_id AND x.suspended_at IS NOT NULL)
      AND NOT EXISTS (SELECT 1 FROM public.room_members m JOIN public.rooms o ON o.id = m.room_id
                      WHERE m.user_id = p.user_id AND m.left_at IS NULL AND now() < o.ends_at)
    RETURNING p.user_id)
  SELECT array_agg(user_id) INTO v_ids FROM woken;

  IF v_ids IS NOT NULL THEN
    SELECT c.supabase_url, c.service_role_key INTO v_url, v_key FROM public._notify_config() c;
    IF v_url IS NOT NULL AND v_key IS NOT NULL THEN
      PERFORM net.http_post(
        url     := v_url || '/functions/v1/push-gathering',
        headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_key),
        body    := jsonb_build_object('kind', 'quiet_shift', 'room_id', v_room, 'user_ids', to_jsonb(v_ids)));
    END IF;
  END IF;
  RETURN v_room;
END;
$$;

CREATE OR REPLACE FUNCTION public.set_wake_me(p_on BOOLEAN)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
BEGIN
  UPDATE public.member_profiles SET wake_me = COALESCE(p_on, FALSE) WHERE user_id = uid;
  RETURN COALESCE(p_on, FALSE);
END;
$$;

-- ─── in the room ────────────────────────────────────────────────────────────
-- Only people in (or who were in) the room see it. Others' goals never leave.
CREATE OR REPLACE FUNCTION public.get_room(p_room UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := auth.uid();
  r   public.rooms%ROWTYPE;
  me  public.room_members%ROWTYPE;
  ended BOOLEAN;
BEGIN
  SELECT * INTO r FROM public.rooms WHERE id = p_room;
  SELECT * INTO me FROM public.room_members WHERE room_id = p_room AND user_id = uid;
  IF r.id IS NULL OR me.room_id IS NULL THEN
    RAISE EXCEPTION 'not_in_room' USING ERRCODE = '42501';
  END IF;
  ended := now() >= r.ends_at;
  RETURN jsonb_build_object(
    'id', r.id, 'kind', r.kind, 'length', r.length_min,
    'starts_at', r.starts_at, 'ends_at', r.ends_at, 'server_now', now(),
    'me', jsonb_build_object(
      'id', (SELECT public_id FROM public.member_profiles WHERE user_id = uid),
      'goal', me.goal, 'done', me.done_at IS NOT NULL, 'here', me.left_at IS NULL,
      'stayed', public.stayed(me, r)),
    'seats', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', p.public_id, 'alias', p.alias, 'avatar', p.avatar,
        'done', m.done_at IS NOT NULL, 'me', m.user_id = uid,
        -- After the end: only those who stayed are offered, and only your own
        -- taps come back.
        'can_keep', ended AND public.stayed(me, r) AND public.stayed(m, r) AND m.user_id <> uid
                    AND NOT EXISTS (SELECT 1 FROM public.crew c WHERE c.a = LEAST(uid, m.user_id) AND c.b = GREATEST(uid, m.user_id)),
        'kept', EXISTS (SELECT 1 FROM public.keep_in_touch k WHERE k.from_id = uid AND k.to_id = m.user_id),
        'crew', EXISTS (SELECT 1 FROM public.crew c WHERE c.a = LEAST(uid, m.user_id) AND c.b = GREATEST(uid, m.user_id)))
        ORDER BY m.joined_at)
      FROM public.room_members m JOIN public.member_profiles p ON p.user_id = m.user_id
      WHERE m.room_id = p_room AND (CASE WHEN ended THEN public.stayed(m, r) ELSE m.left_at IS NULL END)),
      '[]'::jsonb));
END;
$$;

CREATE OR REPLACE FUNCTION public.set_shift_goal(p_room UUID, p_goal TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
  g   TEXT := NULLIF(btrim(COALESCE(p_goal, '')), '');
BEGIN
  IF char_length(g) > 140 THEN
    RAISE EXCEPTION 'goal_too_long' USING ERRCODE = '22001';
  END IF;
  UPDATE public.room_members m SET goal = g
  FROM public.rooms r
  WHERE m.room_id = p_room AND r.id = p_room AND m.user_id = uid AND m.left_at IS NULL AND now() < r.ends_at;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_in_room' USING ERRCODE = '42501';
  END IF;
END;
$$;

-- Light your lantern (or put it out). Allowed until the end, and a little after.
CREATE OR REPLACE FUNCTION public.tick_shift_goal(p_room UUID, p_done BOOLEAN)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
BEGIN
  UPDATE public.room_members m SET done_at = CASE WHEN p_done THEN now() END
  FROM public.rooms r
  WHERE m.room_id = p_room AND r.id = p_room AND m.user_id = uid AND public.stayed(m, r)
    AND now() >= r.starts_at AND now() < r.ends_at + interval '15 minutes';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_now' USING ERRCODE = '22023';
  END IF;
  PERFORM public.room_ping(p_room);
END;
$$;

-- Drift away: no notice, no penalty. After the end it changes nothing.
CREATE OR REPLACE FUNCTION public.leave_room(p_room UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  UPDATE public.room_members m SET left_at = now()
  FROM public.rooms r
  WHERE m.room_id = p_room AND r.id = p_room AND m.user_id = auth.uid() AND m.left_at IS NULL AND now() < r.ends_at;
  IF FOUND THEN
    PERFORM public.room_ping(p_room);
  END IF;
END;
$$;

-- ─── keep in touch → crew ───────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.crew_cap(p_uid UUID)
RETURNS INTEGER
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT CASE WHEN (SELECT created_at FROM public.member_profiles WHERE user_id = p_uid) > now() - interval '7 days'
              THEN 5 ELSE 30 END;
$$;

CREATE OR REPLACE FUNCTION public.crew_size(p_uid UUID)
RETURNS INTEGER
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT count(*)::INT FROM public.crew WHERE a = p_uid OR b = p_uid;
$$;

-- 'crew' when the other had tapped you too; otherwise 'kept', which says
-- nothing about them. A full crew on either side just leaves the tap waiting.
CREATE OR REPLACE FUNCTION public.keep_in_touch(p_room UUID, p_member UUID)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid   UUID := public.gathering_member();
  r     public.rooms%ROWTYPE;
  me    public.room_members%ROWTYPE;
  them  public.room_members%ROWTYPE;
  other UUID;
BEGIN
  SELECT * INTO r FROM public.rooms WHERE id = p_room;
  SELECT user_id INTO other FROM public.member_profiles WHERE public_id = p_member;
  SELECT * INTO me FROM public.room_members WHERE room_id = p_room AND user_id = uid;
  SELECT * INTO them FROM public.room_members WHERE room_id = p_room AND user_id = other;
  IF r.id IS NULL OR me.room_id IS NULL OR them.room_id IS NULL OR other = uid
     OR now() < r.ends_at OR now() > r.ends_at + interval '7 days'
     OR NOT public.stayed(me, r) OR NOT public.stayed(them, r) THEN
    RAISE EXCEPTION 'not_offered' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.keep_in_touch (from_id, to_id, room_id) VALUES (uid, other, p_room)
  ON CONFLICT (from_id, to_id) DO UPDATE SET room_id = EXCLUDED.room_id, created_at = now();

  IF EXISTS (SELECT 1 FROM public.crew WHERE a = LEAST(uid, other) AND b = GREATEST(uid, other)) THEN
    RETURN 'crew';
  END IF;
  IF EXISTS (SELECT 1 FROM public.keep_in_touch
             WHERE from_id = other AND to_id = uid AND created_at > now() - interval '7 days')
     AND public.crew_size(uid) < public.crew_cap(uid)
     AND public.crew_size(other) < public.crew_cap(other) THEN
    INSERT INTO public.crew (a, b) VALUES (LEAST(uid, other), GREATEST(uid, other)) ON CONFLICT DO NOTHING;
    DELETE FROM public.keep_in_touch WHERE (from_id, to_id) IN ((uid, other), (other, uid));
    BEGIN
      PERFORM realtime.send('{}'::jsonb, 'crew', 'user:' || other::text, TRUE);
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
    RETURN 'crew';
  END IF;
  RETURN 'kept';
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
      SELECT jsonb_agg(jsonb_build_object('id', p.public_id, 'alias', p.alias, 'avatar', p.avatar, 'since', c.created_at)
                       ORDER BY c.created_at)
      FROM public.crew c
      JOIN public.member_profiles p ON p.user_id = CASE WHEN c.a = uid THEN c.b ELSE c.a END
      WHERE c.a = uid OR c.b = uid), '[]'::jsonb));
END;
$$;

-- Silent: the other person is not told.
CREATE OR REPLACE FUNCTION public.remove_crew(p_member UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid   UUID := auth.uid();
  other UUID := (SELECT user_id FROM public.member_profiles WHERE public_id = p_member);
BEGIN
  IF uid IS NULL THEN
    RAISE EXCEPTION 'not_signed_in' USING ERRCODE = '42501';
  END IF;
  DELETE FROM public.crew WHERE a = LEAST(uid, other) AND b = GREATEST(uid, other);
  DELETE FROM public.keep_in_touch WHERE (from_id, to_id) IN ((uid, other), (other, uid));
END;
$$;

-- ─── closing rooms (cron, every 5 minutes) ──────────────────────────────────
CREATE OR REPLACE FUNCTION public.close_rooms()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_n INTEGER := 0;
  r   public.rooms%ROWTYPE;
BEGIN
  FOR r IN SELECT * FROM public.rooms WHERE finished_at IS NULL AND ends_at <= now() FOR UPDATE SKIP LOCKED LOOP
    INSERT INTO public.activity_runs (user_id, room_id, kind, goal_done, finished_at)
    SELECT m.user_id, r.id, r.kind, m.done_at IS NOT NULL, r.ends_at
    FROM public.room_members m WHERE m.room_id = r.id AND public.stayed(m, r)
    ON CONFLICT DO NOTHING;
    UPDATE public.rooms SET finished_at = now() WHERE id = r.id;
    v_n := v_n + 1;
  END LOOP;
  -- Goals are private and only matter during the shift.
  UPDATE public.room_members m SET goal = NULL
  FROM public.rooms o WHERE m.room_id = o.id AND m.goal IS NOT NULL AND o.ends_at < now() - interval '1 day';
  DELETE FROM public.keep_in_touch WHERE created_at < now() - interval '7 days';
  RETURN v_n;
END;
$$;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'close-rooms') THEN
    PERFORM cron.unschedule('close-rooms');
  END IF;
  PERFORM cron.schedule('close-rooms', '*/5 * * * *', 'SELECT public.close_rooms()');
END $$;

-- ─── grants ─────────────────────────────────────────────────────────────────
REVOKE EXECUTE ON FUNCTION
  public.gathering_member(), public.room_open(public.rooms), public.room_headcount(UUID),
  public.stayed(public.room_members, public.rooms), public.next_shift_start(), public.room_ping(UUID),
  public.leave_current_rooms(UUID, UUID), public.take_seat(UUID, UUID), public.crew_cap(UUID),
  public.crew_size(UUID), public.close_rooms(),
  public.get_gatherings(), public.join_next_shift(INT), public.join_room(UUID), public.start_shift_now(INT),
  public.set_wake_me(BOOLEAN), public.get_room(UUID), public.set_shift_goal(UUID, TEXT),
  public.tick_shift_goal(UUID, BOOLEAN), public.leave_room(UUID), public.keep_in_touch(UUID, UUID),
  public.get_crew(), public.remove_crew(UUID), public.hears_room(TEXT)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION
  public.get_gatherings(), public.join_next_shift(INT), public.join_room(UUID), public.start_shift_now(INT),
  public.set_wake_me(BOOLEAN), public.get_room(UUID), public.set_shift_goal(UUID, TEXT),
  public.tick_shift_goal(UUID, BOOLEAN), public.leave_room(UUID), public.keep_in_touch(UUID, UUID),
  public.get_crew(), public.remove_crew(UUID),
  public.hears_room(TEXT) -- the realtime policy runs it as the subscriber
TO authenticated;
