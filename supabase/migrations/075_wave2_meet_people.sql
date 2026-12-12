-- Migration 075: Wave 2, meet people (v3).
--
-- Interest Islands: up to 5 tags from a fixed list; they only bias matching
--   and ordering, never shown on a Cabin.
-- Noticeboard: structured invitations (activity, now or a :00/:30 slot in the
--   next 12 hours, 1–5 seats), no free text. Crew see a notice first; others
--   (not on Low battery) after a short while.
-- Strangers at Sea: weekly opt-in pen pals, matched on Mondays by shared
--   interests; 3 letters each over two weeks; mutual Keep in touch → crew.
-- Open House: an opt-in Cabin strangers can wander into and leave one preset
--   pebble a day; the owner sees pebbles, never who.
-- The Deck: crew seen in the last 2 minutes (a quiet check-in while the app is
--   open), their shared weather and what they're doing; wave, or invite.
-- Daily digest: one gentle notice at the member's chosen hour (default 18:00),
--   push then email, per-type toggles.
-- Fix: the Untangler's daily cap counts uses, so deleting no longer refunds.

-- ─── Untangler: count uses, not rows ────────────────────────────────────────
CREATE TABLE public.untangle_uses (
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  day     DATE NOT NULL,
  n       SMALLINT NOT NULL DEFAULT 0,
  PRIMARY KEY (user_id, day)
);
-- Today's untangles so far count as used.
INSERT INTO public.untangle_uses (user_id, day, n)
SELECT user_id, public.user_local_date(user_id), count(*)
FROM public.untangles
WHERE (created_at AT TIME ZONE COALESCE((SELECT timezone FROM public.profiles WHERE id = user_id), 'UTC'))::date
      = public.user_local_date(user_id)
GROUP BY user_id
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.untangles_today(p_uid UUID)
RETURNS INTEGER
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE((SELECT n FROM public.untangle_uses WHERE user_id = p_uid AND day = public.user_local_date(p_uid)), 0)::INT;
$$;

CREATE OR REPLACE FUNCTION public.untangle_used(p_uid UUID)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  INSERT INTO public.untangle_uses (user_id, day, n) VALUES (p_uid, public.user_local_date(p_uid), 1)
  ON CONFLICT (user_id, day) DO UPDATE SET n = public.untangle_uses.n + 1;
$$;

-- ─── Interest Islands ───────────────────────────────────────────────────────
CREATE TABLE public.interest_tags (tag TEXT PRIMARY KEY, label TEXT NOT NULL, sort SMALLINT NOT NULL);
INSERT INTO public.interest_tags (tag, label, sort) VALUES
  ('books', 'Books', 1), ('writing', 'Writing', 2), ('poetry', 'Poetry', 3), ('drawing', 'Drawing', 4),
  ('crafts', 'Crafts', 5), ('knitting', 'Knitting & sewing', 6), ('music', 'Music', 7), ('singing', 'Singing', 8),
  ('films', 'Films', 9), ('tv', 'TV shows', 10), ('anime', 'Anime & manga', 11), ('video_games', 'Video games', 12),
  ('board_games', 'Board games', 13), ('puzzles', 'Puzzles', 14), ('cooking', 'Cooking', 15), ('baking', 'Baking', 16),
  ('gardening', 'Gardening', 17), ('nature', 'Nature', 18), ('walking', 'Walking', 19), ('the_sea', 'The sea', 20),
  ('animals', 'Animals', 21), ('science', 'Science', 22), ('space', 'Space', 23), ('history', 'History', 24),
  ('languages', 'Languages', 25), ('philosophy', 'Philosophy', 26), ('tech', 'Tech & making', 27),
  ('photography', 'Photography', 28), ('sport', 'Sport & movement', 29), ('tea', 'Tea & coffee', 30);

ALTER TABLE public.member_profiles
  ADD COLUMN interests     TEXT[] NOT NULL DEFAULT '{}',
  ADD COLUMN open_house    BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN deck_visible  BOOLEAN NOT NULL DEFAULT TRUE,
  ADD COLUMN last_seen     TIMESTAMPTZ,
  ADD COLUMN digest_hour   SMALLINT DEFAULT 18 CHECK (digest_hour BETWEEN 0 AND 23), -- NULL = off
  ADD COLUMN digest_types  TEXT[] NOT NULL DEFAULT '{letters,penpals,pebbles,notices}',
  ADD COLUMN digest_sent_on DATE,
  ADD COLUMN digest_sent_at TIMESTAMPTZ;

CREATE OR REPLACE FUNCTION public.interest_overlap(p_a UUID, p_b UUID)
RETURNS INTEGER
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(cardinality(ARRAY(
    SELECT unnest(a.interests) INTERSECT SELECT unnest(b.interests))), 0)
  FROM public.member_profiles a, public.member_profiles b
  WHERE a.user_id = p_a AND b.user_id = p_b;
$$;

CREATE OR REPLACE FUNCTION public.set_interests(p_tags TEXT[])
RETURNS TEXT[]
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid  UUID := public.gathering_member();
  tags TEXT[] := ARRAY(SELECT DISTINCT t FROM unnest(COALESCE(p_tags, '{}')) t);
BEGIN
  IF cardinality(tags) > 5 OR EXISTS (SELECT 1 FROM unnest(tags) t WHERE t NOT IN (SELECT tag FROM public.interest_tags)) THEN
    RAISE EXCEPTION 'bad_interests' USING ERRCODE = '22023';
  END IF;
  UPDATE public.member_profiles SET interests = tags WHERE user_id = uid;
  RETURN tags;
END;
$$;

