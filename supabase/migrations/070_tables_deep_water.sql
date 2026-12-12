-- Migration 070: activity tables and Deep Water (v3, C5a).
--
-- Quiet Shifts run on a clock. Other gatherings are "tables": someone opens
-- one (or is matched into an open one), it waits up to 15 minutes for
-- company, and begins when it's full or when someone present taps Begin once
-- there are enough people. Opening a table wakes members who asked.
--
-- Deep Water is the first table: two people, 15 minutes, turn-based question
-- cards from a curated deck. On your turn you draw a card from a level of
-- your choosing; both of you answer it in a few lines or pass. Answers are
-- screened before the other person sees them; an undecided answer is never
-- shown. Lines said in any room live in room_lines.

-- ─── rooms learn tables ─────────────────────────────────────────────────────
ALTER TABLE public.rooms DROP CONSTRAINT IF EXISTS rooms_kind_check;
ALTER TABLE public.rooms ADD CONSTRAINT rooms_kind_check
  CHECK (kind IN ('quiet_shift', 'deep_water', 'chain_story', 'sand_drawing'));
ALTER TABLE public.rooms DROP CONSTRAINT IF EXISTS rooms_length_min_check;
ALTER TABLE public.rooms ADD CONSTRAINT rooms_length_min_check CHECK (length_min BETWEEN 5 AND 60);
-- A table has no start until it begins.
ALTER TABLE public.rooms ALTER COLUMN starts_at DROP NOT NULL, ALTER COLUMN ends_at DROP NOT NULL;
ALTER TABLE public.rooms ADD COLUMN prompt TEXT;
CREATE INDEX rooms_waiting_idx ON public.rooms (kind, created_at) WHERE starts_at IS NULL AND finished_at IS NULL;

-- Seats in the order a table began (turns follow it).
ALTER TABLE public.room_members ADD COLUMN turn_order SMALLINT;

-- size: most people; min: needed to begin; length: minutes once begun.
CREATE OR REPLACE FUNCTION public.table_spec(p_kind TEXT, OUT cap INT, OUT min INT, OUT length INT)
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
  SELECT c, m, l FROM (VALUES
    ('deep_water', 2, 2, 15),
    ('chain_story', 5, 3, 30),
    ('sand_drawing', 4, 2, 10)) v(k, c, m, l)
  WHERE k = p_kind;
$$;

-- ─── the deck ───────────────────────────────────────────────────────────────
CREATE TABLE public.deep_water_cards (
  id    SERIAL PRIMARY KEY,
  level TEXT NOT NULL CHECK (level IN ('shallows', 'open', 'deep')),
  body  TEXT NOT NULL UNIQUE
);
ALTER TABLE public.deep_water_cards ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.deep_water_cards FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.deep_water_cards TO service_role;
GRANT USAGE ON SEQUENCE public.deep_water_cards_id_seq TO service_role;

-- Cards drawn in a room, in order.
CREATE TABLE public.room_cards (
  room_id  UUID NOT NULL REFERENCES public.rooms(id) ON DELETE CASCADE,
  seq      SMALLINT NOT NULL,
  card_id  INT NOT NULL REFERENCES public.deep_water_cards(id),
  drawn_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  drawn_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (room_id, seq)
);

-- Anything said in a room: Deep Water answers (and passes), Chain Story lines.
CREATE TABLE public.room_lines (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id         UUID NOT NULL REFERENCES public.rooms(id) ON DELETE CASCADE,
  user_id         UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  kind            TEXT NOT NULL CHECK (kind IN ('answer', 'pass', 'story')),
  card_seq        SMALLINT,
  turn            INT,
  body            TEXT CHECK (char_length(body) BETWEEN 1 AND 500),
  created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  screen          TEXT CHECK (screen IN ('ok', 'held')),
  screen_reason   TEXT,
  screen_attempts SMALLINT NOT NULL DEFAULT 0,
  CHECK ((kind = 'pass') = (body IS NULL))
);
CREATE UNIQUE INDEX room_lines_one_answer ON public.room_lines (room_id, card_seq, user_id) WHERE kind IN ('answer', 'pass');
CREATE INDEX room_lines_room_idx ON public.room_lines (room_id, created_at);
CREATE INDEX room_lines_unscreened_idx ON public.room_lines (created_at) WHERE screen IS NULL;

ALTER TABLE public.room_cards ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.room_lines ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.room_cards, public.room_lines FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.room_cards, public.room_lines TO service_role;

CREATE TRIGGER room_lines_guard BEFORE INSERT ON public.room_lines
  FOR EACH ROW WHEN (NEW.body IS NOT NULL) EXECUTE FUNCTION public.guard_user_content('body');
CREATE TRIGGER room_lines_screen AFTER INSERT ON public.room_lines
  FOR EACH ROW WHEN (NEW.body IS NOT NULL) EXECUTE FUNCTION public.screen_new_social();