-- ─── Open House ─────────────────────────────────────────────────────────────
CREATE TABLE public.pebbles (
  owner_id   UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  visitor_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  day        DATE NOT NULL,
  kind       TEXT NOT NULL CHECK (kind IN ('shell', 'star', 'wave', 'feather', 'lantern')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (owner_id, visitor_id, day),
  CHECK (owner_id <> visitor_id)
);
CREATE INDEX pebbles_owner_idx ON public.pebbles (owner_id, created_at DESC);

CREATE OR REPLACE FUNCTION public.set_open_house(p_on BOOLEAN)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
BEGIN
  UPDATE public.member_profiles SET open_house = COALESCE(p_on, FALSE) WHERE user_id = uid;
  RETURN COALESCE(p_on, FALSE);
END;
$$;

-- A random open Cabin that isn't yours or a crewmate's: read-only, no walls.
CREATE OR REPLACE FUNCTION public.wander()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
  o   UUID;
BEGIN
  SELECT p.user_id INTO o FROM public.member_profiles p
  WHERE p.open_house AND p.user_id <> uid AND NOT public.is_crew(uid, p.user_id) AND public.is_keeper(p.user_id)
    AND NOT EXISTS (SELECT 1 FROM public.profiles x WHERE x.id = p.user_id AND x.suspended_at IS NOT NULL)
  ORDER BY random() LIMIT 1;
  IF o IS NULL THEN
    RETURN NULL;
  END IF;
  RETURN (
    SELECT jsonb_build_object(
      'id', m.public_id, 'alias', m.alias, 'avatar', m.avatar, 'cabin', m.cabin,
      'note', (SELECT n.body FROM public.cabin_notes n
               WHERE n.owner_id = o AND n.superseded_at IS NULL AND n.screen = 'ok' ORDER BY n.created_at DESC LIMIT 1),
      'left_pebble', EXISTS (SELECT 1 FROM public.pebbles WHERE owner_id = o AND visitor_id = uid AND day = public.user_local_date(uid)))
    FROM public.member_profiles m WHERE m.user_id = o);
END;
$$;

CREATE OR REPLACE FUNCTION public.leave_pebble(p_owner UUID, p_kind TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid   UUID := public.gathering_member();
  owner UUID := public.member_uid(p_owner);
BEGIN
  IF owner IS NULL OR owner = uid OR NOT (SELECT open_house FROM public.member_profiles WHERE user_id = owner) THEN
    RAISE EXCEPTION 'not_open' USING ERRCODE = '42501';
  END IF;
  INSERT INTO public.pebbles (owner_id, visitor_id, day, kind) VALUES (owner, uid, public.user_local_date(uid), p_kind)
  ON CONFLICT DO NOTHING;
  RETURN FOUND;
END;
$$;

-- Your pebbles: kinds and days, never who.
CREATE OR REPLACE FUNCTION public.my_pebbles()
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(jsonb_agg(jsonb_build_object('kind', kind, 'day', day) ORDER BY created_at DESC), '[]'::jsonb)
  FROM (SELECT kind, day, created_at FROM public.pebbles WHERE owner_id = auth.uid() ORDER BY created_at DESC LIMIT 60) p;
$$;

-- ─── The Deck ───────────────────────────────────────────────────────────────
CREATE TABLE public.deck_pings (
  from_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  to_id   UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  kind    TEXT NOT NULL CHECK (kind IN ('wave', 'invite')),
  at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (from_id, to_id, kind)
);

-- A quiet "I'm here" while the app is open and focused (every minute).
CREATE OR REPLACE FUNCTION public.check_in()
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  UPDATE public.member_profiles SET last_seen = now() WHERE user_id = auth.uid() AND public.is_keeper(auth.uid());
$$;

CREATE OR REPLACE FUNCTION public.set_deck_visible(p_on BOOLEAN)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
BEGIN
  UPDATE public.member_profiles SET deck_visible = COALESCE(p_on, TRUE), last_seen = CASE WHEN p_on THEN last_seen END
  WHERE user_id = uid;
  RETURN COALESCE(p_on, TRUE);
END;
$$;

-- The live room a member is in, if any: for the Deck badge and invites.
CREATE OR REPLACE FUNCTION public.current_room(p_uid UUID)
RETURNS public.rooms
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT r.* FROM public.room_members m JOIN public.rooms r ON r.id = m.room_id
  WHERE m.user_id = p_uid AND m.left_at IS NULL AND public.room_live(r)
    AND (r.starts_at IS NULL OR r.starts_at <= now() + interval '10 minutes')
  ORDER BY r.created_at DESC LIMIT 1;
$$;

-- Can someone still walk into this room?
CREATE OR REPLACE FUNCTION public.room_joinable(r public.rooms)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT r.id IS NOT NULL AND r.finished_at IS NULL
     AND public.room_headcount(r.id) < COALESCE((public.table_spec(r.kind)).cap, r.cap)
     AND CASE WHEN r.kind = 'quiet_shift' THEN public.room_open(r) ELSE r.starts_at IS NULL END;
$$;

CREATE OR REPLACE FUNCTION public.get_deck()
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
    'visible', (SELECT deck_visible FROM public.member_profiles WHERE user_id = uid),
    'crew', COALESCE((
      SELECT jsonb_agg(x.j ORDER BY x.online DESC, x.alias) FROM (
        SELECT p.alias, (p.deck_visible AND p.last_seen > now() - interval '2 minutes') AS online,
          jsonb_build_object(
            'id', p.public_id, 'alias', p.alias, 'avatar', p.avatar,
            'online', p.deck_visible AND p.last_seen > now() - interval '2 minutes',
            'battery', public.battery_of(p.user_id),
            'weather', public.shared_weather(p.user_id),
            'activity', CASE WHEN p.deck_visible THEN (
              SELECT jsonb_build_object('room', r.id, 'kind', r.kind, 'joinable', public.room_joinable(r))
              FROM public.current_room(p.user_id) r WHERE r.id IS NOT NULL) END) AS j
        FROM public.crew c
        JOIN public.member_profiles p ON p.user_id = CASE WHEN c.a = uid THEN c.b ELSE c.a END
        WHERE c.a = uid OR c.b = uid) x), '[]'::jsonb));
END;
$$;

-- A wave: a silent hello to a crewmate (not on Low), once every 10 minutes each.
CREATE OR REPLACE FUNCTION public.wave_to(p_member UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid   UUID := public.gathering_member();
  other UUID := public.member_uid(p_member);
BEGIN
  IF other IS NULL OR NOT public.is_crew(uid, other) THEN
    RAISE EXCEPTION 'crew_only' USING ERRCODE = '42501';
  END IF;
  IF public.battery_of(other) = 'low' OR EXISTS (
       SELECT 1 FROM public.deck_pings WHERE from_id = uid AND to_id = other AND kind = 'wave' AND at > now() - interval '10 minutes') THEN
    RETURN FALSE;
  END IF;
  INSERT INTO public.deck_pings (from_id, to_id, kind) VALUES (uid, other, 'wave')
  ON CONFLICT (from_id, to_id, kind) DO UPDATE SET at = now();
  BEGIN
    PERFORM realtime.send(jsonb_build_object('alias', (SELECT alias FROM public.member_profiles WHERE user_id = uid)),
                          'wave', 'user:' || other::text, TRUE);
  EXCEPTION WHEN OTHERS THEN NULL;
  END;
  RETURN TRUE;
END;
$$;


-- Push to crew who are free right now (not Low, not in a room): an invite or a
-- notice for something starting now. The only instant pings in v3.
CREATE OR REPLACE FUNCTION public.push_crew_now(p_from UUID, p_to UUID[], p_room UUID)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_url TEXT;
  v_key TEXT;
  v_ids UUID[];
  r     public.rooms%ROWTYPE;
BEGIN
  SELECT * INTO r FROM public.rooms WHERE id = p_room;
  SELECT array_agg(u) INTO v_ids FROM unnest(p_to) u
  WHERE u <> p_from AND public.is_crew(p_from, u) AND public.is_keeper(u) AND public.battery_of(u) <> 'low'
    AND (public.current_room(u)).id IS NULL;
  IF v_ids IS NULL THEN
    RETURN 0;
  END IF;
  SELECT c.supabase_url, c.service_role_key INTO v_url, v_key FROM public._notify_config() c;
  IF v_url IS NOT NULL AND v_key IS NOT NULL THEN
    PERFORM net.http_post(
      url     := v_url || '/functions/v1/push-gathering',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_key),
      body    := jsonb_build_object('kind', 'crew_now', 'room_id', p_room, 'user_ids', to_jsonb(v_ids),
                                    'activity', r.kind,
                                    'alias', (SELECT alias FROM public.member_profiles WHERE user_id = p_from)));
  END IF;
  PERFORM realtime.send(
    jsonb_build_object('room', p_room, 'kind', r.kind, 'alias', (SELECT alias FROM public.member_profiles WHERE user_id = p_from)),
    'invite', 'user:' || u::text, TRUE)
  FROM unnest(v_ids) u;
  RETURN cardinality(v_ids);
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'push_crew_now: %', SQLERRM;
  RETURN 0;
END;
$$;

-- "Join me": invite a free crewmate into the room you're in. Once every 30 minutes each.
CREATE OR REPLACE FUNCTION public.invite_crew(p_member UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid   UUID := public.gathering_member();
  other UUID := public.member_uid(p_member);
  r     public.rooms%ROWTYPE;
BEGIN
  IF other IS NULL OR NOT public.is_crew(uid, other) THEN
    RAISE EXCEPTION 'crew_only' USING ERRCODE = '42501';
  END IF;
  r := public.current_room(uid);
  IF r.id IS NULL OR NOT public.room_joinable(r) THEN
    RAISE EXCEPTION 'not_in_a_room' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (SELECT 1 FROM public.deck_pings WHERE from_id = uid AND to_id = other AND kind = 'invite' AND at > now() - interval '30 minutes') THEN
    RETURN FALSE;
  END IF;
  INSERT INTO public.deck_pings (from_id, to_id, kind) VALUES (uid, other, 'invite')
  ON CONFLICT (from_id, to_id, kind) DO UPDATE SET at = now();
  RETURN public.push_crew_now(uid, ARRAY[other], r.id) > 0;
END;
$$;

-- Walk into one particular table that's still waiting (from a notice or an invite).
CREATE OR REPLACE FUNCTION public.join_table(p_room UUID)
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
  IF r.id IS NULL OR r.kind = 'quiet_shift' OR NOT public.room_joinable(r) THEN
    RAISE EXCEPTION 'room_closed' USING ERRCODE = 'P0002';
  END IF;
  PERFORM public.take_seat(uid, p_room);
  RETURN p_room;
END;
$$;

-- ─── Noticeboard ────────────────────────────────────────────────────────────
CREATE TABLE public.notices (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  poster_id   UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  kind        TEXT NOT NULL CHECK (kind IN ('quiet_shift', 'deep_water', 'chain_story', 'sand_drawing', 'tidy_tide')),
  is_now      BOOLEAN NOT NULL,
  starts_at   TIMESTAMPTZ NOT NULL,
  seats       SMALLINT NOT NULL CHECK (seats BETWEEN 1 AND 5),
  room_id     UUID NOT NULL REFERENCES public.rooms(id) ON DELETE CASCADE,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  closed_at   TIMESTAMPTZ,
  reminded_at TIMESTAMPTZ
);
CREATE INDEX notices_open_idx ON public.notices (starts_at) WHERE closed_at IS NULL;

CREATE TABLE public.notice_seats (
  notice_id  UUID NOT NULL REFERENCES public.notices(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (notice_id, user_id)
);

-- A notice is open until a few minutes after its start (doors), or until its
-- room can no longer be joined.
CREATE OR REPLACE FUNCTION public.notice_open(n public.notices)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT n.closed_at IS NULL AND now() < n.starts_at + interval '10 minutes'
     AND (NOT n.is_now OR public.room_joinable((SELECT r FROM public.rooms r WHERE r.id = n.room_id)));
$$;

-- Post a notice. Now: for the room you're in (any activity), crew are pinged.
-- Later: a Quiet Shift at a :00/:30 slot within 12 hours; a room is set aside.
CREATE OR REPLACE FUNCTION public.post_notice(p_kind TEXT, p_at TIMESTAMPTZ, p_length INT, p_seats INT)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid    UUID := public.gathering_member();
  r      public.rooms%ROWTYPE;
  v_room UUID;
  v_id   UUID;
BEGIN
  IF p_seats NOT BETWEEN 1 AND 5 THEN
    RAISE EXCEPTION 'bad_notice' USING ERRCODE = '22023';
  END IF;
  IF (SELECT count(*) FROM public.notices n WHERE n.poster_id = uid AND public.notice_open(n)) >= 3 THEN
    RAISE EXCEPTION 'too_many' USING ERRCODE = '54000';
  END IF;
  IF p_at IS NULL THEN
    r := public.current_room(uid);
    IF r.id IS NULL OR r.kind <> p_kind OR NOT public.room_joinable(r) THEN
      RAISE EXCEPTION 'not_in_a_room' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM public.notices WHERE poster_id = uid AND is_now AND created_at > now() - interval '1 hour') THEN
      RAISE EXCEPTION 'rate_limited' USING ERRCODE = '54000';
    END IF;
    INSERT INTO public.notices (poster_id, kind, is_now, starts_at, seats, room_id)
    VALUES (uid, p_kind, TRUE, COALESCE(r.starts_at, now()), p_seats, r.id) RETURNING id INTO v_id;
    PERFORM public.push_crew_now(uid,
      ARRAY(SELECT CASE WHEN c.a = uid THEN c.b ELSE c.a END FROM public.crew c WHERE c.a = uid OR c.b = uid), r.id);
    RETURN v_id;
  END IF;

  IF p_kind <> 'quiet_shift' OR p_length NOT IN (25, 50)
     OR p_at <> date_trunc('minute', p_at) OR extract(minute FROM p_at) NOT IN (0, 30)
     OR p_at < now() + interval '10 minutes' OR p_at > now() + interval '12 hours' THEN
    RAISE EXCEPTION 'bad_notice' USING ERRCODE = '22023';
  END IF;
  INSERT INTO public.rooms (kind, length_min, starts_at, ends_at, opened_by)
  VALUES ('quiet_shift', p_length, p_at, p_at + make_interval(mins => p_length), uid) RETURNING id INTO v_room;
  INSERT INTO public.notices (poster_id, kind, is_now, starts_at, seats, room_id)
  VALUES (uid, p_kind, FALSE, p_at, p_seats, v_room) RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

-- Notices you can see: crew's at once; others' after a while (30 min for
-- later, 3 for now) unless you're on Low; yours. Never who else said yes.
CREATE OR REPLACE FUNCTION public.get_notices()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
  low BOOLEAN := public.battery_of(uid) = 'low';
BEGIN
  RETURN COALESCE((
    SELECT jsonb_agg(x.j ORDER BY x.mine DESC, x.crew DESC, x.overlap DESC, x.starts_at) FROM (
      SELECT n.poster_id = uid AS mine, public.is_crew(uid, n.poster_id) AS crew,
             public.interest_overlap(uid, n.poster_id) AS overlap, n.starts_at,
        jsonb_build_object(
          'id', n.id, 'kind', n.kind, 'now', n.is_now, 'starts_at', n.starts_at,
          'length', (SELECT length_min FROM public.rooms WHERE id = n.room_id),
          'seats_left', n.seats - (SELECT count(*) FROM public.notice_seats s WHERE s.notice_id = n.id AND s.user_id <> n.poster_id),
          'alias', p.alias, 'avatar', p.avatar,
          'mine', n.poster_id = uid, 'crew', public.is_crew(uid, n.poster_id),
          'taken', EXISTS (SELECT 1 FROM public.notice_seats s WHERE s.notice_id = n.id AND s.user_id = uid),
          'room', CASE WHEN n.poster_id = uid OR EXISTS (SELECT 1 FROM public.notice_seats s WHERE s.notice_id = n.id AND s.user_id = uid)
                       THEN n.room_id END) AS j
      FROM public.notices n JOIN public.member_profiles p ON p.user_id = n.poster_id
      WHERE public.notice_open(n)
        AND (n.poster_id = uid
             OR (NOT low AND (public.is_crew(uid, n.poster_id)
                 OR n.created_at < now() - CASE WHEN n.is_now THEN interval '3 minutes' ELSE interval '30 minutes' END)))) x),
    '[]'::jsonb);
END;
$$;

-- Say yes to a notice. Now: you're seated. Later: your seat is kept; "go to
-- your desk" opens when the doors do.
CREATE OR REPLACE FUNCTION public.take_notice(p_notice UUID)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
  n   public.notices%ROWTYPE;
BEGIN
  SELECT * INTO n FROM public.notices WHERE id = p_notice FOR UPDATE;
  IF n.id IS NULL OR NOT public.notice_open(n) OR n.poster_id = uid THEN
    RAISE EXCEPTION 'closed' USING ERRCODE = 'P0002';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.notice_seats WHERE notice_id = n.id AND user_id = uid)
     AND (SELECT count(*) FROM public.notice_seats WHERE notice_id = n.id AND user_id <> n.poster_id) >= n.seats THEN
    RAISE EXCEPTION 'full' USING ERRCODE = '53400';
  END IF;
  INSERT INTO public.notice_seats (notice_id, user_id) VALUES (n.id, uid) ON CONFLICT DO NOTHING;
  IF n.is_now THEN
    IF n.kind = 'quiet_shift' THEN
      PERFORM public.join_room(n.room_id);
    ELSE
      PERFORM public.join_table(n.room_id);
    END IF;
  END IF;
  RETURN n.room_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.drop_notice(p_notice UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := auth.uid();
BEGIN
  -- The poster takes it down; anyone else gives their seat back.
  UPDATE public.notices SET closed_at = now() WHERE id = p_notice AND poster_id = uid AND closed_at IS NULL;
  IF NOT FOUND THEN
    DELETE FROM public.notice_seats WHERE notice_id = p_notice AND user_id = uid;
  END IF;
END;
$$;

-- Every 5 minutes: a later notice starting soon nudges everyone holding a seat.
CREATE OR REPLACE FUNCTION public.remind_notices()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  n     RECORD;
  v_url TEXT;
  v_key TEXT;
  v_n   INTEGER := 0;
BEGIN
  SELECT c.supabase_url, c.service_role_key INTO v_url, v_key FROM public._notify_config() c;
  FOR n IN
    UPDATE public.notices SET reminded_at = now()
    WHERE NOT is_now AND closed_at IS NULL AND reminded_at IS NULL
      AND starts_at BETWEEN now() AND now() + interval '10 minutes'
    RETURNING id, room_id, poster_id
  LOOP
    IF v_url IS NOT NULL AND v_key IS NOT NULL THEN
      PERFORM net.http_post(
        url     := v_url || '/functions/v1/push-gathering',
        headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_key),
        body    := jsonb_build_object('kind', 'notice_soon', 'room_id', n.room_id,
                     'user_ids', to_jsonb(ARRAY(SELECT n.poster_id UNION SELECT user_id FROM public.notice_seats WHERE notice_id = n.id))));
    END IF;
    v_n := v_n + 1;
  END LOOP;
  RETURN v_n;
END;
$$;

-- ─── Strangers at Sea ───────────────────────────────────────────────────────
CREATE TABLE public.penpal_optins (
  user_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  week       DATE NOT NULL, -- the Monday matching runs
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, week)
);

CREATE TABLE public.penpal_prompts (id SERIAL PRIMARY KEY, body TEXT NOT NULL UNIQUE);
INSERT INTO public.penpal_prompts (body) VALUES
  ('Tell each other about a place where you feel calm.'),
  ('What small thing made this week a little better?'),
  ('Describe the view from a window you know well.'),
  ('What are you slowly learning, and how is it going?'),
  ('Share a song, book or film that feels like home, and why.'),
  ('What does a good quiet evening look like for you?'),
  ('Tell each other about something you made, fixed or grew.'),
  ('What is a question you have been turning over lately?'),
  ('Describe your ideal walk, from start to finish.'),
  ('What would you put in a time capsule for next year?'),
  ('Tell each other about a kindness you still remember.'),
  ('What helps you on a heavy day?');

CREATE TABLE public.penpal_pairs (
  id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  a          UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  b          UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  week       DATE NOT NULL,
  prompt     TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  ended_at   TIMESTAMPTZ,
  CHECK (a < b),
  UNIQUE (a, b)
);
CREATE INDEX penpal_pairs_b_idx ON public.penpal_pairs (b);

ALTER TABLE public.letters ADD COLUMN pair_id UUID REFERENCES public.penpal_pairs(id) ON DELETE CASCADE;
CREATE TABLE public.penpal_keeps (
  pair_id UUID NOT NULL REFERENCES public.penpal_pairs(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  PRIMARY KEY (pair_id, user_id)
);

CREATE OR REPLACE FUNCTION public.next_penpal_week()
RETURNS DATE
LANGUAGE sql
STABLE
SET search_path = public, pg_temp
AS $$
  SELECT (date_trunc('week', now() AT TIME ZONE 'UTC') + interval '7 days')::date;
$$;

CREATE OR REPLACE FUNCTION public.set_penpal_optin(p_on BOOLEAN)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
BEGIN
  IF p_on THEN
    INSERT INTO public.penpal_optins (user_id, week) VALUES (uid, public.next_penpal_week()) ON CONFLICT DO NOTHING;
  ELSE
    DELETE FROM public.penpal_optins WHERE user_id = uid AND week = public.next_penpal_week();
  END IF;
  RETURN p_on;
END;
$$;

-- The pairing a member is in now (the last two weeks), if any.
CREATE OR REPLACE FUNCTION public.current_pair(p_uid UUID)
RETURNS public.penpal_pairs
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT * FROM public.penpal_pairs WHERE (a = p_uid OR b = p_uid) AND created_at > now() - interval '21 days'
  ORDER BY created_at DESC LIMIT 1;
$$;

-- Mondays: pair this week's opt-ins, most shared interests first, never twice,
-- never crew, never someone on Low.
CREATE OR REPLACE FUNCTION public.match_penpals()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  wk  DATE := date_trunc('week', now() AT TIME ZONE 'UTC')::date;
  u   UUID;
  v   UUID;
  n   INTEGER := 0;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('match_penpals')) THEN
    RETURN 0;
  END IF;
  CREATE TEMP TABLE IF NOT EXISTS pool (uid UUID PRIMARY KEY) ON COMMIT DROP;
  DELETE FROM pool;
  INSERT INTO pool
  SELECT o.user_id FROM public.penpal_optins o
  WHERE o.week = wk AND public.is_keeper(o.user_id) AND public.battery_of(o.user_id) <> 'low'
    AND NOT EXISTS (SELECT 1 FROM public.profiles x WHERE x.id = o.user_id AND x.suspended_at IS NOT NULL)
    AND NOT EXISTS (SELECT 1 FROM public.penpal_pairs p WHERE p.week = wk AND (p.a = o.user_id OR p.b = o.user_id));
  FOR u IN SELECT uid FROM pool ORDER BY random() LOOP
    CONTINUE WHEN NOT EXISTS (SELECT 1 FROM pool WHERE uid = u);
    SELECT q.uid INTO v FROM pool q
    WHERE q.uid <> u AND NOT public.is_crew(u, q.uid)
      AND NOT EXISTS (SELECT 1 FROM public.penpal_pairs p WHERE p.a = LEAST(u, q.uid) AND p.b = GREATEST(u, q.uid))
    ORDER BY public.interest_overlap(u, q.uid) DESC, random() LIMIT 1;
    IF v IS NOT NULL THEN
      INSERT INTO public.penpal_pairs (a, b, week, prompt)
      VALUES (LEAST(u, v), GREATEST(u, v), wk, (SELECT body FROM public.penpal_prompts ORDER BY random() LIMIT 1));
      DELETE FROM pool WHERE uid IN (u, v);
      n := n + 1;
    END IF;
  END LOOP;
  RETURN n;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_penpal()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid   UUID := auth.uid();
  p     public.penpal_pairs%ROWTYPE;
  other UUID;