-- ─── waking members (068's query, shared by shifts and tables) ──────────────
-- Not the opener, not anyone busy in a room, not Low battery, at most once
-- every three hours each.
CREATE OR REPLACE FUNCTION public.wake_members(p_kind TEXT, p_room UUID, p_opener UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_url TEXT;
  v_key TEXT;
  v_ids UUID[];
BEGIN
  WITH woken AS (
    UPDATE public.member_profiles p SET woken_at = now()
    WHERE p.wake_me AND p.user_id <> p_opener
      AND (p.woken_at IS NULL OR p.woken_at < now() - interval '3 hours')
      AND public.is_keeper(p.user_id)
      AND public.battery_of(p.user_id) <> 'low'
      AND NOT EXISTS (SELECT 1 FROM public.profiles x WHERE x.id = p.user_id AND x.suspended_at IS NOT NULL)
      AND NOT EXISTS (SELECT 1 FROM public.room_members m JOIN public.rooms o ON o.id = m.room_id
                      WHERE m.user_id = p.user_id AND m.left_at IS NULL AND o.finished_at IS NULL
                        AND (o.ends_at IS NULL OR now() < o.ends_at))
    RETURNING p.user_id)
  SELECT array_agg(user_id) INTO v_ids FROM woken;

  IF v_ids IS NOT NULL THEN
    SELECT c.supabase_url, c.service_role_key INTO v_url, v_key FROM public._notify_config() c;
    IF v_url IS NOT NULL AND v_key IS NOT NULL THEN
      PERFORM net.http_post(
        url     := v_url || '/functions/v1/push-gathering',
        headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_key),
        body    := jsonb_build_object('kind', p_kind, 'room_id', p_room, 'user_ids', to_jsonb(v_ids)));
    END IF;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.start_shift_now(p_length INT)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid    UUID := public.gathering_member();
  v_room UUID;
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
  PERFORM public.wake_members('quiet_shift', v_room, uid);
  RETURN v_room;
END;
$$;

-- ─── room lifecycle, now with tables ────────────────────────────────────────
-- Stayed to the end (068's), and only once there was an end: a table that
-- never began has no one who stayed, so nobody can keep in touch from it.
CREATE OR REPLACE FUNCTION public.stayed(m public.room_members, r public.rooms)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SET search_path = public, pg_temp
AS $$
  SELECT r.ends_at IS NOT NULL AND (m.left_at IS NULL OR m.left_at >= r.ends_at);
$$;

-- Open: still running, or a table still waiting for company.
CREATE OR REPLACE FUNCTION public.room_live(r public.rooms)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SET search_path = public, pg_temp
AS $$
  SELECT r.finished_at IS NULL AND (r.ends_at IS NULL OR now() < r.ends_at);
$$;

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
      AND public.room_live(o) AND o.id IS DISTINCT FROM p_except
    RETURNING o.id
  LOOP
    PERFORM public.room_ping(r);
  END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION public.leave_room(p_room UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  UPDATE public.room_members m SET left_at = now()
  FROM public.rooms r
  WHERE m.room_id = p_room AND r.id = p_room AND m.user_id = auth.uid() AND m.left_at IS NULL AND public.room_live(r);
  IF FOUND THEN
    PERFORM public.room_ping(p_room);
  END IF;
END;
$$;

-- Begin a table: fix the turn order and start the clock.
CREATE OR REPLACE FUNCTION public.begin_room(p_room UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  r public.rooms%ROWTYPE;
BEGIN
  SELECT * INTO r FROM public.rooms WHERE id = p_room FOR UPDATE;
  IF r.starts_at IS NOT NULL OR r.finished_at IS NOT NULL THEN
    RETURN;
  END IF;
  UPDATE public.room_members m SET turn_order = o.n - 1
  FROM (SELECT user_id, row_number() OVER (ORDER BY joined_at) AS n
        FROM public.room_members WHERE room_id = p_room AND left_at IS NULL) o
  WHERE m.room_id = p_room AND m.user_id = o.user_id;
  -- Chain Story: six rounds of one minute per person.
  UPDATE public.rooms
  SET starts_at = now(),
      length_min = CASE WHEN kind = 'chain_story' THEN 6 * public.room_headcount(p_room) ELSE length_min END,
      ends_at = now() + make_interval(mins => CASE WHEN kind = 'chain_story' THEN 6 * public.room_headcount(p_room) ELSE length_min END)
  WHERE id = p_room;
  PERFORM public.room_ping(p_room);
END;
$$;

CREATE OR REPLACE FUNCTION public.take_seat(p_uid UUID, p_room UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  r public.rooms%ROWTYPE;
BEGIN
  PERFORM public.leave_current_rooms(p_uid, p_room);
  INSERT INTO public.room_members (room_id, user_id) VALUES (p_room, p_uid)
  ON CONFLICT (room_id, user_id) DO UPDATE SET left_at = NULL; -- came back
  SELECT * INTO r FROM public.rooms WHERE id = p_room;
  -- A full table begins by itself.
  IF r.kind <> 'quiet_shift' AND r.starts_at IS NULL
     AND public.room_headcount(p_room) >= (public.table_spec(r.kind)).cap THEN
    PERFORM public.begin_room(p_room);
  ELSE
    PERFORM public.room_ping(p_room);
  END IF;
END;
$$;

-- Sit at the oldest table of this kind still waiting for company, or open one
-- (which wakes members who asked). One open table per hour per person.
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
  IF EXISTS (SELECT 1 FROM public.rooms WHERE opened_by = uid AND created_at > now() - interval '1 hour') THEN
    RAISE EXCEPTION 'rate_limited' USING ERRCODE = '54000';
  END IF;
  INSERT INTO public.rooms (kind, length_min, opened_by) VALUES (p_kind, spec.length, uid) RETURNING id INTO v_room;
  PERFORM public.take_seat(uid, v_room);
  PERFORM public.wake_members(p_kind, v_room, uid);
  RETURN v_room;
END;
$$;

-- Anyone at a waiting table may begin it once there are enough people.
CREATE OR REPLACE FUNCTION public.begin_table(p_room UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
  r   public.rooms%ROWTYPE;
BEGIN
  SELECT * INTO r FROM public.rooms WHERE id = p_room;
  IF r.id IS NULL OR r.kind = 'quiet_shift' OR r.starts_at IS NOT NULL OR r.finished_at IS NOT NULL
     OR NOT EXISTS (SELECT 1 FROM public.room_members WHERE room_id = p_room AND user_id = uid AND left_at IS NULL) THEN
    RAISE EXCEPTION 'not_now' USING ERRCODE = '22023';
  END IF;
  IF public.room_headcount(p_room) < (public.table_spec(r.kind)).min THEN
    RAISE EXCEPTION 'not_enough' USING ERRCODE = '22023';
  END IF;
  PERFORM public.begin_room(p_room);
END;
$$;

-- ─── the lobby (068's, plus tables waiting for company) ─────────────────────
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
      SELECT r.id FROM public.room_members m JOIN public.rooms r ON r.id = m.room_id
      WHERE m.user_id = uid AND m.left_at IS NULL AND public.room_live(r)
      ORDER BY r.created_at DESC LIMIT 1),
    'current_kind', (
      SELECT r.kind FROM public.room_members m JOIN public.rooms r ON r.id = m.room_id
      WHERE m.user_id = uid AND m.left_at IS NULL AND public.room_live(r)
      ORDER BY r.created_at DESC LIMIT 1),
    'rooms', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', r.id, 'length', r.length_min, 'starts_at', r.starts_at, 'ends_at', r.ends_at,
        'here', public.room_headcount(r.id), 'started_by_member', r.opened_by IS NOT NULL)
        ORDER BY r.starts_at)
      FROM public.rooms r
      WHERE r.kind = 'quiet_shift' AND public.room_open(r)
        AND public.room_headcount(r.id) BETWEEN 1 AND r.cap - 1), '[]'::jsonb),
    -- Tables waiting for company, by kind: how many are waiting overall.
    'waiting', COALESCE((
      SELECT jsonb_object_agg(k.kind, k.n) FROM (
        SELECT r.kind, count(*) AS n FROM public.rooms r
        WHERE r.kind <> 'quiet_shift' AND r.starts_at IS NULL AND r.finished_at IS NULL
          AND r.created_at > now() - interval '15 minutes' AND public.room_headcount(r.id) > 0
        GROUP BY r.kind) k), '{}'::jsonb));
END;
$$;

-- ─── Deep Water ─────────────────────────────────────────────────────────────
-- Whose turn to draw: seats alternate by card.
CREATE OR REPLACE FUNCTION public.deep_water_drawer(p_room UUID)
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT m.user_id FROM public.room_members m
  WHERE m.room_id = p_room AND m.turn_order = (SELECT count(*) FROM public.room_cards c WHERE c.room_id = p_room) % 2;
$$;

-- The current card is settled when both have answered or passed, or after
-- three minutes.
CREATE OR REPLACE FUNCTION public.deep_water_settled(p_room UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  WITH c AS (SELECT seq, drawn_at FROM public.room_cards WHERE room_id = p_room ORDER BY seq DESC LIMIT 1)
  SELECT NOT EXISTS (SELECT 1 FROM c)
      OR (SELECT drawn_at FROM c) < now() - interval '3 minutes'
      OR (SELECT count(DISTINCT l.user_id) FROM public.room_lines l
          WHERE l.room_id = p_room AND l.card_seq = (SELECT seq FROM c) AND l.kind IN ('answer', 'pass')) >= 2;
$$;

CREATE OR REPLACE FUNCTION public.draw_card(p_room UUID, p_level TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid  UUID := public.gathering_member();
  r    public.rooms%ROWTYPE;
  card INT;
BEGIN
  SELECT * INTO r FROM public.rooms WHERE id = p_room FOR UPDATE;
  IF r.kind IS DISTINCT FROM 'deep_water' OR r.starts_at IS NULL OR NOT public.room_live(r)
     OR public.deep_water_drawer(p_room) IS DISTINCT FROM uid OR NOT public.deep_water_settled(p_room) THEN
    RAISE EXCEPTION 'not_your_turn' USING ERRCODE = '22023';
  END IF;
  SELECT id INTO card FROM public.deep_water_cards
  WHERE level = p_level AND id NOT IN (SELECT card_id FROM public.room_cards WHERE room_id = p_room)
  ORDER BY random() LIMIT 1;
  IF card IS NULL THEN
    RAISE EXCEPTION 'no_cards' USING ERRCODE = 'P0002';
  END IF;
  INSERT INTO public.room_cards (room_id, seq, card_id, drawn_by)
  VALUES (p_room, (SELECT count(*) FROM public.room_cards WHERE room_id = p_room), card, uid);
  PERFORM public.room_ping(p_room);
END;
$$;

-- Answer the current card (screened before the other sees it), or pass.
CREATE OR REPLACE FUNCTION public.answer_card(p_room UUID, p_body TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid  UUID := public.gathering_member();
  r    public.rooms%ROWTYPE;
  seq  SMALLINT;
  body TEXT := NULLIF(btrim(COALESCE(p_body, '')), '');
BEGIN
  SELECT * INTO r FROM public.rooms WHERE id = p_room;
  SELECT max(c.seq) INTO seq FROM public.room_cards c WHERE c.room_id = p_room;
  IF r.kind IS DISTINCT FROM 'deep_water' OR NOT public.room_live(r) OR seq IS NULL
     OR NOT EXISTS (SELECT 1 FROM public.room_members WHERE room_id = p_room AND user_id = uid AND left_at IS NULL) THEN
    RAISE EXCEPTION 'not_now' USING ERRCODE = '22023';
  END IF;
  IF char_length(body) > 500 THEN
    RAISE EXCEPTION 'too_long' USING ERRCODE = '22001';
  END IF;
  -- A held answer can be rewritten.
  DELETE FROM public.room_lines
  WHERE room_id = p_room AND card_seq = seq AND user_id = uid AND screen = 'held';
  IF body IS NULL THEN
    INSERT INTO public.room_lines (room_id, user_id, kind, card_seq, screen) VALUES (p_room, uid, 'pass', seq, 'ok');
  ELSE
    INSERT INTO public.room_lines (room_id, user_id, kind, card_seq, body) VALUES (p_room, uid, 'answer', seq, body);
  END IF;
  PERFORM public.room_ping(p_room);
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'already_answered' USING ERRCODE = '23505';
END;
$$;

-- ─── reading a room (068's get_room, generalised) ───────────────────────────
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

-- ─── closing (068's, plus tables nobody came to) ────────────────────────────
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
  -- Tables that waited 15 minutes, or emptied, close without a run.
  UPDATE public.rooms o SET finished_at = now()
  WHERE o.starts_at IS NULL AND o.finished_at IS NULL
    AND (o.created_at < now() - interval '15 minutes' OR public.room_headcount(o.id) = 0);
  UPDATE public.room_members m SET goal = NULL
  FROM public.rooms o WHERE m.room_id = o.id AND m.goal IS NOT NULL AND o.ends_at < now() - interval '1 day';
  DELETE FROM public.keep_in_touch WHERE created_at < now() - interval '7 days';
  RETURN v_n;
END;
$$;

-- ─── screening room lines ───────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.apply_text_screen(
  p_table   TEXT,
  p_id      UUID,
  p_verdict TEXT,
  p_reason  TEXT DEFAULT NULL
)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_author UUID;
  v_room   UUID;
BEGIN
  IF p_verdict = 'crisis' THEN
    p_verdict := 'held';
    p_reason  := 'crisis';
  END IF;
  IF p_verdict NOT IN ('ok', 'held') THEN
    RAISE EXCEPTION 'bad verdict %', p_verdict;
  END IF;
  IF p_table = 'letters' THEN
    UPDATE public.letters SET screen = p_verdict, screen_reason = CASE WHEN p_verdict = 'held' THEN p_reason END
    WHERE id = p_id AND screen IS NULL RETURNING from_id INTO v_author;
  ELSIF p_table = 'driftwood_notes' THEN
    UPDATE public.driftwood_notes SET screen = p_verdict, screen_reason = CASE WHEN p_verdict = 'held' THEN p_reason END
    WHERE id = p_id AND screen IS NULL RETURNING author_id INTO v_author;
  ELSIF p_table = 'room_lines' THEN
    UPDATE public.room_lines SET screen = p_verdict, screen_reason = CASE WHEN p_verdict = 'held' THEN p_reason END
    WHERE id = p_id AND screen IS NULL RETURNING user_id, room_id INTO v_author, v_room;
  ELSE
    RAISE EXCEPTION 'bad table %', p_table;
  END IF;
  IF v_author IS NULL THEN
    RETURN 'already_screened';
  END IF;
  IF v_room IS NOT NULL THEN
    PERFORM public.room_ping(v_room); -- the line can be shown (or its writer told)
  END IF;
  IF p_verdict = 'held' AND p_reason IN ('sexual', 'harm', 'minor') THEN
    PERFORM public.record_strike(v_author, p_reason);
  END IF;
  RETURN p_verdict;
END;
$$;

-- ─── strikes and rescreen: 069's bodies, plus room lines ────────────────────
CREATE OR REPLACE FUNCTION public.record_strike(p_uid UUID, p_reason TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_n    INT;
  v_case UUID;
BEGIN
  IF p_uid IS NULL THEN
    RETURN;
  END IF;
  IF p_reason = 'minor' THEN
    PERFORM public.suspend_user(p_uid, 'minor');
    RETURN;
  END IF;
  SELECT
      (SELECT count(*) FROM public.bottles
       WHERE sender_id = p_uid AND sent_at > now() - interval '30 days'
         AND ((screen = 'held' AND screen_reason IN ('sexual', 'harm', 'minor'))
              OR (is_reported AND screen_reason IS DISTINCT FROM 'crisis'
                  -- 065: a report counts once upheld, or once it took effect on
                  -- the live site, and never after a dismissal.
                  AND NOT EXISTS (SELECT 1 FROM public.user_reports r
                                  WHERE r.kind = 'bottle' AND r.target_id = bottles.id
                                    AND (r.status = 'dismissed' OR (r.status = 'open' AND NOT r.auto_applied))))))
    + (SELECT count(*) FROM public.kayak_notes
       WHERE owner_id = p_uid AND created_at > now() - interval '30 days'
         AND ((screen = 'held' AND screen_reason IN ('sexual', 'harm', 'minor'))
              OR reported_at IS NOT NULL))
    + (SELECT count(*) FROM public.kayak_comments
       WHERE author_id = p_uid AND created_at > now() - interval '30 days'
         AND ((screen = 'held' AND screen_reason IN ('sexual', 'harm', 'minor'))
              OR reported_at IS NOT NULL))
    + (SELECT count(*) FROM public.cabin_notes
       WHERE owner_id = p_uid AND created_at > now() - interval '30 days'
         AND screen = 'held' AND screen_reason IN ('sexual', 'harm', 'minor'))
    + (SELECT count(*) FROM public.letters
       WHERE from_id = p_uid AND created_at > now() - interval '30 days'
         AND screen = 'held' AND screen_reason IN ('sexual', 'harm', 'minor'))
    + (SELECT count(*) FROM public.driftwood_notes
       WHERE author_id = p_uid AND created_at > now() - interval '30 days'
         AND screen = 'held' AND screen_reason IN ('sexual', 'harm', 'minor'))
    + (SELECT count(*) FROM public.room_lines
       WHERE user_id = p_uid AND created_at > now() - interval '30 days'
         AND screen = 'held' AND screen_reason IN ('sexual', 'harm', 'minor'))
  INTO v_n;
  IF v_n >= 3 THEN
    IF (SELECT auto_suspend_on_strikes FROM public.app_settings) THEN
      PERFORM public.suspend_user(p_uid, 'repeated ' || p_reason);
    -- 065: the admin decides. Nobody's words reach anyone meanwhile; the AI holds them.
    ELSIF NOT EXISTS (SELECT 1 FROM public.user_reports
                      WHERE kind = 'strikes' AND subject_id = p_uid AND status = 'open')
          AND EXISTS (SELECT 1 FROM public.profiles WHERE id = p_uid AND suspended_at IS NULL) THEN
      INSERT INTO public.user_reports (kind, target_id, subject_id, reason, urgent)
      VALUES ('strikes', p_uid, p_uid, 'strikes', TRUE)
      RETURNING id INTO v_case;
      PERFORM public.alert_urgent_report(v_case);
    END IF;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.rescreen_pending()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_url  TEXT;
  v_key  TEXT;
  v_n    INTEGER := 0;
  r      RECORD;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('rescreen_pending')) THEN
    RETURN 0;
  END IF;
  SELECT c.supabase_url, c.service_role_key INTO v_url, v_key FROM public._notify_config() c;

  FOR r IN
    SELECT id, screen_attempts FROM public.bottles
    WHERE screen IS NULL AND received_at IS NULL AND is_stale = FALSE
      AND sent_at < now() - interval '2 minutes'
    ORDER BY sent_at
    LIMIT 100
  LOOP
    IF r.screen_attempts >= 6 THEN
      PERFORM public.apply_screen(r.id, 'held', 'review');
    ELSE
      UPDATE public.bottles SET screen_attempts = screen_attempts + 1 WHERE id = r.id;
      IF v_url IS NOT NULL AND v_key IS NOT NULL THEN
        PERFORM net.http_post(
          url     := v_url || '/functions/v1/screen-bottle',
          headers := jsonb_build_object('Content-Type', 'application/json',
                                        'Authorization', 'Bearer ' || v_key),
          body    := jsonb_build_object('bottle_id', r.id));
      END IF;
    END IF;
    v_n := v_n + 1;
  END LOOP;

  -- Notes and comments: exhausted → held for review; the rest → one more try.
  FOR r IN
    SELECT 'kayak_notes' AS tbl, id, screen_attempts, created_at FROM public.kayak_notes
    WHERE screen IS NULL AND created_at < now() - interval '2 minutes'
    UNION ALL
    SELECT 'kayak_comments', id, screen_attempts, created_at FROM public.kayak_comments
    WHERE screen IS NULL AND created_at < now() - interval '2 minutes'
    UNION ALL
    SELECT 'cabin_notes', id, screen_attempts, created_at FROM public.cabin_notes
    WHERE screen IS NULL AND superseded_at IS NULL AND created_at < now() - interval '2 minutes'
    UNION ALL
    SELECT 'letters', id, screen_attempts, created_at FROM public.letters
    WHERE screen IS NULL AND dropped_at IS NULL AND created_at < now() - interval '2 minutes'
    UNION ALL
    SELECT 'driftwood_notes', id, screen_attempts, created_at FROM public.driftwood_notes
    WHERE screen IS NULL AND created_at < now() - interval '2 minutes'
    UNION ALL
    -- Room lines matter only while the room runs: after 2 tries they are held.
    SELECT 'room_lines', id, screen_attempts, created_at FROM public.room_lines
    WHERE screen IS NULL AND body IS NOT NULL AND created_at < now() - interval '30 seconds'
    ORDER BY created_at
    LIMIT 100
  LOOP
    IF r.screen_attempts >= (CASE WHEN r.tbl = 'room_lines' THEN 2 ELSE 6 END) THEN
      IF r.tbl = 'cabin_notes' THEN
        PERFORM public.apply_cabin_screen(r.id, 'held', 'review');
      ELSIF r.tbl IN ('letters', 'driftwood_notes', 'room_lines') THEN
        PERFORM public.apply_text_screen(r.tbl, r.id, 'held', 'review');
      ELSE
        PERFORM public.apply_kayak_screen(r.tbl, r.id, 'held', 'review');
      END IF;
    ELSE
      IF r.tbl = 'kayak_notes' THEN
        UPDATE public.kayak_notes SET screen_attempts = screen_attempts + 1 WHERE id = r.id;
      ELSIF r.tbl = 'kayak_comments' THEN
        UPDATE public.kayak_comments SET screen_attempts = screen_attempts + 1 WHERE id = r.id;
      ELSIF r.tbl = 'cabin_notes' THEN
        UPDATE public.cabin_notes SET screen_attempts = screen_attempts + 1 WHERE id = r.id;
      ELSIF r.tbl = 'letters' THEN
        UPDATE public.letters SET screen_attempts = screen_attempts + 1 WHERE id = r.id;
      ELSIF r.tbl = 'driftwood_notes' THEN
        UPDATE public.driftwood_notes SET screen_attempts = screen_attempts + 1 WHERE id = r.id;
      ELSE
        UPDATE public.room_lines SET screen_attempts = screen_attempts + 1 WHERE id = r.id;
      END IF;
      IF v_url IS NOT NULL AND v_key IS NOT NULL THEN
        PERFORM net.http_post(
          url     := v_url || '/functions/v1/screen-bottle',
          headers := jsonb_build_object('Content-Type', 'application/json',
                                        'Authorization', 'Bearer ' || v_key),
          body    := jsonb_build_object('table', r.tbl, 'id', r.id));
      END IF;
    END IF;
    v_n := v_n + 1;
  END LOOP;

  RETURN v_n;
END;
$$;

-- ─── the deck (supabase/seed-data/deep_water.py) ────────────────────────────
INSERT INTO public.deep_water_cards (level, body) VALUES
  ('shallows', 'What sound would you happily fall asleep to every night?'),
  ('shallows', 'What''s a small thing that made today a little better?'),
  ('shallows', 'Tea, coffee, something else, or nothing at all?'),
  ('shallows', 'What''s the coziest place you''ve ever sat?'),
  ('shallows', 'Which season do you feel most like yourself in?'),
  ('shallows', 'What''s a food you could eat every week without getting tired of it?'),
  ('shallows', 'Rain on a window or snow outside: which one?'),
  ('shallows', 'What''s something you own that''s older than it looks?'),
  ('shallows', 'Do you prefer sunrises or sunsets, and why?'),
  ('shallows', 'What''s a smell that takes you somewhere?'),
  ('shallows', 'What''s the last thing that made you laugh out loud?'),
  ('shallows', 'If your day had a weather report, what would it say?'),
  ('shallows', 'What''s a song you never skip?'),
  ('shallows', 'What do you like to have within arm''s reach when you work?'),
  ('shallows', 'Socks on or off at home?'),
  ('shallows', 'What''s a hobby you''d try if it cost nothing?'),
  ('shallows', 'What''s your favourite way to spend a slow morning?'),
  ('shallows', 'Which animal do you think would be the best roommate?'),
  ('shallows', 'What''s a word you just like the sound of?'),
  ('shallows', 'What''s a snack you secretly think is underrated?'),
  ('shallows', 'If you could have one superpower only on Tuesdays, what would it be?'),
  ('shallows', 'What''s the best thing about the room you''re in right now?'),
  ('shallows', 'Window seat or aisle seat?'),
  ('shallows', 'What''s a colour you''re drawn to lately?'),
  ('shallows', 'What''s something you''re looking forward to this week, however small?'),
  ('shallows', 'Do you name your plants, your devices, or anything else?'),
  ('shallows', 'What''s a game you were weirdly good at as a kid?'),
  ('shallows', 'Which do you trust more: a paper list or a phone reminder?'),
  ('shallows', 'What''s a texture you love?'),
  ('shallows', 'If you had a boat, what would you call it?'),
  ('shallows', 'What''s the best thing you''ve eaten this month?'),
  ('shallows', 'What''s a place you like to walk without a destination?'),
  ('shallows', 'What''s your ideal amount of noise when you''re thinking?'),
  ('shallows', 'Night owl, early bird, or somewhere adrift in between?'),
  ('shallows', 'What''s something you collect, even by accident?'),
  ('shallows', 'What''s a book, show or film you''ve returned to more than once?'),
  ('shallows', 'What''s a tiny luxury you allow yourself?'),
  ('shallows', 'If you could hear one instrument outside your window right now, which?'),
  ('shallows', 'What''s the best present you''ve ever given?'),
  ('shallows', 'What would be on the menu at your imaginary café?'),
  ('shallows', 'What''s a smell you dislike that others seem to love?'),
  ('shallows', 'What do you do with your hands when you''re thinking?'),
  ('shallows', 'Stars or the moon?'),
  ('shallows', 'What''s a fact you love telling people?'),
  ('shallows', 'What''s the most comfortable thing you own?'),
  ('shallows', 'If you could live inside a painting for a day, what kind would it be?'),
  ('shallows', 'What''s your favourite kind of weather to stay in?'),
  ('shallows', 'What''s something simple you''re good at making?'),
  ('shallows', 'Sweet or savoury breakfast?'),
  ('shallows', 'What''s an app or tool you''d actually miss?'),
  ('shallows', 'What''s a sea creature you feel a little kinship with?'),
  ('shallows', 'What''s your favourite sound in a house at night?'),
  ('shallows', 'If you had to wear one colour forever, which?'),
  ('shallows', 'What''s a habit of yours that a stranger would find charming?'),
  ('shallows', 'What''s the last thing you learned just because you were curious?'),
  ('shallows', 'What''s a small object that always makes you smile?'),
  ('shallows', 'Long walk or long bath?'),
  ('shallows', 'What''s a nickname you''d give the moon?'),
  ('shallows', 'Which do you prefer: making plans or being invited?'),
  ('shallows', 'What''s a smell from a kitchen that you love?'),
  ('shallows', 'What''s a piece of music that feels like the sea?'),
  ('shallows', 'What do you like to do in the first ten minutes after you wake up?'),
  ('shallows', 'If you could pause the world for an hour, what would you do?'),
  ('shallows', 'What''s the best bench, chair or step you know?'),
  ('shallows', 'What''s something you''ve fixed yourself?'),
  ('shallows', 'Do you prefer a messy desk or a clear one?'),
  ('shallows', 'What''s a candle scent or tea flavour you''d invent?'),
  ('shallows', 'Which do you like more: the journey or arriving?'),
  ('shallows', 'What''s your favourite way to say goodnight to a day?'),
  ('shallows', 'What''s something that''s always in your bag or pockets?'),
  ('open', 'What''s something you changed your mind about in the last few years?'),
  ('open', 'What does a really good day look like for you, start to finish?'),
  ('open', 'What''s a skill you''re slowly getting better at?'),
  ('open', 'When do you feel most focused?'),
  ('open', 'What helps you when your thoughts get too loud?'),
  ('open', 'What''s a kindness from a stranger you still remember?'),
  ('open', 'What''s something you do differently from most people you know?'),
  ('open', 'What does rest actually look like for you?'),
  ('open', 'What''s a rule you made for yourself that really works?'),
  ('open', 'What''s something you''re proud of that nobody really noticed?'),
  ('open', 'How do you know when you need a break?'),
  ('open', 'What''s a place that feels like it was made for you?'),
  ('open', 'What''s a question you love being asked?'),
  ('open', 'What''s something you used to be scared of and now aren''t?'),
  ('open', 'What does friendship mean to you right now?'),
  ('open', 'What makes a conversation feel easy for you?'),
  ('open', 'What''s a project you started for fun that you''d love to finish?'),
  ('open', 'What''s something about your daily routine you wouldn''t change?'),
  ('open', 'When did you last surprise yourself?'),
  ('open', 'What''s a compliment you''ve never forgotten?'),
  ('open', 'What do you wish more people understood about quiet people?'),
  ('open', 'What''s something you''re learning to let go of?'),
  ('open', 'Who taught you something important without meaning to?'),
  ('open', 'What''s a small tradition you keep, just for yourself?'),
  ('open', 'What''s your favourite way to help someone?'),
  ('open', 'What does home feel like, rather than look like?'),
  ('open', 'What''s something you''d love to be able to explain well?'),
  ('open', 'What do you reach for on a hard day?'),
  ('open', 'What''s a mistake that turned out well?'),
  ('open', 'What does a perfect evening alone look like?'),
  ('open', 'What makes you trust someone?'),
  ('open', 'What''s something you love that you rarely talk about?'),
  ('open', 'What''s an idea that changed how you see everyday things?'),
  ('open', 'How do you like to celebrate small wins?'),
  ('open', 'What''s a goal you have that has nothing to do with work?'),
  ('open', 'What''s something you appreciate more now than you used to?'),
  ('open', 'What would you put in a letter to yourself a year from now?'),
  ('open', 'What part of your day feels most like yours?'),
  ('open', 'What do you do when you can''t sleep?'),
  ('open', 'What''s a question you''ve been turning over lately?'),
  ('open', 'What kind of help is easiest for you to accept?'),
  ('open', 'What''s something your younger self would be surprised you enjoy?'),
  ('open', 'When do you feel most like yourself around other people?'),
  ('open', 'What do you find beautiful that others might overlook?'),
  ('open', 'What''s one thing that makes starting a task easier for you?'),
  ('open', 'What''s a story you love telling about something that happened to you?'),
  ('open', 'What does a good apology sound like to you?'),
  ('open', 'What''s something you''re patient about, and something you aren''t?'),
  ('open', 'What''s a time you felt really understood?'),
  ('open', 'What do you hope people feel after spending time with you?'),
  ('open', 'What''s a choice you made that you''d make again?'),
  ('open', 'What do you like about the way you think?'),
  ('open', 'What''s something you''d teach a group of strangers for an hour?'),
  ('open', 'What''s the best advice you''ve ignored, and why?'),
  ('open', 'Which do you value more: being understood or being left alone?'),
  ('open', 'What''s something you do that recharges you?'),
  ('open', 'What''s a small promise you keep to yourself?'),
  ('open', 'What''s a way you''ve grown that you''re quietly glad about?'),
  ('open', 'What does a good friendship feel like when you''re apart?'),
  ('open', 'What do you wish you had more time for?'),
  ('open', 'What''s something that always calms you down, almost instantly?'),
  ('open', 'What do you need from the people around you to do your best work?'),
  ('open', 'What''s a habit you''d like to grow, gently?'),
  ('open', 'What''s a moment this year you''d like to keep in a bottle?'),
  ('open', 'What makes a place feel safe to you?'),
  ('open', 'How do you make decisions when you can''t decide?'),
  ('open', 'What''s a strength of yours that took you a while to notice?'),
  ('open', 'What do you look for in a good evening with someone?'),
  ('open', 'What''s something you''re curious about right now?'),
  ('open', 'What would you like to get better at saying no to?'),
  ('deep', 'What do you hope stays the same about you, whatever changes?'),
  ('deep', 'What''s something you know now that you wish you''d known sooner?'),
  ('deep', 'When do you feel most at peace?'),
  ('deep', 'What does a meaningful life look like to you, in a sentence?'),
  ('deep', 'What''s a belief you hold that you''ve really tested?'),
  ('deep', 'What would you do differently if nobody were watching or judging?'),
  ('deep', 'What''s something you''re still learning to forgive yourself for, if you''d like to share?'),
  ('deep', 'What does being brave look like in your everyday life?'),
  ('deep', 'What''s a question you''d ask your future self?'),
  ('deep', 'Who are you when you''re not trying to be anything?'),
  ('deep', 'What''s a hope you don''t often say out loud?'),
  ('deep', 'What has quiet given you that noise never did?'),
  ('deep', 'What do you want to be remembered for by the people closest to you?'),
  ('deep', 'What''s something you''re slowly making peace with?'),
  ('deep', 'What makes you feel truly seen?'),
  ('deep', 'What would a kinder version of your inner voice say to you today?'),
  ('deep', 'What''s a turning point that looked small at the time?'),
  ('deep', 'What do you protect most in your life?'),
  ('deep', 'What''s something you''d like to stop apologising for?'),
  ('deep', 'What does enough mean to you?'),
  ('deep', 'What part of yourself took the longest to accept?'),
  ('deep', 'What would you like more courage for?'),
  ('deep', 'What does it feel like when you''re at your best?'),
  ('deep', 'What do you think you''re here to notice?'),
  ('deep', 'What''s a door you closed that you''re glad you did?'),
  ('deep', 'What''s something gentle you''d like to give yourself this year?'),
  ('deep', 'When did you last feel completely free?'),
  ('deep', 'What''s a feeling you''d like to have more often?'),
  ('deep', 'What do you wish someone had told you about being an adult?'),
  ('deep', 'What does connection feel like to you, when it''s real?'),
  ('deep', 'What would you tell someone who feels like they don''t fit in?'),
  ('deep', 'What''s a question you''d like to stop asking yourself?'),
  ('deep', 'What do you want your days to add up to?'),
  ('deep', 'What does love look like in small actions, for you?'),
  ('deep', 'What are you most grateful for that you didn''t choose?'),
  ('deep', 'What''s something about you that only shows over time?'),
  ('deep', 'What does it mean to you to be a good friend to yourself?'),
  ('deep', 'What''s a fear that has shrunk as you''ve grown?'),
  ('deep', 'What''s something you''d keep if you had to start your life over?'),
  ('deep', 'What kind of person do you want to be on your hardest days?'),
  ('deep', 'What does your ideal quiet future look like?'),
  ('deep', 'What''s a truth about yourself you''ve only recently put into words?'),
  ('deep', 'What has helped you most through change?'),
  ('deep', 'What do you think makes a person feel at home with someone?'),
  ('deep', 'What would you like to be more honest about?'),
  ('deep', 'What gives you hope, even on grey days?'),
  ('deep', 'What''s a part of your story you''d like to tell differently one day?'),
  ('deep', 'What do you most want to understand about other people?'),
  ('deep', 'What does a slow, good life look like for you?'),
  ('deep', 'What''s something you know about yourself that surprised you?'),
  ('deep', 'How do you want to feel when you look back on this year?'),
  ('deep', 'What do you carry with you from the people who shaped you?'),
  ('deep', 'What does it take for you to open up to someone?'),
  ('deep', 'What is something you would like to begin again?'),
  ('deep', 'What would make you feel lighter right now?'),
  ('deep', 'What does belonging mean to you?'),
  ('deep', 'What would you write in a bottle for a stranger who needs it?'),
  ('deep', 'What''s a small way you''d like to change the world around you?'),
  ('deep', 'What do you think the sea would say about you?'),
  ('deep', 'What are you quietly building, in your life or in yourself?');


-- ─── grants ─────────────────────────────────────────────────────────────────
REVOKE EXECUTE ON FUNCTION
  public.table_spec(TEXT), public.wake_members(TEXT, UUID, UUID), public.room_live(public.rooms),
  public.begin_room(UUID), public.deep_water_drawer(UUID), public.deep_water_settled(UUID),
  public.find_table(TEXT), public.begin_table(UUID), public.draw_card(UUID, TEXT), public.answer_card(UUID, TEXT)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION
  public.find_table(TEXT), public.begin_table(UUID), public.draw_card(UUID, TEXT), public.answer_card(UUID, TEXT)
TO authenticated;