BEGIN
  IF uid IS NULL THEN
    RAISE EXCEPTION 'not_signed_in' USING ERRCODE = '42501';
  END IF;
  p := public.current_pair(uid);
  IF p.id IS NULL THEN
    RETURN jsonb_build_object('opted_in', EXISTS (SELECT 1 FROM public.penpal_optins WHERE user_id = uid AND week = public.next_penpal_week()),
                              'week', public.next_penpal_week(), 'pair', NULL);
  END IF;
  other := CASE WHEN p.a = uid THEN p.b ELSE p.a END;
  RETURN jsonb_build_object(
    'opted_in', EXISTS (SELECT 1 FROM public.penpal_optins WHERE user_id = uid AND week = public.next_penpal_week()),
    'week', public.next_penpal_week(),
    'pair', jsonb_build_object(
      'id', p.id, 'prompt', p.prompt, 'since', p.created_at,
      'open', p.ended_at IS NULL AND p.created_at > now() - interval '14 days',
      'alias', (SELECT alias FROM public.member_profiles WHERE user_id = other),
      'avatar', (SELECT avatar FROM public.member_profiles WHERE user_id = other),
      'sent', (SELECT count(*) FROM public.letters WHERE pair_id = p.id AND from_id = uid AND screen IS DISTINCT FROM 'held'),
      'can_write', p.ended_at IS NULL AND p.created_at > now() - interval '14 days'
        AND (SELECT count(*) FROM public.letters WHERE pair_id = p.id AND from_id = uid AND screen IS DISTINCT FROM 'held') < 3
        AND NOT EXISTS (SELECT 1 FROM public.letters WHERE pair_id = p.id AND from_id = uid AND screen IS DISTINCT FROM 'held'
                        AND (created_at AT TIME ZONE COALESCE((SELECT timezone FROM public.profiles WHERE id = uid), 'UTC'))::date
                            = public.user_local_date(uid)),
      'kept', EXISTS (SELECT 1 FROM public.penpal_keeps WHERE pair_id = p.id AND user_id = uid),
      'crew', public.is_crew(uid, other),
      'letters', COALESCE((
        SELECT jsonb_agg(x.j ORDER BY x.at) FROM (
          SELECT l.deliver_at AS at, jsonb_build_object('id', l.id, 'mine', FALSE, 'body', l.body, 'at', l.deliver_at, 'unread', l.read_at IS NULL) AS j
          FROM public.letters l WHERE l.pair_id = p.id AND l.to_id = uid AND public.letter_arrived(l)
          UNION ALL
          SELECT l.created_at, jsonb_build_object('id', l.id, 'mine', TRUE, 'body', l.body, 'at', l.created_at, 'slow', l.slow,
            'state', CASE WHEN l.screen IS NULL THEN 'pending' WHEN l.screen = 'held' THEN 'held' ELSE 'sent' END,
            'reason', l.screen_reason)
          FROM public.letters l WHERE l.pair_id = p.id AND l.from_id = uid AND l.dropped_at IS NULL) x), '[]'::jsonb)));
END;
$$;

CREATE OR REPLACE FUNCTION public.send_penpal_letter(p_body TEXT, p_slow BOOLEAN DEFAULT FALSE)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid  UUID := public.gathering_member();
  p    public.penpal_pairs%ROWTYPE := public.current_pair(uid);
  body TEXT := btrim(COALESCE(p_body, ''));
  rdr  UUID;
BEGIN
  IF p.id IS NULL OR NOT COALESCE((public.get_penpal() -> 'pair' ->> 'can_write')::boolean, FALSE) THEN
    RAISE EXCEPTION 'not_now' USING ERRCODE = '22023';
  END IF;
  IF body = '' OR char_length(body) > 1000 THEN
    RAISE EXCEPTION 'bad_length' USING ERRCODE = '22001';
  END IF;
  rdr := CASE WHEN p.a = uid THEN p.b ELSE p.a END;
  INSERT INTO public.letters (from_id, to_id, body, slow, deliver_at, pair_id)
  VALUES (uid, rdr, body, COALESCE(p_slow, FALSE),
          CASE WHEN p_slow THEN public.slow_delivery(rdr) ELSE now() + interval '1 hour' END, p.id);
  RETURN public.get_penpal();
END;
$$;

CREATE OR REPLACE FUNCTION public.mark_penpal_read()
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  UPDATE public.letters l SET read_at = now()
  WHERE l.to_id = auth.uid() AND l.pair_id = (public.current_pair(auth.uid())).id AND l.read_at IS NULL AND public.letter_arrived(l);
$$;

-- Keep in touch with a pen pal: mutual → crew (068's caps). 'kept' says nothing about them.
CREATE OR REPLACE FUNCTION public.keep_penpal()
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid   UUID := public.gathering_member();
  p     public.penpal_pairs%ROWTYPE := public.current_pair(uid);
  other UUID;
BEGIN
  IF p.id IS NULL THEN
    RAISE EXCEPTION 'not_offered' USING ERRCODE = '42501';
  END IF;
  other := CASE WHEN p.a = uid THEN p.b ELSE p.a END;
  INSERT INTO public.penpal_keeps (pair_id, user_id) VALUES (p.id, uid) ON CONFLICT DO NOTHING;
  IF public.is_crew(uid, other) THEN
    RETURN 'crew';
  END IF;
  IF EXISTS (SELECT 1 FROM public.penpal_keeps WHERE pair_id = p.id AND user_id = other)
     AND public.crew_size(uid) < public.crew_cap(uid) AND public.crew_size(other) < public.crew_cap(other) THEN
    INSERT INTO public.crew (a, b) VALUES (LEAST(uid, other), GREATEST(uid, other)) ON CONFLICT DO NOTHING;
    BEGIN
      PERFORM realtime.send('{}'::jsonb, 'crew', 'user:' || other::text, TRUE);
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
    RETURN 'crew';
  END IF;
  RETURN 'kept';
END;
$$;

-- ─── Daily digest ───────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.set_digest(p_hour INT, p_types TEXT[])
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
BEGIN
  IF (p_hour IS NOT NULL AND p_hour NOT BETWEEN 0 AND 23)
     OR EXISTS (SELECT 1 FROM unnest(COALESCE(p_types, '{}')) t WHERE t NOT IN ('letters', 'penpals', 'pebbles', 'notices')) THEN
    RAISE EXCEPTION 'bad_digest' USING ERRCODE = '22023';
  END IF;
  UPDATE public.member_profiles SET digest_hour = p_hour, digest_types = COALESCE(p_types, '{}') WHERE user_id = uid;
  RETURN public.get_wave2_prefs();
END;
$$;

CREATE OR REPLACE FUNCTION public.get_wave2_prefs()
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object(
    'interests', m.interests, 'open_house', m.open_house, 'deck_visible', m.deck_visible,
    'digest_hour', m.digest_hour, 'digest_types', m.digest_types,
    'tags', (SELECT jsonb_agg(jsonb_build_object('tag', tag, 'label', label) ORDER BY sort) FROM public.interest_tags))
  FROM public.member_profiles m WHERE m.user_id = auth.uid();
$$;

-- What a member's digest would say now: lines about things since the last one.
CREATE OR REPLACE FUNCTION public.digest_lines(p_uid UUID)
RETURNS TEXT[]
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  m      public.member_profiles%ROWTYPE;
  since  TIMESTAMPTZ;
  lines  TEXT[] := '{}';
  k      INTEGER;
BEGIN
  SELECT * INTO m FROM public.member_profiles WHERE user_id = p_uid;
  since := COALESCE(m.digest_sent_at, now() - interval '1 day');
  IF 'letters' = ANY (m.digest_types) THEN
    SELECT count(*) INTO k FROM public.letters l
    WHERE l.to_id = p_uid AND l.pair_id IS NULL AND l.read_at IS NULL AND public.letter_arrived(l) AND l.deliver_at > since;
    IF k > 0 THEN lines := lines || CASE WHEN k = 1 THEN 'A letter from your crew came ashore.' ELSE k || ' letters from your crew came ashore.' END; END IF;
  END IF;
  IF 'penpals' = ANY (m.digest_types) THEN
    SELECT count(*) INTO k FROM public.letters l
    WHERE l.to_id = p_uid AND l.pair_id IS NOT NULL AND l.read_at IS NULL AND public.letter_arrived(l) AND l.deliver_at > since;
    IF k > 0 THEN lines := lines || 'Your pen pal wrote back.'::text; END IF;
  END IF;
  IF 'pebbles' = ANY (m.digest_types) THEN
    SELECT count(*) INTO k FROM public.pebbles WHERE owner_id = p_uid AND created_at > since;
    IF k > 0 THEN lines := lines || 'Someone left a pebble at your Cabin.'::text; END IF;
  END IF;
  IF 'notices' = ANY (m.digest_types) THEN
    SELECT count(*) INTO k FROM public.notices n
    WHERE public.notice_open(n) AND NOT n.is_now AND public.is_crew(p_uid, n.poster_id) AND n.created_at > since;
    IF k > 0 THEN lines := lines || 'Your crew put up a notice for later today.'::text; END IF;
  END IF;
  RETURN lines;
END;
$$;

-- Hourly: members whose digest hour it is (their own time) and who have
-- something waiting get one gentle notice through the send-digest function.
CREATE OR REPLACE FUNCTION public.send_digests()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_url   TEXT;
  v_key   TEXT;
  v_batch JSONB;
BEGIN
  WITH due AS (
    SELECT m.user_id, public.digest_lines(m.user_id) AS lines, COALESCE(p.email_notifications, FALSE) AS email_ok
    FROM public.member_profiles m JOIN public.profiles p ON p.id = m.user_id
    WHERE m.digest_hour IS NOT NULL
      AND extract(hour FROM now() AT TIME ZONE COALESCE(p.timezone, 'UTC')) = m.digest_hour
      AND m.digest_sent_on IS DISTINCT FROM public.user_local_date(m.user_id)
      AND public.is_keeper(m.user_id) AND p.suspended_at IS NULL),
  sent AS (
    UPDATE public.member_profiles m SET digest_sent_on = public.user_local_date(m.user_id), digest_sent_at = now()
    FROM due WHERE m.user_id = due.user_id AND cardinality(due.lines) > 0
    RETURNING due.user_id, due.lines, due.email_ok)
  SELECT jsonb_agg(jsonb_build_object('user_id', user_id, 'lines', to_jsonb(lines), 'email_ok', email_ok)) INTO v_batch FROM sent;
  IF v_batch IS NULL THEN
    RETURN 0;
  END IF;
  SELECT c.supabase_url, c.service_role_key INTO v_url, v_key FROM public._notify_config() c;
  IF v_url IS NOT NULL AND v_key IS NOT NULL THEN
    PERFORM net.http_post(
      url     := v_url || '/functions/v1/send-digest',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_key),
      body    := jsonb_build_object('digests', v_batch),
      timeout_milliseconds := 30000);
  END IF;
  RETURN jsonb_array_length(v_batch);
END;
$$;

DO $$
BEGIN
  PERFORM cron.unschedule(j) FROM unnest(ARRAY['match-penpals', 'send-digests', 'remind-notices']) j
  WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = j);
  PERFORM cron.schedule('match-penpals', '0 6 * * 1', 'SELECT public.match_penpals()');
  PERFORM cron.schedule('send-digests', '5 * * * *', 'SELECT public.send_digests()');
  PERFORM cron.schedule('remind-notices', '*/5 * * * *', 'SELECT public.remind_notices()');
END $$;

ALTER TABLE public.untangle_uses  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.interest_tags  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pebbles        ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.deck_pings     ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notices        ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notice_seats   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.penpal_optins  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.penpal_prompts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.penpal_pairs   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.penpal_keeps   ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.untangle_uses, public.interest_tags, public.pebbles, public.deck_pings, public.notices,
  public.notice_seats, public.penpal_optins, public.penpal_prompts, public.penpal_pairs, public.penpal_keeps
  FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.untangle_uses, public.interest_tags, public.pebbles, public.deck_pings,
  public.notices, public.notice_seats, public.penpal_optins, public.penpal_prompts, public.penpal_pairs,
  public.penpal_keeps TO service_role;
GRANT USAGE ON SEQUENCE public.penpal_prompts_id_seq TO service_role;

-- ─── redefined: pen-pal letters stay out of crew letters; reporting one ends
--     the pairing; untangles count uses ─────────────────────────────────────
CREATE OR REPLACE FUNCTION public.get_letters()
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
      'id', p.public_id, 'alias', p.alias, 'avatar', p.avatar, 'crew', t.crew,
      'battery', CASE WHEN t.crew THEN public.battery_of(t.other) END,
      'unread', (SELECT count(*) FROM public.letters l
                 WHERE l.from_id = t.other AND l.to_id = uid AND l.read_at IS NULL AND public.letter_arrived(l) AND l.pair_id IS NULL),
      'last_at', (SELECT max(l.deliver_at) FROM public.letters l
                  WHERE l.from_id = t.other AND l.to_id = uid AND public.letter_arrived(l) AND l.pair_id IS NULL))
      ORDER BY t.crew DESC, p.alias)
    FROM (
      SELECT CASE WHEN c.a = uid THEN c.b ELSE c.a END AS other, TRUE AS crew
      FROM public.crew c WHERE c.a = uid OR c.b = uid
      UNION
      SELECT DISTINCT l.from_id, FALSE FROM public.letters l
      WHERE l.to_id = uid AND public.letter_arrived(l) AND l.pair_id IS NULL AND NOT public.is_crew(uid, l.from_id)) t
    JOIN public.member_profiles p ON p.user_id = t.other), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.letter_thread(p_me UUID, p_other UUID)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object(
    'member', jsonb_build_object(
      'id', p.public_id, 'alias', p.alias, 'avatar', p.avatar,
      'crew', public.is_crew(p_me, p_other),
      'battery', CASE WHEN public.is_crew(p_me, p_other) THEN public.battery_of(p_other) END),
    'can_write', public.is_crew(p_me, p_other) AND NOT EXISTS (
      SELECT 1 FROM public.letters
      WHERE from_id = p_me AND to_id = p_other AND screen IS DISTINCT FROM 'held' AND pair_id IS NULL
        AND (created_at AT TIME ZONE COALESCE((SELECT timezone FROM public.profiles WHERE id = p_me), 'UTC'))::date
            = public.user_local_date(p_me)),
    'letters', COALESCE((
      SELECT jsonb_agg(x.j ORDER BY x.at) FROM (
        -- What they sent and has arrived.
        SELECT l.deliver_at AS at, jsonb_build_object(
          'id', l.id, 'mine', FALSE, 'body', l.body, 'at', l.deliver_at, 'unread', l.read_at IS NULL) AS j
        FROM public.letters l
        WHERE l.from_id = p_other AND l.to_id = p_me AND public.letter_arrived(l) AND l.pair_id IS NULL
        UNION ALL
        -- What I sent, while we're crew: never more than "on its way".
        SELECT l.created_at, jsonb_build_object(
          'id', l.id, 'mine', TRUE, 'body', l.body, 'at', l.created_at, 'slow', l.slow,
          'state', CASE WHEN l.screen IS NULL THEN 'pending' WHEN l.screen = 'held' THEN 'held' ELSE 'sent' END,
          'reason', l.screen_reason)
        FROM public.letters l
        WHERE l.from_id = p_me AND l.to_id = p_other AND l.dropped_at IS NULL AND l.pair_id IS NULL
          AND public.is_crew(p_me, p_other)) x), '[]'::jsonb))
  FROM public.member_profiles p WHERE p.user_id = p_other;
$$;

CREATE OR REPLACE FUNCTION public.get_letter_thread(p_member UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid   UUID := auth.uid();
  other UUID := public.member_uid(p_member);
BEGIN
  IF uid IS NULL THEN
    RAISE EXCEPTION 'not_signed_in' USING ERRCODE = '42501';
  END IF;
  -- Crew, or someone whose letters you kept after crew ended.
  IF other IS NULL OR NOT (public.is_crew(uid, other) OR EXISTS (
       SELECT 1 FROM public.letters l WHERE l.from_id = other AND l.to_id = uid AND public.letter_arrived(l) AND l.pair_id IS NULL)) THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;
  RETURN public.letter_thread(uid, other);
END;
$$;

CREATE OR REPLACE FUNCTION public.report_letter(p_letter UUID, p_reason TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := auth.uid();
  l   public.letters%ROWTYPE;
BEGIN
  SELECT * INTO l FROM public.letters WHERE id = p_letter AND to_id = uid;
  IF uid IS NULL OR NOT FOUND OR NOT public.letter_arrived(l) THEN
    RETURN FALSE;
  END IF;
  PERFORM public.file_user_report('letter', l.id, l.from_id, uid, COALESCE(p_reason, 'other'), l.body);
  UPDATE public.letters SET hidden_at = now() WHERE id = l.id;
  PERFORM public.end_crew(uid, l.from_id);
  -- A pen-pal letter ends the pairing too (075).
  UPDATE public.penpal_pairs SET ended_at = now() WHERE id = l.pair_id AND ended_at IS NULL;
  RETURN TRUE;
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
  PERFORM public.untangle_used(uid); -- 075: deleting no longer refunds
  RETURN jsonb_build_object('id', v_row.id, 'task', v_row.task, 'steps', v_row.steps, 'at', v_row.created_at);
END;
$$;

-- ─── grants ─────────────────────────────────────────────────────────────────
REVOKE EXECUTE ON FUNCTION
  public.untangles_today(UUID), public.untangle_used(UUID), public.interest_overlap(UUID, UUID),
  public.current_room(UUID), public.room_joinable(public.rooms), public.push_crew_now(UUID, UUID[], UUID),
  public.notice_open(public.notices), public.remind_notices(), public.next_penpal_week(), public.current_pair(UUID),
  public.match_penpals(), public.digest_lines(UUID), public.send_digests(),
  public.set_interests(TEXT[]), public.set_open_house(BOOLEAN), public.wander(), public.leave_pebble(UUID, TEXT),
  public.my_pebbles(), public.check_in(), public.set_deck_visible(BOOLEAN), public.get_deck(), public.wave_to(UUID),
  public.invite_crew(UUID), public.join_table(UUID), public.post_notice(TEXT, TIMESTAMPTZ, INT, INT),
  public.get_notices(), public.take_notice(UUID), public.drop_notice(UUID), public.set_penpal_optin(BOOLEAN),
  public.get_penpal(), public.send_penpal_letter(TEXT, BOOLEAN), public.mark_penpal_read(), public.keep_penpal(),
  public.set_digest(INT, TEXT[]), public.get_wave2_prefs()
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION
  public.set_interests(TEXT[]), public.set_open_house(BOOLEAN), public.wander(), public.leave_pebble(UUID, TEXT),
  public.my_pebbles(), public.check_in(), public.set_deck_visible(BOOLEAN), public.get_deck(), public.wave_to(UUID),
  public.invite_crew(UUID), public.join_table(UUID), public.post_notice(TEXT, TIMESTAMPTZ, INT, INT),
  public.get_notices(), public.take_notice(UUID), public.drop_notice(UUID), public.set_penpal_optin(BOOLEAN),
  public.get_penpal(), public.send_penpal_letter(TEXT, BOOLEAN), public.mark_penpal_read(), public.keep_penpal(),
  public.set_digest(INT, TEXT[]), public.get_wave2_prefs()
TO authenticated;
