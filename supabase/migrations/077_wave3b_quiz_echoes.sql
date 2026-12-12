-- Migration 077: Wave 3b, play together (v3).
--
-- Quiz Against the Sea: rooms open at 20:00 and 21:00 in each member's own
--   time (doors 10 minutes early, close a minute after the start). Ten
--   questions, 30 seconds each, up to 6 people. Everyone picks; the team's
--   answer is the most-picked option (ties: the earliest pick). Preset
--   reactions only, no chat. The sea scores 7: reach it together.
-- Echoes: a slow chain of 4–6 people. The first draws a prompt, the next
--   describes that drawing in one line, the next draws the line, and so on;
--   24 hours a turn, skipped after that. Each drawing and line is screened
--   before the next person sees it; nobody sees anything else until the end,
--   when the whole reel goes to every Cabin. Echoes live in their own tables,
--   not rooms: a chain lasts days and must not end when its players join
--   another room.

-- ─── Quiz Against the Sea ───────────────────────────────────────────────────
ALTER TABLE public.rooms DROP CONSTRAINT IF EXISTS rooms_kind_check;
ALTER TABLE public.rooms ADD CONSTRAINT rooms_kind_check
  CHECK (kind IN ('quiet_shift', 'deep_water', 'chain_story', 'sand_drawing', 'tidy_tide',
                  'night_watch', 'blackout_tide', 'sea_shanty', 'constellation', 'quiz'));

CREATE TABLE public.quiz_questions (
  id      SERIAL PRIMARY KEY,
  topic   TEXT NOT NULL CHECK (topic IN ('sea_nature', 'words_books', 'world_history', 'food_music_art')),
  body    TEXT NOT NULL UNIQUE,
  options TEXT[] NOT NULL CHECK (cardinality(options) = 4),
  answer  SMALLINT NOT NULL CHECK (answer BETWEEN 0 AND 3),
  retired BOOLEAN NOT NULL DEFAULT FALSE
);
CREATE TABLE public.room_quiz (
  room_id     UUID NOT NULL REFERENCES public.rooms(id) ON DELETE CASCADE,
  seq         SMALLINT NOT NULL CHECK (seq BETWEEN 0 AND 9),
  question_id INT NOT NULL REFERENCES public.quiz_questions(id),
  PRIMARY KEY (room_id, seq)
);
CREATE TABLE public.quiz_picks (
  room_id UUID NOT NULL REFERENCES public.rooms(id) ON DELETE CASCADE,
  seq     SMALLINT NOT NULL,
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  choice  SMALLINT NOT NULL CHECK (choice BETWEEN 0 AND 3),
  at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (room_id, seq, user_id)
);

-- The member's next slot: 20:00 or 21:00 their time, today or tomorrow, until
-- a minute after it starts.
CREATE OR REPLACE FUNCTION public.quiz_next_slot(p_uid UUID)
RETURNS TIMESTAMPTZ
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT min(s) FROM (
    SELECT ((public.user_local_date(p_uid) + d) + make_interval(hours => h)) AT TIME ZONE z.tz AS s
    FROM (SELECT COALESCE((SELECT timezone FROM public.profiles WHERE id = p_uid), 'UTC') AS tz) z,
         generate_series(-1, 1) d, unnest(ARRAY[20, 21]) h) x
  WHERE s > now() - interval '1 minute';
$$;

-- Which question is up: 0–9, below 0 before the start, 10 once it's over.
CREATE OR REPLACE FUNCTION public.quiz_seq(r public.rooms)
RETURNS INTEGER
LANGUAGE sql
STABLE
SET search_path = public, pg_temp
AS $$
  SELECT floor(extract(epoch FROM now() - r.starts_at) / 30)::int;
$$;

-- The team's answer: the most-picked option; a tie goes to the earliest pick.
CREATE OR REPLACE FUNCTION public.quiz_team_choice(p_room UUID, p_seq INT)
RETURNS SMALLINT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT choice FROM public.quiz_picks WHERE room_id = p_room AND seq = p_seq
  GROUP BY choice ORDER BY count(*) DESC, min(at) LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.get_quiz()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid  UUID := public.gathering_member();
  slot TIMESTAMPTZ := public.quiz_next_slot(uid);
BEGIN
  RETURN jsonb_build_object(
    'next_slot', slot,
    'open', now() >= slot - interval '10 minutes',
    'here', (SELECT COALESCE(sum(public.room_headcount(r.id)), 0) FROM public.rooms r
             WHERE r.kind = 'quiz' AND r.starts_at = slot AND r.finished_at IS NULL));
END;
$$;

-- Take a seat at your slot's quiz (a new room once one has six).
CREATE OR REPLACE FUNCTION public.join_quiz()
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid    UUID := public.gathering_member();
  slot   TIMESTAMPTZ := public.quiz_next_slot(uid);
  v_room UUID;
BEGIN
  IF now() < slot - interval '10 minutes' THEN
    RAISE EXCEPTION 'not_yet' USING ERRCODE = '22023';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('quiz:' || slot::text));
  SELECT r.id INTO v_room FROM public.rooms r JOIN public.room_members m ON m.room_id = r.id
  WHERE r.kind = 'quiz' AND r.starts_at = slot AND m.user_id = uid AND m.left_at IS NULL;
  IF v_room IS NOT NULL THEN
    RETURN v_room;
  END IF;
  SELECT r.id INTO v_room FROM public.rooms r
  WHERE r.kind = 'quiz' AND r.starts_at = slot AND r.finished_at IS NULL AND public.room_headcount(r.id) < 6
  ORDER BY public.room_headcount(r.id) DESC, r.created_at LIMIT 1;
  IF v_room IS NULL THEN
    INSERT INTO public.rooms (kind, length_min, starts_at, ends_at, cap)
    VALUES ('quiz', 6, slot, slot + interval '330 seconds', 6) RETURNING id INTO v_room;
    INSERT INTO public.room_quiz (room_id, seq, question_id)
    SELECT v_room, (row_number() OVER () - 1)::smallint, q.id
    FROM (SELECT id FROM public.quiz_questions WHERE NOT retired ORDER BY random() LIMIT 10) q;
  END IF;
  PERFORM public.take_seat(uid, v_room);
  RETURN v_room;
END;
$$;

-- Pick for the question that's up (change your mind until its 30 seconds end).
CREATE OR REPLACE FUNCTION public.pick_quiz(p_room UUID, p_seq INT, p_choice INT)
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
  IF r.kind IS DISTINCT FROM 'quiz' OR p_seq IS DISTINCT FROM public.quiz_seq(r) OR p_seq NOT BETWEEN 0 AND 9
     OR NOT EXISTS (SELECT 1 FROM public.room_members WHERE room_id = p_room AND user_id = uid AND left_at IS NULL) THEN
    RAISE EXCEPTION 'not_now' USING ERRCODE = '22023';
  END IF;
  IF p_choice NOT BETWEEN 0 AND 3 THEN
    RAISE EXCEPTION 'bad_choice' USING ERRCODE = '22023';
  END IF;
  INSERT INTO public.quiz_picks (room_id, seq, user_id, choice) VALUES (p_room, p_seq, uid, p_choice)
  ON CONFLICT (room_id, seq, user_id) DO UPDATE SET choice = EXCLUDED.choice, at = clock_timestamp();
  PERFORM public.room_ping(p_room);
END;
$$;

-- A preset reaction (0–3) to the question that's up, at most every 5 seconds.
CREATE OR REPLACE FUNCTION public.react_quiz(p_room UUID, p_reaction INT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
  r   public.rooms%ROWTYPE;
  s   INT;
BEGIN
  SELECT * INTO r FROM public.rooms WHERE id = p_room;
  s := public.quiz_seq(r);
  IF r.kind IS DISTINCT FROM 'quiz' OR s NOT BETWEEN 0 AND 9 OR p_reaction NOT BETWEEN 0 AND 3
     OR NOT EXISTS (SELECT 1 FROM public.room_members WHERE room_id = p_room AND user_id = uid AND left_at IS NULL) THEN
    RAISE EXCEPTION 'not_now' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (SELECT 1 FROM public.room_lines WHERE room_id = p_room AND user_id = uid AND kind = 'preset'
             AND created_at > clock_timestamp() - interval '5 seconds') THEN
    RAISE EXCEPTION 'rate_limited' USING ERRCODE = '54000';
  END IF;
  INSERT INTO public.room_lines (room_id, user_id, kind, card_seq, turn) VALUES (p_room, uid, 'preset', p_reaction, s);
  PERFORM public.room_ping(p_room);
END;
$$;

-- ─── Echoes ─────────────────────────────────────────────────────────────────
CREATE TABLE public.echo_chains (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  prompt      TEXT NOT NULL,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  begun_at    TIMESTAMPTZ,
  finished_at TIMESTAMPTZ
);
CREATE TABLE public.echo_members (
  chain_id   UUID NOT NULL REFERENCES public.echo_chains(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  turn_order SMALLINT,
  joined_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (chain_id, user_id)
);
CREATE TABLE public.echo_turns (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  chain_id        UUID NOT NULL REFERENCES public.echo_chains(id) ON DELETE CASCADE,
  seq             SMALLINT NOT NULL,
  user_id         UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  kind            TEXT NOT NULL CHECK (kind IN ('draw', 'describe')),
  body            TEXT CHECK (char_length(body) BETWEEN 1 AND 140),
  strokes         JSONB,
  started_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  due_at          TIMESTAMPTZ NOT NULL,
  submitted_at    TIMESTAMPTZ,
  done_at         TIMESTAMPTZ,
  skipped         BOOLEAN NOT NULL DEFAULT FALSE,
  screen          TEXT CHECK (screen IN ('ok', 'held')),
  screen_reason   TEXT,
  screen_attempts SMALLINT NOT NULL DEFAULT 0,
  UNIQUE (chain_id, seq)
);
CREATE INDEX echo_turns_open_idx ON public.echo_turns (due_at) WHERE done_at IS NULL;
CREATE INDEX echo_members_user_idx ON public.echo_members (user_id);

-- Strokes as Sand Drawing keeps them: ≤60 strokes of 2–200 points in a
-- 1000×1000 box, colour 0–5. CASE keeps casts from running on non-numbers.
CREATE OR REPLACE FUNCTION public.echo_strokes_ok(p JSONB)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_typeof(p) = 'array' AND jsonb_array_length(p) BETWEEN 1 AND 60
     AND NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(p) s
       WHERE NOT CASE WHEN jsonb_typeof(s) = 'object' AND jsonb_typeof(s -> 'c') = 'number' AND jsonb_typeof(s -> 'p') = 'array'
                      THEN (s ->> 'c')::numeric IN (0, 1, 2, 3, 4, 5) AND jsonb_array_length(s -> 'p') BETWEEN 2 AND 200
                      ELSE FALSE END
          OR EXISTS (
            SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(s -> 'p') = 'array' THEN s -> 'p' ELSE '[]'::jsonb END) q
            WHERE NOT CASE WHEN jsonb_typeof(q) = 'array' AND jsonb_array_length(q) = 2
                             AND jsonb_typeof(q -> 0) = 'number' AND jsonb_typeof(q -> 1) = 'number'
                           THEN (q ->> 0)::numeric BETWEEN 0 AND 1000 AND (q ->> 1)::numeric BETWEEN 0 AND 1000
                           ELSE FALSE END));
$$;

-- Ask the screen about a submitted turn: drawings to screen-drawing, lines to screen-bottle.
CREATE OR REPLACE FUNCTION public.echo_request_screen(p_turn UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_url  TEXT;
  v_key  TEXT;
  v_kind TEXT := (SELECT kind FROM public.echo_turns WHERE id = p_turn);
BEGIN
  SELECT c.supabase_url, c.service_role_key INTO v_url, v_key FROM public._notify_config() c;
  IF v_url IS NOT NULL AND v_key IS NOT NULL THEN
    PERFORM net.http_post(
      url     := v_url || CASE WHEN v_kind = 'draw' THEN '/functions/v1/screen-drawing' ELSE '/functions/v1/screen-bottle' END,
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_key),
      body    := CASE WHEN v_kind = 'draw' THEN jsonb_build_object('echo_turn_id', p_turn)
                      ELSE jsonb_build_object('table', 'echo_turns', 'id', p_turn) END);
  END IF;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'echo_request_screen(%): %', p_turn, SQLERRM;
END;
$$;

-- Tell a player it's their turn (push only; the page shows it too).
CREATE OR REPLACE FUNCTION public.echo_notify(p_uid UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_url TEXT;
  v_key TEXT;
BEGIN
  SELECT c.supabase_url, c.service_role_key INTO v_url, v_key FROM public._notify_config() c;
  IF v_url IS NOT NULL AND v_key IS NOT NULL AND public.battery_of(p_uid) <> 'low' THEN
    PERFORM net.http_post(
      url     := v_url || '/functions/v1/push-gathering',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_key),
      body    := jsonb_build_object('kind', 'echo_turn', 'user_ids', jsonb_build_array(p_uid)));
  END IF;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'echo_notify: %', SQLERRM;
END;
$$;

-- After a turn is done (passed or skipped): the next player gets 24 hours, or
-- the chain ends. They respond to the last thing that passed the screen.
CREATE OR REPLACE FUNCTION public.echo_next(p_chain UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  last_order SMALLINT;
  nxt        public.echo_members%ROWTYPE;
  last_kind  TEXT;
BEGIN
  SELECT m.turn_order INTO last_order FROM public.echo_turns t
  JOIN public.echo_members m ON m.chain_id = t.chain_id AND m.user_id = t.user_id
  WHERE t.chain_id = p_chain ORDER BY t.seq DESC LIMIT 1;
  -- A player who left mid-chain has no row: their order is gone, so look at the turn's own order.
  IF last_order IS NULL THEN
    last_order := (SELECT count(*) - 1 FROM public.echo_turns WHERE chain_id = p_chain);
  END IF;
  SELECT * INTO nxt FROM public.echo_members
  WHERE chain_id = p_chain AND turn_order > last_order ORDER BY turn_order LIMIT 1;
  IF nxt.user_id IS NULL THEN
    UPDATE public.echo_chains SET finished_at = now() WHERE id = p_chain AND finished_at IS NULL;
    RETURN;
  END IF;
  SELECT kind INTO last_kind FROM public.echo_turns
  WHERE chain_id = p_chain AND done_at IS NOT NULL AND NOT skipped AND screen = 'ok' ORDER BY seq DESC LIMIT 1;
  INSERT INTO public.echo_turns (chain_id, seq, user_id, kind, due_at)
  VALUES (p_chain, (SELECT COALESCE(max(seq), -1) + 1 FROM public.echo_turns WHERE chain_id = p_chain), nxt.user_id,
          CASE WHEN last_kind = 'draw' THEN 'describe' ELSE 'draw' END, now() + interval '24 hours');
  PERFORM public.echo_notify(nxt.user_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.echo_begin(p_chain UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  first UUID;
BEGIN
  UPDATE public.echo_members m SET turn_order = o.n - 1
  FROM (SELECT user_id, row_number() OVER (ORDER BY joined_at) AS n FROM public.echo_members WHERE chain_id = p_chain) o
  WHERE m.chain_id = p_chain AND m.user_id = o.user_id;
  UPDATE public.echo_chains SET begun_at = now() WHERE id = p_chain;
  SELECT user_id INTO first FROM public.echo_members WHERE chain_id = p_chain AND turn_order = 0;
  INSERT INTO public.echo_turns (chain_id, seq, user_id, kind, due_at) VALUES (p_chain, 0, first, 'draw', now() + interval '24 hours');
  PERFORM public.echo_notify(first);
END;
$$;

-- Join a chain (one unfinished chain at a time): a waiting one first, then a
-- running one with a seat left (you go last), else a new one. Four begin it.
CREATE OR REPLACE FUNCTION public.join_echoes()
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid     UUID := public.gathering_member();
  v_chain UUID;
  c       public.echo_chains%ROWTYPE;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('echoes'));
  SELECT m.chain_id INTO v_chain FROM public.echo_members m JOIN public.echo_chains e ON e.id = m.chain_id
  WHERE m.user_id = uid AND e.finished_at IS NULL;
  IF v_chain IS NOT NULL THEN
    RETURN v_chain;
  END IF;
  SELECT e.id INTO v_chain FROM public.echo_chains e
  WHERE e.finished_at IS NULL AND e.created_at > now() - interval '3 days'
    AND (SELECT count(*) FROM public.echo_members WHERE chain_id = e.id) < 6
    AND NOT EXISTS (SELECT 1 FROM public.echo_turns t WHERE t.chain_id = e.id AND t.user_id = uid)
  ORDER BY e.begun_at IS NULL DESC, e.created_at LIMIT 1;
  IF v_chain IS NULL THEN
    INSERT INTO public.echo_chains (prompt) VALUES ((SELECT body FROM public.sand_prompts ORDER BY random() LIMIT 1))
    RETURNING id INTO v_chain;
  END IF;
  SELECT * INTO c FROM public.echo_chains WHERE id = v_chain;
  INSERT INTO public.echo_members (chain_id, user_id, turn_order)
  VALUES (v_chain, uid, CASE WHEN c.begun_at IS NOT NULL
                             THEN (SELECT max(turn_order) + 1 FROM public.echo_members WHERE chain_id = v_chain) END);
  IF c.begun_at IS NULL AND (SELECT count(*) FROM public.echo_members WHERE chain_id = v_chain) >= 4 THEN
    PERFORM public.echo_begin(v_chain);
  END IF;
  RETURN v_chain;
END;
$$;

-- Your open turn in a chain, if any (for submitting).
CREATE OR REPLACE FUNCTION public.echo_my_turn(p_chain UUID, p_uid UUID)
RETURNS public.echo_turns
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT * FROM public.echo_turns
  WHERE chain_id = p_chain AND user_id = p_uid AND done_at IS NULL AND due_at > now()
    AND (submitted_at IS NULL OR screen = 'held');
$$;

CREATE OR REPLACE FUNCTION public.submit_echo_drawing(p_chain UUID, p_strokes JSONB)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
  t   public.echo_turns%ROWTYPE := public.echo_my_turn(p_chain, uid);
BEGIN
  IF t.id IS NULL OR t.kind <> 'draw' THEN
    RAISE EXCEPTION 'not_your_turn' USING ERRCODE = '22023';
  END IF;
  IF NOT public.echo_strokes_ok(p_strokes) THEN
    RAISE EXCEPTION 'bad_strokes' USING ERRCODE = '22023';
  END IF;
  UPDATE public.echo_turns SET strokes = p_strokes, submitted_at = now(), screen = NULL, screen_reason = NULL, screen_attempts = 0
  WHERE id = t.id;
  PERFORM public.echo_request_screen(t.id);
END;
$$;

CREATE OR REPLACE FUNCTION public.submit_echo_line(p_chain UUID, p_body TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid  UUID := public.gathering_member();
  t    public.echo_turns%ROWTYPE := public.echo_my_turn(p_chain, uid);
  v_body TEXT := btrim(regexp_replace(COALESCE(p_body, ''), '\s+', ' ', 'g'));
BEGIN
  IF t.id IS NULL OR t.kind <> 'describe' THEN
    RAISE EXCEPTION 'not_your_turn' USING ERRCODE = '22023';
  END IF;
  IF v_body = '' OR char_length(v_body) > 140 THEN
    RAISE EXCEPTION 'bad_length' USING ERRCODE = '22001';
  END IF;
  IF public.violates_blocklist(v_body) THEN
    RAISE EXCEPTION 'blocked_content' USING ERRCODE = '22023';
  END IF;
  UPDATE public.echo_turns SET body = v_body, submitted_at = now(), screen = NULL, screen_reason = NULL, screen_attempts = 0
  WHERE id = t.id;
  PERFORM public.echo_request_screen(t.id);
END;
$$;

-- Step away from a chain: before your turn you just leave; during it, it's skipped.
CREATE OR REPLACE FUNCTION public.leave_echoes(p_chain UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := auth.uid();
  t   public.echo_turns%ROWTYPE;
BEGIN
  SELECT * INTO t FROM public.echo_turns WHERE chain_id = p_chain AND user_id = uid AND done_at IS NULL;
  IF t.id IS NOT NULL THEN
    UPDATE public.echo_turns SET done_at = now(), skipped = TRUE WHERE id = t.id;
    PERFORM public.echo_next(p_chain);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.echo_turns WHERE chain_id = p_chain AND user_id = uid) THEN
    DELETE FROM public.echo_members WHERE chain_id = p_chain AND user_id = uid;
  END IF;
END;
$$;

-- Every 15 minutes: skip turns past 24 hours, re-ask the screen about stuck
-- turns (held for review after 6 tries), dissolve chains that never began.
CREATE OR REPLACE FUNCTION public.advance_echoes()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  t   RECORD;
  v_n INTEGER := 0;
BEGIN
  FOR t IN
    UPDATE public.echo_turns SET done_at = now(), skipped = TRUE
    WHERE done_at IS NULL AND due_at <= now()
    RETURNING chain_id
  LOOP
    PERFORM public.echo_next(t.chain_id);
    v_n := v_n + 1;
  END LOOP;
  UPDATE public.echo_turns SET screen = 'held', screen_reason = 'review'
  WHERE done_at IS NULL AND submitted_at < now() - interval '5 minutes' AND screen IS NULL AND screen_attempts >= 6;
  FOR t IN
    UPDATE public.echo_turns SET screen_attempts = screen_attempts + 1
    WHERE done_at IS NULL AND submitted_at < now() - interval '5 minutes' AND screen IS NULL AND screen_attempts < 6
    RETURNING id
  LOOP
    PERFORM public.echo_request_screen(t.id);
  END LOOP;
  UPDATE public.echo_chains SET finished_at = now()
  WHERE begun_at IS NULL AND finished_at IS NULL AND created_at < now() - interval '3 days';
  RETURN v_n;
END;
$$;

-- A turn as others may see it: passed, never skipped.
CREATE OR REPLACE FUNCTION public.echo_item(t public.echo_turns)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object('kind', t.kind, 'body', t.body, 'strokes', t.strokes,
    'alias', (SELECT alias FROM public.member_profiles WHERE user_id = t.user_id));
$$;

-- Your chains: the one thing to respond to on your turn; the reel once it's over.
CREATE OR REPLACE FUNCTION public.get_echoes()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
BEGIN
  RETURN COALESCE((
    SELECT jsonb_agg(x.j ORDER BY x.at DESC) FROM (
      SELECT e.created_at AS at, jsonb_build_object(
        'id', e.id, 'begun', e.begun_at IS NOT NULL, 'finished', e.finished_at IS NOT NULL,
        'players', (SELECT count(*) FROM public.echo_members WHERE chain_id = e.id),
        'turns_done', (SELECT count(*) FROM public.echo_turns WHERE chain_id = e.id AND done_at IS NOT NULL),
        'my_turn', (
          SELECT jsonb_build_object(
            'kind', t.kind, 'due_at', t.due_at,
            'state', CASE WHEN t.submitted_at IS NULL THEN 'open' WHEN t.screen IS NULL THEN 'pending' ELSE t.screen END,
            'reason', t.screen_reason, 'body', t.body, 'strokes', t.strokes,
            'respond_to', COALESCE((
              SELECT jsonb_build_object('kind', p.kind, 'body', p.body, 'strokes', p.strokes)
              FROM public.echo_turns p
              WHERE p.chain_id = e.id AND p.seq < t.seq AND p.done_at IS NOT NULL AND NOT p.skipped AND p.screen = 'ok'
              ORDER BY p.seq DESC LIMIT 1),
              jsonb_build_object('kind', 'prompt', 'body', e.prompt)))
          FROM public.echo_turns t WHERE t.chain_id = e.id AND t.user_id = uid AND t.done_at IS NULL),
        'my_turn_done', EXISTS (SELECT 1 FROM public.echo_turns t WHERE t.chain_id = e.id AND t.user_id = uid AND t.done_at IS NOT NULL),
        'reel', CASE WHEN e.finished_at IS NOT NULL THEN jsonb_build_object(
          'prompt', e.prompt,
          'items', COALESCE((SELECT jsonb_agg(public.echo_item(t) ORDER BY t.seq) FROM public.echo_turns t
                             WHERE t.chain_id = e.id AND NOT t.skipped AND t.screen = 'ok'), '[]'::jsonb)) END) AS j
      FROM public.echo_chains e JOIN public.echo_members m ON m.chain_id = e.id AND m.user_id = uid
      WHERE e.finished_at IS NULL OR e.finished_at > now() - interval '30 days') x),
    '[]'::jsonb);
END;
$$;

-- ─── the quiz bank (supabase/seed-data/quiz/build.py; reviewed by the user) ───
INSERT INTO public.quiz_questions (topic, body, options, answer) VALUES
  ($q$sea_nature$q$, $q$What is the largest animal ever known to have lived?$q$, ARRAY[$q$Blue whale$q$, $q$Whale shark$q$, $q$African elephant$q$, $q$Argentinosaurus$q$], 0),
  ($q$sea_nature$q$, $q$How many hearts does an octopus have?$q$, ARRAY[$q$Four$q$, $q$Two$q$, $q$Three$q$, $q$One$q$], 2),
  ($q$sea_nature$q$, $q$What colour is an octopus's blood?$q$, ARRAY[$q$Red$q$, $q$Green$q$, $q$Blue$q$, $q$Clear$q$], 2),
  ($q$sea_nature$q$, $q$Which ocean is the largest?$q$, ARRAY[$q$Atlantic$q$, $q$Pacific$q$, $q$Southern$q$, $q$Indian$q$], 1),
  ($q$sea_nature$q$, $q$What is the deepest known point in the ocean?$q$, ARRAY[$q$Tonga Deep$q$, $q$Puerto Rico Trench$q$, $q$Java Trench$q$, $q$Challenger Deep$q$], 3),
  ($q$sea_nature$q$, $q$Which trench contains the Challenger Deep?$q$, ARRAY[$q$Mariana Trench$q$, $q$Peru-Chile Trench$q$, $q$Aleutian Trench$q$, $q$Kermadec Trench$q$], 0),
  ($q$sea_nature$q$, $q$Roughly how much of Earth's surface is covered by ocean?$q$, ARRAY[$q$About 60%$q$, $q$About 71%$q$, $q$About 50%$q$, $q$About 85%$q$], 1),
  ($q$sea_nature$q$, $q$What do you call a group of whales?$q$, ARRAY[$q$A gaggle$q$, $q$A pod$q$, $q$A school$q$, $q$A herd$q$], 1),
  ($q$sea_nature$q$, $q$What do you call a group of jellyfish?$q$, ARRAY[$q$A smack$q$, $q$A flock$q$, $q$A pride$q$, $q$A murder$q$], 0),
  ($q$sea_nature$q$, $q$Which fish is famous for males carrying the young?$q$, ARRAY[$q$Clownfish$q$, $q$Cod$q$, $q$Salmon$q$, $q$Seahorse$q$], 3),
  ($q$sea_nature$q$, $q$What gas do plants take in from the air to make food?$q$, ARRAY[$q$Nitrogen$q$, $q$Carbon dioxide$q$, $q$Helium$q$, $q$Oxygen$q$], 1),
  ($q$sea_nature$q$, $q$What is the process plants use to turn light into food?$q$, ARRAY[$q$Respiration$q$, $q$Osmosis$q$, $q$Fermentation$q$, $q$Photosynthesis$q$], 3),
  ($q$sea_nature$q$, $q$What causes the ocean's tides mostly?$q$, ARRAY[$q$Underwater volcanoes$q$, $q$The Moon's gravity$q$, $q$Earth's core$q$, $q$The wind$q$], 1),
  ($q$sea_nature$q$, $q$What is the name for a tide with the largest range, near full and new moon?$q$, ARRAY[$q$Neap tide$q$, $q$Spring tide$q$, $q$Rip tide$q$, $q$Slack tide$q$], 1),
  ($q$sea_nature$q$, $q$What is the name for a tide with the smallest range?$q$, ARRAY[$q$King tide$q$, $q$Ebb tide$q$, $q$Neap tide$q$, $q$Spring tide$q$], 2),
  ($q$sea_nature$q$, $q$Which bird is known for the longest yearly migration?$q$, ARRAY[$q$Albatross$q$, $q$Pelican$q$, $q$Arctic tern$q$, $q$Swallow$q$], 2),
  ($q$sea_nature$q$, $q$Which seabird has the largest wingspan?$q$, ARRAY[$q$Wandering albatross$q$, $q$Puffin$q$, $q$Herring gull$q$, $q$Brown pelican$q$], 0),
  ($q$sea_nature$q$, $q$What colourful bird is sometimes called a 'sea parrot'?$q$, ARRAY[$q$Macaw$q$, $q$Toucan$q$, $q$Puffin$q$, $q$Kingfisher$q$], 2),
  ($q$sea_nature$q$, $q$What are baby seals commonly called?$q$, ARRAY[$q$Cubs$q$, $q$Pups$q$, $q$Calves$q$, $q$Kits$q$], 1),
  ($q$sea_nature$q$, $q$What is a baby whale called?$q$, ARRAY[$q$A pup$q$, $q$A kid$q$, $q$A calf$q$, $q$A fry$q$], 2),
  ($q$sea_nature$q$, $q$What is the hardest natural substance?$q$, ARRAY[$q$Diamond$q$, $q$Quartz$q$, $q$Iron$q$, $q$Granite$q$], 0),
  ($q$sea_nature$q$, $q$Which planet is closest to the Sun?$q$, ARRAY[$q$Mercury$q$, $q$Venus$q$, $q$Mars$q$, $q$Earth$q$], 0),
  ($q$sea_nature$q$, $q$Which planet is known as the Red Planet?$q$, ARRAY[$q$Venus$q$, $q$Jupiter$q$, $q$Mars$q$, $q$Saturn$q$], 2),
  ($q$sea_nature$q$, $q$Which is the largest planet in our solar system?$q$, ARRAY[$q$Neptune$q$, $q$Earth$q$, $q$Jupiter$q$, $q$Saturn$q$], 2),
  ($q$sea_nature$q$, $q$Which planet has the most famous rings?$q$, ARRAY[$q$Venus$q$, $q$Saturn$q$, $q$Mercury$q$, $q$Mars$q$], 1),
  ($q$sea_nature$q$, $q$What is the name of our galaxy?$q$, ARRAY[$q$The Whirlpool$q$, $q$The Milky Way$q$, $q$Andromeda$q$, $q$Triangulum$q$], 1),
  ($q$sea_nature$q$, $q$Which star is closest to Earth?$q$, ARRAY[$q$Sirius$q$, $q$The Sun$q$, $q$Polaris$q$, $q$Proxima Centauri$q$], 1),
  ($q$sea_nature$q$, $q$Which star is often called the North Star?$q$, ARRAY[$q$Polaris$q$, $q$Vega$q$, $q$Sirius$q$, $q$Betelgeuse$q$], 0),
  ($q$sea_nature$q$, $q$What is the brightest star in the night sky?$q$, ARRAY[$q$Arcturus$q$, $q$Rigel$q$, $q$Sirius$q$, $q$Polaris$q$], 2),
  ($q$sea_nature$q$, $q$Which constellation is known as the Hunter?$q$, ARRAY[$q$Orion$q$, $q$Cygnus$q$, $q$Cassiopeia$q$, $q$Lyra$q$], 0),
  ($q$sea_nature$q$, $q$The Plough, or Big Dipper, is part of which constellation?$q$, ARRAY[$q$Bootes$q$, $q$Ursa Minor$q$, $q$Draco$q$, $q$Ursa Major$q$], 3),
  ($q$sea_nature$q$, $q$How long does light from the Sun take to reach Earth, roughly?$q$, ARRAY[$q$About 8 minutes$q$, $q$About 8 hours$q$, $q$About 1 minute$q$, $q$About 8 seconds$q$], 0),
  ($q$sea_nature$q$, $q$What is the Moon's pull on Earth that causes tides called?$q$, ARRAY[$q$Magnetism$q$, $q$Friction$q$, $q$Gravity$q$, $q$Inertia$q$], 2),
  ($q$sea_nature$q$, $q$How many days does the Moon take to go through its phases, roughly?$q$, ARRAY[$q$About 14$q$, $q$About 29.5$q$, $q$About 7$q$, $q$About 365$q$], 1),
  ($q$sea_nature$q$, $q$What is a moon that is growing larger each night called?$q$, ARRAY[$q$Waning$q$, $q$Eclipsed$q$, $q$Gibbous$q$, $q$Waxing$q$], 3),
  ($q$sea_nature$q$, $q$What do you call the lights in polar skies, also known as aurora?$q$, ARRAY[$q$Zodiacal glow$q$, $q$Will-o'-the-wisps$q$, $q$Northern and southern lights$q$, $q$St Elmo's fire$q$], 2),
  ($q$sea_nature$q$, $q$What makes a rainbow?$q$, ARRAY[$q$Sunlight on clouds only$q$, $q$Lightning$q$, $q$Light bending and reflecting in raindrops$q$, $q$Dust in the air$q$], 2),
  ($q$sea_nature$q$, $q$How many colours are traditionally named in a rainbow?$q$, ARRAY[$q$Nine$q$, $q$Six$q$, $q$Seven$q$, $q$Five$q$], 2),
  ($q$sea_nature$q$, $q$Which colour is on the outside of a primary rainbow?$q$, ARRAY[$q$Blue$q$, $q$Violet$q$, $q$Red$q$, $q$Green$q$], 2),
  ($q$sea_nature$q$, $q$What type of cloud is tall and can bring thunderstorms?$q$, ARRAY[$q$Cumulonimbus$q$, $q$Altostratus$q$, $q$Stratus$q$, $q$Cirrus$q$], 0),
  ($q$sea_nature$q$, $q$Which wispy, high clouds are made of ice crystals?$q$, ARRAY[$q$Cirrus$q$, $q$Cumulus$q$, $q$Stratus$q$, $q$Nimbostratus$q$], 0),
  ($q$sea_nature$q$, $q$What instrument measures air pressure?$q$, ARRAY[$q$Anemometer$q$, $q$Barometer$q$, $q$Hygrometer$q$, $q$Thermometer$q$], 1),
  ($q$sea_nature$q$, $q$What instrument measures wind speed?$q$, ARRAY[$q$Barometer$q$, $q$Seismometer$q$, $q$Anemometer$q$, $q$Altimeter$q$], 2),
  ($q$sea_nature$q$, $q$What scale describes wind force at sea from 0 to 12?$q$, ARRAY[$q$Richter scale$q$, $q$Mohs scale$q$, $q$Kelvin scale$q$, $q$Beaufort scale$q$], 3),
  ($q$sea_nature$q$, $q$On the Beaufort scale, what is force 12?$q$, ARRAY[$q$Gentle breeze$q$, $q$Gale$q$, $q$Hurricane force$q$, $q$Calm$q$], 2),
  ($q$sea_nature$q$, $q$What is a gentle, steady wind from the sea toward land called?$q$, ARRAY[$q$Sea breeze$q$, $q$Monsoon$q$, $q$Trade wind$q$, $q$Squall$q$], 0),
  ($q$sea_nature$q$, $q$Which winds blow steadily toward the equator and once carried sailing ships?$q$, ARRAY[$q$Trade winds$q$, $q$Westerlies$q$, $q$Polar easterlies$q$, $q$Doldrums$q$], 0),
  ($q$sea_nature$q$, $q$What were the calm, windless zones near the equator called by sailors?$q$, ARRAY[$q$The roaring forties$q$, $q$The horse latitudes only$q$, $q$The doldrums$q$, $q$The shallows$q$], 2),
  ($q$sea_nature$q$, $q$What are the strong westerly winds in the southern ocean called?$q$, ARRAY[$q$The Roaring Forties$q$, $q$The Mistral$q$, $q$The Trades$q$, $q$The Doldrums$q$], 0),
  ($q$sea_nature$q$, $q$Which ocean current warms north-west Europe?$q$, ARRAY[$q$The Gulf Stream$q$, $q$The Benguela Current$q$, $q$The Kuroshio$q$, $q$The Humboldt Current$q$], 0),
  ($q$sea_nature$q$, $q$What is the saltiest large body of water you can easily float in, between Israel and Jordan?$q$, ARRAY[$q$The Dead Sea$q$, $q$Lake Victoria$q$, $q$The Red Sea$q$, $q$The Caspian Sea$q$], 0),
  ($q$sea_nature$q$, $q$What is the largest coral reef system in the world?$q$, ARRAY[$q$The Red Sea reefs$q$, $q$The Great Barrier Reef$q$, $q$The Belize Barrier Reef$q$, $q$The Florida Reef$q$], 1),
  ($q$sea_nature$q$, $q$Coral reefs are built by tiny animals called what?$q$, ARRAY[$q$Sea urchins$q$, $q$Polyps$q$, $q$Barnacles$q$, $q$Krill$q$], 1),
  ($q$sea_nature$q$, $q$What tiny shrimp-like animals are a main food of many whales?$q$, ARRAY[$q$Barnacles$q$, $q$Krill$q$, $q$Mussels$q$, $q$Sea lice$q$], 1),
  ($q$sea_nature$q$, $q$Which whale is known for its long, complex songs?$q$, ARRAY[$q$Sperm whale$q$, $q$Beluga$q$, $q$Humpback whale$q$, $q$Narwhal$q$], 2),
  ($q$sea_nature$q$, $q$Which whale has a long spiral tusk?$q$, ARRAY[$q$Orca$q$, $q$Narwhal$q$, $q$Minke$q$, $q$Beluga$q$], 1),
  ($q$sea_nature$q$, $q$Which white whale is sometimes called the sea canary?$q$, ARRAY[$q$Grey whale$q$, $q$Narwhal$q$, $q$Beluga$q$, $q$Fin whale$q$], 2),
  ($q$sea_nature$q$, $q$What is the largest toothed whale?$q$, ARRAY[$q$Orca$q$, $q$Sperm whale$q$, $q$Blue whale$q$, $q$Beluga$q$], 1),
  ($q$sea_nature$q$, $q$Orcas are also known as what?$q$, ARRAY[$q$Right whales$q$, $q$Killer whales$q$, $q$Pilot whales$q$, $q$Bowheads$q$], 1),
  ($q$sea_nature$q$, $q$What kind of animal is a dolphin?$q$, ARRAY[$q$A reptile$q$, $q$A fish$q$, $q$An amphibian$q$, $q$A mammal$q$], 3),
  ($q$sea_nature$q$, $q$How do whales and dolphins breathe?$q$, ARRAY[$q$Through a blowhole$q$, $q$Through their fins$q$, $q$Through their skin$q$, $q$Through gills$q$], 0),
  ($q$sea_nature$q$, $q$Which sea creature has no brain, no heart and no bones?$q$, ARRAY[$q$Squid$q$, $q$Octopus$q$, $q$Crab$q$, $q$Jellyfish$q$], 3),
  ($q$sea_nature$q$, $q$How many arms does a typical starfish have?$q$, ARRAY[$q$Five$q$, $q$Four$q$, $q$Eight$q$, $q$Six$q$], 0),
  ($q$sea_nature$q$, $q$What can many starfish do if they lose an arm?$q$, ARRAY[$q$Swim faster$q$, $q$Grow it back$q$, $q$Nothing at all$q$, $q$Change colour$q$], 1),
  ($q$sea_nature$q$, $q$Which crab lives in borrowed shells?$q$, ARRAY[$q$Blue crab$q$, $q$Fiddler crab$q$, $q$Hermit crab$q$, $q$Spider crab$q$], 2),
  ($q$sea_nature$q$, $q$Which animal is the fastest fish, often said to be?$q$, ARRAY[$q$Cod$q$, $q$Goldfish$q$, $q$Tuna$q$, $q$Sailfish$q$], 3),
  ($q$sea_nature$q$, $q$What do sea otters often do while they sleep?$q$, ARRAY[$q$Bury themselves in sand$q$, $q$Sing$q$, $q$Hold hands$q$, $q$Swim in circles$q$], 2),
  ($q$sea_nature$q$, $q$Which mammal uses a rock as a tool to open shells while floating on its back?$q$, ARRAY[$q$Walrus$q$, $q$Manatee$q$, $q$Sea otter$q$, $q$Seal$q$], 2),
  ($q$sea_nature$q$, $q$Which gentle sea mammal is sometimes called a sea cow?$q$, ARRAY[$q$Manatee$q$, $q$Sea lion$q$, $q$Elephant seal$q$, $q$Walrus$q$], 0),
  ($q$sea_nature$q$, $q$What do walruses use their long tusks for, among other things?$q$, ARRAY[$q$Hauling themselves onto ice$q$, $q$Digging tunnels$q$, $q$Catching birds$q$, $q$Swimming faster$q$], 0),
  ($q$sea_nature$q$, $q$Which reptile returns to the beach where it hatched to lay eggs?$q$, ARRAY[$q$Sea snake$q$, $q$Crocodile$q$, $q$Sea turtle$q$, $q$Iguana$q$], 2),
  ($q$sea_nature$q$, $q$Which is the largest species of turtle?$q$, ARRAY[$q$Leatherback$q$, $q$Green turtle$q$, $q$Loggerhead$q$, $q$Box turtle$q$], 0),
  ($q$sea_nature$q$, $q$What do green sea turtles mainly eat as adults?$q$, ARRAY[$q$Fish$q$, $q$Jellyfish only$q$, $q$Crabs$q$, $q$Seagrass and algae$q$], 3),
  ($q$sea_nature$q$, $q$Which shellfish can make pearls?$q$, ARRAY[$q$Shrimps$q$, $q$Oysters$q$, $q$Lobsters$q$, $q$Crabs$q$], 1),
  ($q$sea_nature$q$, $q$What colour is a cooked lobster usually?$q$, ARRAY[$q$Black$q$, $q$Blue$q$, $q$Red$q$, $q$Green$q$], 2),
  ($q$sea_nature$q$, $q$Which bird hovers and dives into water to catch fish and has a bright blue back?$q$, ARRAY[$q$Magpie$q$, $q$Wren$q$, $q$Robin$q$, $q$Kingfisher$q$], 3),
  ($q$sea_nature$q$, $q$Which long-legged bird stands very still in shallow water to fish?$q$, ARRAY[$q$Sparrow$q$, $q$Swift$q$, $q$Owl$q$, $q$Heron$q$], 3),
  ($q$sea_nature$q$, $q$Which flightless seabirds live mostly in the Southern Hemisphere?$q$, ARRAY[$q$Penguins$q$, $q$Cormorants$q$, $q$Gannets$q$, $q$Puffins$q$], 0),
  ($q$sea_nature$q$, $q$Which is the largest penguin?$q$, ARRAY[$q$King penguin$q$, $q$Little penguin$q$, $q$Adelie penguin$q$, $q$Emperor penguin$q$], 3),
  ($q$sea_nature$q$, $q$Which penguin parent keeps the egg warm on its feet through the Antarctic winter?$q$, ARRAY[$q$The father emperor penguin$q$, $q$No parent; it is buried$q$, $q$The mother gentoo$q$, $q$Both chinstrap parents in turns$q$], 0),
  ($q$sea_nature$q$, $q$Which tree's seeds are called acorns?$q$, ARRAY[$q$Birch$q$, $q$Beech$q$, $q$Ash$q$, $q$Oak$q$], 3),
  ($q$sea_nature$q$, $q$Which tree is known for its white peeling bark?$q$, ARRAY[$q$Oak$q$, $q$Silver birch$q$, $q$Cedar$q$, $q$Yew$q$], 1),
  ($q$sea_nature$q$, $q$Which tree has needle-like leaves and cones and stays green all year, usually?$q$, ARRAY[$q$Willow$q$, $q$Maple$q$, $q$Elm$q$, $q$Pine$q$], 3),
  ($q$sea_nature$q$, $q$What do you call trees that drop their leaves in autumn?$q$, ARRAY[$q$Coniferous$q$, $q$Perennial$q$, $q$Evergreen$q$, $q$Deciduous$q$], 3),
  ($q$sea_nature$q$, $q$Which is the tallest kind of tree on Earth?$q$, ARRAY[$q$Coast redwood$q$, $q$Eucalyptus$q$, $q$Oak$q$, $q$Baobab$q$], 0),
  ($q$sea_nature$q$, $q$Which flower turns its head to follow the sun when young?$q$, ARRAY[$q$Tulip$q$, $q$Daisy$q$, $q$Sunflower$q$, $q$Rose$q$], 2),
  ($q$sea_nature$q$, $q$Which insect makes honey?$q$, ARRAY[$q$Honeybee$q$, $q$Hornet$q$, $q$Ladybird$q$, $q$Wasp$q$], 0),
  ($q$sea_nature$q$, $q$How do honeybees tell each other where flowers are?$q$, ARRAY[$q$By colour changes$q$, $q$By drawing in wax$q$, $q$By dancing$q$, $q$By singing$q$], 2),
  ($q$sea_nature$q$, $q$What does a caterpillar become?$q$, ARRAY[$q$A beetle$q$, $q$A butterfly or moth$q$, $q$A dragonfly$q$, $q$A bee$q$], 1),
  ($q$sea_nature$q$, $q$What is a young frog called?$q$, ARRAY[$q$Cub$q$, $q$Kit$q$, $q$Tadpole$q$, $q$Fry$q$], 2),
  ($q$sea_nature$q$, $q$Which bird is known for its 'who-who' call at night?$q$, ARRAY[$q$Crow$q$, $q$Lark$q$, $q$Owl$q$, $q$Robin$q$], 2),
  ($q$sea_nature$q$, $q$Which bird is famous for singing at dawn and at night in old poems?$q$, ARRAY[$q$Duck$q$, $q$Nightingale$q$, $q$Pigeon$q$, $q$Crow$q$], 1),
  ($q$sea_nature$q$, $q$What is a group of crows called, traditionally?$q$, ARRAY[$q$A flock of stars$q$, $q$A murder$q$, $q$A charm$q$, $q$A parliament$q$], 1),
  ($q$sea_nature$q$, $q$What is a group of owls called, traditionally?$q$, ARRAY[$q$A pod$q$, $q$A parliament$q$, $q$A pride$q$, $q$A murder$q$], 1),
  ($q$sea_nature$q$, $q$What is a group of lions called?$q$, ARRAY[$q$A gaggle$q$, $q$A pride$q$, $q$A pack$q$, $q$A colony$q$], 1),
  ($q$sea_nature$q$, $q$Which animal sleeps hanging upside down?$q$, ARRAY[$q$Hedgehog$q$, $q$Squirrel$q$, $q$Bat$q$, $q$Owl$q$], 2),
  ($q$sea_nature$q$, $q$Which animal is famous for moving very slowly in trees?$q$, ARRAY[$q$Hare$q$, $q$Gibbon$q$, $q$Sloth$q$, $q$Cheetah$q$], 2),
  ($q$sea_nature$q$, $q$Which land animal is the fastest?$q$, ARRAY[$q$Horse$q$, $q$Lion$q$, $q$Greyhound$q$, $q$Cheetah$q$], 3),
  ($q$sea_nature$q$, $q$What is the largest living land animal?$q$, ARRAY[$q$Giraffe$q$, $q$Rhinoceros$q$, $q$Hippopotamus$q$, $q$African elephant$q$], 3),
  ($q$sea_nature$q$, $q$What is the tallest living animal?$q$, ARRAY[$q$Elephant$q$, $q$Ostrich$q$, $q$Camel$q$, $q$Giraffe$q$], 3),
  ($q$sea_nature$q$, $q$Which bird is the largest living bird?$q$, ARRAY[$q$Albatross$q$, $q$Condor$q$, $q$Ostrich$q$, $q$Emu$q$], 2),
  ($q$sea_nature$q$, $q$Which animal carries its baby in a pouch?$q$, ARRAY[$q$Deer$q$, $q$Kangaroo$q$, $q$Badger$q$, $q$Rabbit$q$], 1),
  ($q$sea_nature$q$, $q$What do pandas mainly eat?$q$, ARRAY[$q$Insects$q$, $q$Fish$q$, $q$Berries$q$, $q$Bamboo$q$], 3),
  ($q$sea_nature$q$, $q$What is the frozen form of water called?$q$, ARRAY[$q$Ice$q$, $q$Steam$q$, $q$Mist$q$, $q$Dew$q$], 0),
  ($q$sea_nature$q$, $q$At what temperature does pure water freeze, in Celsius?$q$, ARRAY[$q$4 degrees$q$, $q$10 degrees$q$, $q$-10 degrees$q$, $q$0 degrees$q$], 3),
  ($q$sea_nature$q$, $q$At sea level, at what temperature does water boil, in Celsius?$q$, ARRAY[$q$90 degrees$q$, $q$212 degrees$q$, $q$120 degrees$q$, $q$100 degrees$q$], 3),
  ($q$sea_nature$q$, $q$What is the water that forms on grass on cool mornings called?$q$, ARRAY[$q$Hail$q$, $q$Smog$q$, $q$Sleet$q$, $q$Dew$q$], 3),
  ($q$sea_nature$q$, $q$What is a large mass of ice floating in the sea called?$q$, ARRAY[$q$Glacier$q$, $q$Iceberg$q$, $q$Icicle$q$, $q$Floe pond$q$], 1),
  ($q$sea_nature$q$, $q$Roughly how much of an iceberg is hidden under water?$q$, ARRAY[$q$About 10%$q$, $q$About 50%$q$, $q$About 25%$q$, $q$About 90%$q$], 3),
  ($q$sea_nature$q$, $q$What is a slow river of ice on land called?$q$, ARRAY[$q$Glacier$q$, $q$Delta$q$, $q$Tundra$q$, $q$Fjord$q$], 0),
  ($q$sea_nature$q$, $q$What is a long, narrow sea inlet between steep cliffs, made by glaciers?$q$, ARRAY[$q$Delta$q$, $q$Lagoon$q$, $q$Atoll$q$, $q$Fjord$q$], 3),
  ($q$sea_nature$q$, $q$What is a ring-shaped coral island called?$q$, ARRAY[$q$Archipelago$q$, $q$Atoll$q$, $q$Isthmus$q$, $q$Peninsula$q$], 1),
  ($q$sea_nature$q$, $q$What is a group of islands called?$q$, ARRAY[$q$Archipelago$q$, $q$Cape$q$, $q$Atoll$q$, $q$Estuary$q$], 0),
  ($q$sea_nature$q$, $q$Where a river meets the sea, the wide mouth is called an…?$q$, ARRAY[$q$Estuary$q$, $q$Plateau$q$, $q$Moraine$q$, $q$Oasis$q$], 0),
  ($q$sea_nature$q$, $q$What is the sandy land built up where a river spreads out at its mouth, like the Nile's?$q$, ARRAY[$q$Canyon$q$, $q$Mesa$q$, $q$Delta$q$, $q$Dune$q$], 2),
  ($q$sea_nature$q$, $q$What is a shallow body of water cut off from the sea by a reef or sandbar?$q$, ARRAY[$q$Lagoon$q$, $q$Strait$q$, $q$Gulf$q$, $q$Sound$q$], 0),
  ($q$sea_nature$q$, $q$What is a narrow channel joining two seas called?$q$, ARRAY[$q$Cove$q$, $q$Bay$q$, $q$Strait$q$, $q$Isthmus$q$], 2),
  ($q$sea_nature$q$, $q$Which is the longest river in Africa?$q$, ARRAY[$q$The Congo$q$, $q$The Niger$q$, $q$The Zambezi$q$, $q$The Nile$q$], 3),
  ($q$sea_nature$q$, $q$Which river carries the most water in the world?$q$, ARRAY[$q$The Yangtze$q$, $q$The Nile$q$, $q$The Mississippi$q$, $q$The Amazon$q$], 3),
  ($q$sea_nature$q$, $q$Which is the highest mountain above sea level?$q$, ARRAY[$q$K2$q$, $q$Denali$q$, $q$Kilimanjaro$q$, $q$Mount Everest$q$], 3),
  ($q$sea_nature$q$, $q$What is molten rock called when it erupts from a volcano?$q$, ARRAY[$q$Pumice$q$, $q$Obsidian$q$, $q$Lava$q$, $q$Basalt dust$q$], 2),
  ($q$sea_nature$q$, $q$Which island country is known as the land of fire and ice?$q$, ARRAY[$q$Japan$q$, $q$Ireland$q$, $q$New Zealand$q$, $q$Iceland$q$], 3),
  ($q$sea_nature$q$, $q$What is the sound a cat makes when content?$q$, ARRAY[$q$Purring$q$, $q$Barking$q$, $q$Hooting$q$, $q$Bleating$q$], 0),
  ($q$sea_nature$q$, $q$What do bees collect from flowers to make honey?$q$, ARRAY[$q$Nectar$q$, $q$Sap$q$, $q$Pollen only$q$, $q$Dew$q$], 0),
  ($q$sea_nature$q$, $q$Which seaweed-like underwater forests grow off cold coasts, home to sea otters?$q$, ARRAY[$q$Moss fields$q$, $q$Mangroves$q$, $q$Reed beds$q$, $q$Kelp forests$q$], 3),
  ($q$sea_nature$q$, $q$Which trees grow in salty coastal water with roots above the mud?$q$, ARRAY[$q$Willows$q$, $q$Mangroves$q$, $q$Cedars$q$, $q$Birches$q$], 1),
  ($q$sea_nature$q$, $q$Glowing plankton that light up waves at night show what?$q$, ARRAY[$q$Static electricity$q$, $q$Phosphorus fire$q$, $q$Moonlight reflection only$q$, $q$Bioluminescence$q$], 3),
  ($q$words_books$q$, $q$Who wrote Moby-Dick?$q$, ARRAY[$q$Mark Twain$q$, $q$Herman Melville$q$, $q$Jules Verne$q$, $q$Jack London$q$], 1),
  ($q$words_books$q$, $q$What is the name of the captain in Moby-Dick?$q$, ARRAY[$q$Flint$q$, $q$Ahab$q$, $q$Nemo$q$, $q$Hook$q$], 1),
  ($q$words_books$q$, $q$What is the narrator's name in Moby-Dick?$q$, ARRAY[$q$Queequeg$q$, $q$Stubb$q$, $q$Ishmael$q$, $q$Starbuck$q$], 2),
  ($q$words_books$q$, $q$Who wrote Twenty Thousand Leagues Under the Sea?$q$, ARRAY[$q$H. G. Wells$q$, $q$Jules Verne$q$, $q$Herman Melville$q$, $q$Arthur Conan Doyle$q$], 1),
  ($q$words_books$q$, $q$What is the name of Captain Nemo's submarine?$q$, ARRAY[$q$Hispaniola$q$, $q$Endeavour$q$, $q$Pequod$q$, $q$Nautilus$q$], 3),
  ($q$words_books$q$, $q$Who wrote Treasure Island?$q$, ARRAY[$q$Daniel Defoe$q$, $q$Robert Louis Stevenson$q$, $q$Charles Dickens$q$, $q$Walter Scott$q$], 1),
  ($q$words_books$q$, $q$What is the name of the one-legged cook in Treasure Island?$q$, ARRAY[$q$Captain Flint$q$, $q$Long John Silver$q$, $q$Billy Bones$q$, $q$Ben Gunn$q$], 1),
  ($q$words_books$q$, $q$Who wrote Robinson Crusoe?$q$, ARRAY[$q$Samuel Richardson$q$, $q$Daniel Defoe$q$, $q$Henry Fielding$q$, $q$Jonathan Swift$q$], 1),
  ($q$words_books$q$, $q$Robinson Crusoe names his companion after a day of the week. Which?$q$, ARRAY[$q$Sunday$q$, $q$Tuesday$q$, $q$Monday$q$, $q$Friday$q$], 3),
  ($q$words_books$q$, $q$Who wrote The Old Man and the Sea?$q$, ARRAY[$q$John Steinbeck$q$, $q$F. Scott Fitzgerald$q$, $q$William Faulkner$q$, $q$Ernest Hemingway$q$], 3),
  ($q$words_books$q$, $q$Who wrote Walden?$q$, ARRAY[$q$Henry David Thoreau$q$, $q$Nathaniel Hawthorne$q$, $q$Ralph Waldo Emerson$q$, $q$Walt Whitman$q$], 0),
  ($q$words_books$q$, $q$Who wrote Leaves of Grass?$q$, ARRAY[$q$Walt Whitman$q$, $q$Robert Frost$q$, $q$Edgar Allan Poe$q$, $q$Emily Dickinson$q$], 0),
  ($q$words_books$q$, $q$Who wrote Pride and Prejudice?$q$, ARRAY[$q$Jane Austen$q$, $q$George Eliot$q$, $q$Mary Shelley$q$, $q$Charlotte Bronte$q$], 0),
  ($q$words_books$q$, $q$Who wrote Jane Eyre?$q$, ARRAY[$q$Emily Bronte$q$, $q$Anne Bronte$q$, $q$Jane Austen$q$, $q$Charlotte Bronte$q$], 3),
  ($q$words_books$q$, $q$Who wrote Wuthering Heights?$q$, ARRAY[$q$Elizabeth Gaskell$q$, $q$Charlotte Bronte$q$, $q$Jane Austen$q$, $q$Emily Bronte$q$], 3),
  ($q$words_books$q$, $q$Who wrote Frankenstein?$q$, ARRAY[$q$Ann Radcliffe$q$, $q$Bram Stoker$q$, $q$Mary Shelley$q$, $q$Percy Shelley$q$], 2),
  ($q$words_books$q$, $q$Who wrote Little Women?$q$, ARRAY[$q$Edith Wharton$q$, $q$Harriet Beecher Stowe$q$, $q$Louisa May Alcott$q$, $q$Willa Cather$q$], 2),
  ($q$words_books$q$, $q$Who wrote Alice's Adventures in Wonderland?$q$, ARRAY[$q$Lewis Carroll$q$, $q$Kenneth Grahame$q$, $q$J. M. Barrie$q$, $q$Edward Lear$q$], 0),
  ($q$words_books$q$, $q$In Alice in Wonderland, who is always late?$q$, ARRAY[$q$The Dormouse$q$, $q$The White Rabbit$q$, $q$The Mad Hatter$q$, $q$The Cheshire Cat$q$], 1),
  ($q$words_books$q$, $q$Which cat in Alice in Wonderland can vanish, leaving only its grin?$q$, ARRAY[$q$Dinah$q$, $q$The Caterpillar$q$, $q$The Cheshire Cat$q$, $q$The March Hare$q$], 2),
  ($q$words_books$q$, $q$Who wrote The Wind in the Willows?$q$, ARRAY[$q$Roald Dahl$q$, $q$Kenneth Grahame$q$, $q$A. A. Milne$q$, $q$Beatrix Potter$q$], 1),
  ($q$words_books$q$, $q$In The Wind in the Willows, which animal loves motor cars?$q$, ARRAY[$q$Mole$q$, $q$Toad$q$, $q$Badger$q$, $q$Ratty$q$], 1),
  ($q$words_books$q$, $q$Who wrote Peter Pan?$q$, ARRAY[$q$E. Nesbit$q$, $q$J. M. Barrie$q$, $q$Lewis Carroll$q$, $q$C. S. Lewis$q$], 1),
  ($q$words_books$q$, $q$What is the name of the fairy in Peter Pan?$q$, ARRAY[$q$Wendy$q$, $q$Nana$q$, $q$Tiger Lily$q$, $q$Tinker Bell$q$], 3),
  ($q$words_books$q$, $q$Who created Winnie-the-Pooh?$q$, ARRAY[$q$Kenneth Grahame$q$, $q$Enid Blyton$q$, $q$A. A. Milne$q$, $q$Beatrix Potter$q$], 2),
  ($q$words_books$q$, $q$Which gloomy donkey is Pooh's friend?$q$, ARRAY[$q$Rabbit$q$, $q$Piglet$q$, $q$Tigger$q$, $q$Eeyore$q$], 3),
  ($q$words_books$q$, $q$Who wrote The Hobbit?$q$, ARRAY[$q$J. R. R. Tolkien$q$, $q$T. H. White$q$, $q$C. S. Lewis$q$, $q$Philip Pullman$q$], 0),
  ($q$words_books$q$, $q$What is the name of the hobbit who goes on an adventure in The Hobbit?$q$, ARRAY[$q$Samwise Gamgee$q$, $q$Frodo Baggins$q$, $q$Bilbo Baggins$q$, $q$Peregrin Took$q$], 2),
  ($q$words_books$q$, $q$Who wrote The Lion, the Witch and the Wardrobe?$q$, ARRAY[$q$E. B. White$q$, $q$Roald Dahl$q$, $q$C. S. Lewis$q$, $q$J. R. R. Tolkien$q$], 2),
  ($q$words_books$q$, $q$What is the name of the lion in Narnia?$q$, ARRAY[$q$Simba$q$, $q$Mufasa$q$, $q$Leo$q$, $q$Aslan$q$], 3),
  ($q$words_books$q$, $q$Who wrote Charlotte's Web?$q$, ARRAY[$q$Beverly Cleary$q$, $q$E. B. White$q$, $q$Judy Blume$q$, $q$Roald Dahl$q$], 1),
  ($q$words_books$q$, $q$In Charlotte's Web, what kind of animal is Charlotte?$q$, ARRAY[$q$A spider$q$, $q$A pig$q$, $q$A goose$q$, $q$A rat$q$], 0),
  ($q$words_books$q$, $q$Who wrote The Secret Garden?$q$, ARRAY[$q$L. M. Montgomery$q$, $q$Frances Hodgson Burnett$q$, $q$Louisa May Alcott$q$, $q$Johanna Spyri$q$], 1),
  ($q$words_books$q$, $q$Who wrote Anne of Green Gables?$q$, ARRAY[$q$Frances Hodgson Burnett$q$, $q$Laura Ingalls Wilder$q$, $q$L. M. Montgomery$q$, $q$Margaret Laurence$q$], 2),
  ($q$words_books$q$, $q$Who wrote Heidi?$q$, ARRAY[$q$Selma Lagerlof$q$, $q$Hans Christian Andersen$q$, $q$Johanna Spyri$q$, $q$The Brothers Grimm$q$], 2),
  ($q$words_books$q$, $q$Who wrote The Little Mermaid fairy tale?$q$, ARRAY[$q$Hans Christian Andersen$q$, $q$Aesop$q$, $q$The Brothers Grimm$q$, $q$Charles Perrault$q$], 0),
  ($q$words_books$q$, $q$Which fable teller wrote The Tortoise and the Hare?$q$, ARRAY[$q$Aesop$q$, $q$Grimm$q$, $q$La Fontaine$q$, $q$Andersen$q$], 0),
  ($q$words_books$q$, $q$In The Tortoise and the Hare, who wins?$q$, ARRAY[$q$The hare$q$, $q$The tortoise$q$, $q$Nobody$q$, $q$They tie$q$], 1),
  ($q$words_books$q$, $q$Who wrote A Christmas Carol?$q$, ARRAY[$q$Charles Dickens$q$, $q$Anthony Trollope$q$, $q$William Thackeray$q$, $q$Thomas Hardy$q$], 0),
  ($q$words_books$q$, $q$What is the name of the miser in A Christmas Carol?$q$, ARRAY[$q$Bob Cratchit$q$, $q$Ebenezer Scrooge$q$, $q$Jacob Marley$q$, $q$Fagin$q$], 1),
  ($q$words_books$q$, $q$Who wrote Great Expectations?$q$, ARRAY[$q$Wilkie Collins$q$, $q$Charles Dickens$q$, $q$George Eliot$q$, $q$Thomas Hardy$q$], 1),
  ($q$words_books$q$, $q$Who wrote Middlemarch?$q$, ARRAY[$q$Virginia Woolf$q$, $q$George Eliot$q$, $q$George Sand$q$, $q$Elizabeth Gaskell$q$], 1),
  ($q$words_books$q$, $q$George Eliot was the pen name of which writer?$q$, ARRAY[$q$Mary Shelley$q$, $q$Mary Ann Evans$q$, $q$Harriet Martineau$q$, $q$Anne Bronte$q$], 1),
  ($q$words_books$q$, $q$Who wrote War and Peace?$q$, ARRAY[$q$Anton Chekhov$q$, $q$Leo Tolstoy$q$, $q$Fyodor Dostoevsky$q$, $q$Ivan Turgenev$q$], 1),
  ($q$words_books$q$, $q$Who wrote Don Quixote?$q$, ARRAY[$q$Federico Garcia Lorca$q$, $q$Gabriel Garcia Marquez$q$, $q$Miguel de Cervantes$q$, $q$Lope de Vega$q$], 2),
  ($q$words_books$q$, $q$What does Don Quixote famously fight, thinking they are giants?$q$, ARRAY[$q$Castles$q$, $q$Windmills$q$, $q$Trees$q$, $q$Ships$q$], 1),
  ($q$words_books$q$, $q$Who wrote The Odyssey, by tradition?$q$, ARRAY[$q$Ovid$q$, $q$Sophocles$q$, $q$Homer$q$, $q$Virgil$q$], 2),
  ($q$words_books$q$, $q$In The Odyssey, which island hero takes ten years to sail home?$q$, ARRAY[$q$Aeneas$q$, $q$Odysseus$q$, $q$Hector$q$, $q$Achilles$q$], 1),
  ($q$words_books$q$, $q$Who wrote Romeo and Juliet?$q$, ARRAY[$q$William Shakespeare$q$, $q$Christopher Marlowe$q$, $q$John Webster$q$, $q$Ben Jonson$q$], 0),
  ($q$words_books$q$, $q$In which Shakespeare play does a storm wreck a ship near Prospero's island?$q$, ARRAY[$q$Hamlet$q$, $q$Othello$q$, $q$The Tempest$q$, $q$Macbeth$q$], 2),
  ($q$words_books$q$, $q$Which Shakespeare character says 'To be, or not to be'?$q$, ARRAY[$q$Macbeth$q$, $q$Hamlet$q$, $q$King Lear$q$, $q$Romeo$q$], 1),
  ($q$words_books$q$, $q$Who wrote the poem 'The Road Not Taken'?$q$, ARRAY[$q$Walt Whitman$q$, $q$Robert Frost$q$, $q$Langston Hughes$q$, $q$T. S. Eliot$q$], 1),
  ($q$words_books$q$, $q$Who wrote the poem 'Hope is the thing with feathers'?$q$, ARRAY[$q$Elizabeth Bishop$q$, $q$Sylvia Plath$q$, $q$Christina Rossetti$q$, $q$Emily Dickinson$q$], 3),
  ($q$words_books$q$, $q$Who wrote 'The Rime of the Ancient Mariner'?$q$, ARRAY[$q$John Keats$q$, $q$William Wordsworth$q$, $q$Samuel Taylor Coleridge$q$, $q$Lord Byron$q$], 2),
  ($q$words_books$q$, $q$In The Rime of the Ancient Mariner, which bird does the mariner shoot?$q$, ARRAY[$q$A dove$q$, $q$A gull$q$, $q$A raven$q$, $q$An albatross$q$], 3),
  ($q$words_books$q$, $q$Who wrote 'I Wandered Lonely as a Cloud' about daffodils?$q$, ARRAY[$q$William Wordsworth$q$, $q$John Clare$q$, $q$Alfred Tennyson$q$, $q$Percy Shelley$q$], 0),
  ($q$words_books$q$, $q$Who wrote the poem 'The Raven'?$q$, ARRAY[$q$Edgar Allan Poe$q$, $q$Washington Irving$q$, $q$Herman Melville$q$, $q$Nathaniel Hawthorne$q$], 0),
  ($q$words_books$q$, $q$What does the raven keep saying in Poe's poem?$q$, ARRAY[$q$Remember$q$, $q$Forevermore$q$, $q$Goodnight$q$, $q$Nevermore$q$], 3),
  ($q$words_books$q$, $q$A haiku traditionally has how many lines?$q$, ARRAY[$q$Four$q$, $q$Three$q$, $q$Five$q$, $q$Fourteen$q$], 1),
  ($q$words_books$q$, $q$A sonnet traditionally has how many lines?$q$, ARRAY[$q$Sixteen$q$, $q$Twelve$q$, $q$Fourteen$q$, $q$Ten$q$], 2),
  ($q$words_books$q$, $q$Which Japanese poet is famous for the frog-and-pond haiku?$q$, ARRAY[$q$Yosa Buson$q$, $q$Murasaki Shikibu$q$, $q$Kobayashi Issa$q$, $q$Matsuo Basho$q$], 3),
  ($q$words_books$q$, $q$What is a word that reads the same backwards, like 'level'?$q$, ARRAY[$q$Homophone$q$, $q$Anagram$q$, $q$Acronym$q$, $q$Palindrome$q$], 3),
  ($q$words_books$q$, $q$What is a word made by rearranging another's letters, like 'listen' and 'silent'?$q$, ARRAY[$q$Palindrome$q$, $q$Pun$q$, $q$Anagram$q$, $q$Synonym$q$], 2),
  ($q$words_books$q$, $q$What is a word with the same meaning as another called?$q$, ARRAY[$q$Synonym$q$, $q$Antonym$q$, $q$Acronym$q$, $q$Homonym$q$], 0),
  ($q$words_books$q$, $q$What is a word with the opposite meaning called?$q$, ARRAY[$q$Antonym$q$, $q$Adverb$q$, $q$Pronoun$q$, $q$Synonym$q$], 0),
  ($q$words_books$q$, $q$What do we call words that sound alike but mean different things, like 'sea' and 'see'?$q$, ARRAY[$q$Similes$q$, $q$Antonyms$q$, $q$Palindromes$q$, $q$Homophones$q$], 3),
  ($q$words_books$q$, $q$What figure of speech compares using 'like' or 'as'?$q$, ARRAY[$q$Irony$q$, $q$Alliteration$q$, $q$Metaphor$q$, $q$Simile$q$], 3),
  ($q$words_books$q$, $q$'Sally sells sea shells' is an example of what?$q$, ARRAY[$q$Hyperbole$q$, $q$Alliteration$q$, $q$Onomatopoeia$q$, $q$Rhyme royal$q$], 1),
  ($q$words_books$q$, $q$What is a word that imitates a sound, like 'splash'?$q$, ARRAY[$q$Onomatopoeia$q$, $q$Euphemism$q$, $q$Oxymoron$q$, $q$Idiom$q$], 0),
  ($q$words_books$q$, $q$Which punctuation mark ends a question?$q$, ARRAY[$q$Semicolon$q$, $q$Full stop$q$, $q$Colon$q$, $q$Question mark$q$], 3),
  ($q$words_books$q$, $q$How many letters are in the English alphabet?$q$, ARRAY[$q$26$q$, $q$28$q$, $q$24$q$, $q$25$q$], 0),
  ($q$words_books$q$, $q$Which is the most common letter in written English?$q$, ARRAY[$q$S$q$, $q$E$q$, $q$T$q$, $q$A$q$], 1),
  ($q$words_books$q$, $q$What language did the word 'tea' reach English from, via Dutch traders?$q$, ARRAY[$q$Portuguese$q$, $q$Chinese (Hokkien)$q$, $q$Arabic$q$, $q$Hindi$q$], 1),
  ($q$words_books$q$, $q$The word 'ketchup' is thought to come from a word in which region's languages?$q$, ARRAY[$q$Scandinavia$q$, $q$Mexico$q$, $q$Russia$q$, $q$Southern China and South-east Asia$q$], 3),
  ($q$words_books$q$, $q$The word 'pyjamas' came into English from which language?$q$, ARRAY[$q$Spanish$q$, $q$French$q$, $q$Greek$q$, $q$Hindi/Urdu$q$], 3),
  ($q$words_books$q$, $q$The word 'shampoo' comes from a Hindi word meaning what?$q$, ARRAY[$q$Water$q$, $q$To press or massage$q$, $q$Soap$q$, $q$To wash hair$q$], 1),
  ($q$words_books$q$, $q$The word 'robot' comes from a Czech word meaning what?$q$, ARRAY[$q$Forced work$q$, $q$Machine$q$, $q$Metal man$q$, $q$Servant of kings$q$], 0),
  ($q$words_books$q$, $q$'Hygge', a cosy sense of comfort, comes from which language?$q$, ARRAY[$q$Danish$q$, $q$Dutch$q$, $q$German$q$, $q$Finnish$q$], 0),
  ($q$words_books$q$, $q$Which language has the most native speakers?$q$, ARRAY[$q$Spanish$q$, $q$English$q$, $q$Hindi$q$, $q$Mandarin Chinese$q$], 3),
  ($q$words_books$q$, $q$What is the official language of Brazil?$q$, ARRAY[$q$Portuguese$q$, $q$Brazilian$q$, $q$French$q$, $q$Spanish$q$], 0),
  ($q$words_books$q$, $q$Which alphabet is used to write Russian?$q$, ARRAY[$q$Latin$q$, $q$Greek$q$, $q$Cyrillic$q$, $q$Arabic$q$], 2),
  ($q$words_books$q$, $q$What does 'bonjour' mean in English?$q$, ARRAY[$q$Thank you$q$, $q$Good day / hello$q$, $q$Please$q$, $q$Goodbye$q$], 1),
  ($q$words_books$q$, $q$What does 'gracias' mean?$q$, ARRAY[$q$Sorry$q$, $q$Please$q$, $q$Hello$q$, $q$Thank you$q$], 3),
  ($q$words_books$q$, $q$What does 'danke' mean in German?$q$, ARRAY[$q$Thank you$q$, $q$Goodbye$q$, $q$Yes$q$, $q$Good night$q$], 0),
  ($q$words_books$q$, $q$What does 'arigato' mean in Japanese?$q$, ARRAY[$q$Thank you$q$, $q$Sorry$q$, $q$Goodbye$q$, $q$Hello$q$], 0),
  ($q$words_books$q$, $q$In sailing, what is the left side of a ship called?$q$, ARRAY[$q$Stern$q$, $q$Port$q$, $q$Starboard$q$, $q$Bow$q$], 1),
  ($q$words_books$q$, $q$In sailing, what is the right side of a ship called?$q$, ARRAY[$q$Aft$q$, $q$Port$q$, $q$Keel$q$, $q$Starboard$q$], 3),
  ($q$words_books$q$, $q$What is the front of a ship called?$q$, ARRAY[$q$Mast$q$, $q$Hull$q$, $q$Bow$q$, $q$Stern$q$], 2),
  ($q$words_books$q$, $q$What is the back of a ship called?$q$, ARRAY[$q$Deck$q$, $q$Bridge$q$, $q$Stern$q$, $q$Bow$q$], 2),
  ($q$words_books$q$, $q$What does 'to know the ropes' originally refer to?$q$, ARRAY[$q$Tying parcels$q$, $q$Circus acts$q$, $q$Climbing mountains$q$, $q$Knowing a sailing ship's rigging$q$], 3),
  ($q$words_books$q$, $q$What does the nautical phrase 'by and large' originally describe?$q$, ARRAY[$q$Rough seas$q$, $q$Large ships$q$, $q$Sailing near and off the wind$q$, $q$Big crews$q$], 2),
  ($q$words_books$q$, $q$A 'leeward' side is the side…?$q$, ARRAY[$q$Facing the wind$q$, $q$Nearest land$q$, $q$Facing the sun$q$, $q$Sheltered from the wind$q$], 3),
  ($q$words_books$q$, $q$What unit of speed is used at sea, one nautical mile per hour?$q$, ARRAY[$q$Fathom$q$, $q$League$q$, $q$Furlong$q$, $q$Knot$q$], 3),
  ($q$words_books$q$, $q$What depth unit, six feet, is used at sea?$q$, ARRAY[$q$Cable$q$, $q$Knot$q$, $q$League$q$, $q$Fathom$q$], 3),
  ($q$words_books$q$, $q$Who wrote The Little Prince?$q$, ARRAY[$q$Albert Camus$q$, $q$Victor Hugo$q$, $q$Jules Verne$q$, $q$Antoine de Saint-Exupery$q$], 3),
  ($q$words_books$q$, $q$In The Little Prince, what does the prince love on his tiny planet?$q$, ARRAY[$q$A volcano$q$, $q$A star$q$, $q$A rose$q$, $q$A lamp$q$], 2),
  ($q$words_books$q$, $q$Who wrote Les Miserables?$q$, ARRAY[$q$Emile Zola$q$, $q$Alexandre Dumas$q$, $q$Gustave Flaubert$q$, $q$Victor Hugo$q$], 3),
  ($q$words_books$q$, $q$Who wrote The Three Musketeers?$q$, ARRAY[$q$Alexandre Dumas$q$, $q$Victor Hugo$q$, $q$Honore de Balzac$q$, $q$Moliere$q$], 0),
  ($q$words_books$q$, $q$Who wrote Gulliver's Travels?$q$, ARRAY[$q$Henry Fielding$q$, $q$Laurence Sterne$q$, $q$Jonathan Swift$q$, $q$Daniel Defoe$q$], 2),
  ($q$words_books$q$, $q$In Gulliver's Travels, what is the land of tiny people called?$q$, ARRAY[$q$Brobdingnag$q$, $q$Lilliput$q$, $q$Laputa$q$, $q$Narnia$q$], 1),
  ($q$words_books$q$, $q$Who wrote The Jungle Book?$q$, ARRAY[$q$Joseph Conrad$q$, $q$Rudyard Kipling$q$, $q$E. M. Forster$q$, $q$H. Rider Haggard$q$], 1),
  ($q$words_books$q$, $q$In The Jungle Book, what kind of animal is Baloo?$q$, ARRAY[$q$A bear$q$, $q$A panther$q$, $q$A snake$q$, $q$A tiger$q$], 0),
  ($q$words_books$q$, $q$Who wrote Black Beauty?$q$, ARRAY[$q$Anna Sewell$q$, $q$Dodie Smith$q$, $q$Mary Norton$q$, $q$Enid Bagnold$q$], 0),
  ($q$words_books$q$, $q$Black Beauty is the story of which animal?$q$, ARRAY[$q$A dog$q$, $q$A crow$q$, $q$A cat$q$, $q$A horse$q$], 3),
  ($q$words_books$q$, $q$Who wrote The Call of the Wild?$q$, ARRAY[$q$Bret Harte$q$, $q$Herman Melville$q$, $q$Jack London$q$, $q$Mark Twain$q$], 2),
  ($q$words_books$q$, $q$Who wrote Adventures of Huckleberry Finn?$q$, ARRAY[$q$John Steinbeck$q$, $q$O. Henry$q$, $q$Mark Twain$q$, $q$Jack London$q$], 2),
  ($q$words_books$q$, $q$Mark Twain's pen name comes from a river call meaning what?$q$, ARRAY[$q$Port ahead$q$, $q$Turn left$q$, $q$Full steam$q$, $q$Two fathoms deep$q$], 3),
  ($q$words_books$q$, $q$Who wrote The Waves, a novel told in six voices?$q$, ARRAY[$q$Katherine Mansfield$q$, $q$D. H. Lawrence$q$, $q$E. M. Forster$q$, $q$Virginia Woolf$q$], 3),
  ($q$words_books$q$, $q$Who wrote To the Lighthouse?$q$, ARRAY[$q$Virginia Woolf$q$, $q$Muriel Spark$q$, $q$Daphne du Maurier$q$, $q$Iris Murdoch$q$], 0),
  ($q$words_books$q$, $q$Who wrote Rebecca, set at Manderley by the sea?$q$, ARRAY[$q$Daphne du Maurier$q$, $q$Virginia Woolf$q$, $q$Dorothy L. Sayers$q$, $q$Agatha Christie$q$], 0),
  ($q$words_books$q$, $q$Who created the detective Sherlock Holmes?$q$, ARRAY[$q$Arthur Conan Doyle$q$, $q$Edgar Allan Poe$q$, $q$Wilkie Collins$q$, $q$Agatha Christie$q$], 0),
  ($q$words_books$q$, $q$Who created the detective Hercule Poirot?$q$, ARRAY[$q$Dorothy L. Sayers$q$, $q$Ngaio Marsh$q$, $q$Agatha Christie$q$, $q$Arthur Conan Doyle$q$], 2),
  ($q$words_books$q$, $q$What is a library's system of numbering books by subject, invented by Melvil Dewey, called?$q$, ARRAY[$q$ISBN$q$, $q$Dewey Decimal System$q$, $q$Index card system$q$, $q$Library of Congress$q$], 1),
  ($q$words_books$q$, $q$What does ISBN stand for?$q$, ARRAY[$q$International Standard Book Number$q$, $q$Inter-Library Standard Book Note$q$, $q$Indexed Series Book Name$q$, $q$International Shelf Book Number$q$], 0),
  ($q$words_books$q$, $q$What is a person who loves books sometimes called?$q$, ARRAY[$q$Philatelist$q$, $q$Lepidopterist$q$, $q$Bibliophile$q$, $q$Numismatist$q$], 2),
  ($q$words_books$q$, $q$A word for the pleasant smell of rain on dry earth is…?$q$, ARRAY[$q$Petrichor$q$, $q$Ephemera$q$, $q$Halcyon$q$, $q$Solace$q$], 0),
  ($q$words_books$q$, $q$'Halcyon days' are days that are…?$q$, ARRAY[$q$Very cold$q$, $q$Calm and happy$q$, $q$Stormy$q$, $q$Very long$q$], 1),
  ($q$words_books$q$, $q$Which word means a feeling of longing for home?$q$, ARRAY[$q$Euphoria$q$, $q$Nostalgia$q$, $q$Serendipity$q$, $q$Ennui$q$], 1),
  ($q$words_books$q$, $q$Which word means a happy accident or lucky discovery?$q$, ARRAY[$q$Lethargy$q$, $q$Serendipity$q$, $q$Anomaly$q$, $q$Melancholy$q$], 1),
  ($q$words_books$q$, $q$What is a 'lighthouse keeper' also called, historically?$q$, ARRAY[$q$Coxswain$q$, $q$Bosun$q$, $q$Purser$q$, $q$Wickie$q$], 3),
  ($q$words_books$q$, $q$Who wrote The Snow Queen?$q$, ARRAY[$q$Oscar Wilde$q$, $q$Charles Perrault$q$, $q$The Brothers Grimm$q$, $q$Hans Christian Andersen$q$], 3),
  ($q$words_books$q$, $q$Who wrote The Happy Prince?$q$, ARRAY[$q$Charles Dickens$q$, $q$Lewis Carroll$q$, $q$Hans Christian Andersen$q$, $q$Oscar Wilde$q$], 3),
  ($q$world_history$q$, $q$What is the capital of Japan?$q$, ARRAY[$q$Kyoto$q$, $q$Hiroshima$q$, $q$Osaka$q$, $q$Tokyo$q$], 3),
  ($q$world_history$q$, $q$What is the capital of Australia?$q$, ARRAY[$q$Sydney$q$, $q$Canberra$q$, $q$Melbourne$q$, $q$Perth$q$], 1),
  ($q$world_history$q$, $q$What is the capital of Canada?$q$, ARRAY[$q$Toronto$q$, $q$Vancouver$q$, $q$Ottawa$q$, $q$Montreal$q$], 2),
  ($q$world_history$q$, $q$What is the capital of Iceland?$q$, ARRAY[$q$Nuuk$q$, $q$Oslo$q$, $q$Reykjavik$q$, $q$Helsinki$q$], 2),
  ($q$world_history$q$, $q$What is the capital of Norway?$q$, ARRAY[$q$Stockholm$q$, $q$Oslo$q$, $q$Bergen$q$, $q$Copenhagen$q$], 1),
  ($q$world_history$q$, $q$What is the capital of Portugal?$q$, ARRAY[$q$Porto$q$, $q$Madrid$q$, $q$Lisbon$q$, $q$Seville$q$], 2),
  ($q$world_history$q$, $q$What is the capital of Kenya?$q$, ARRAY[$q$Addis Ababa$q$, $q$Kampala$q$, $q$Mombasa$q$, $q$Nairobi$q$], 3),
  ($q$world_history$q$, $q$What is the capital of Peru?$q$, ARRAY[$q$Lima$q$, $q$Quito$q$, $q$Bogota$q$, $q$Cusco$q$], 0),
  ($q$world_history$q$, $q$What is the capital of New Zealand?$q$, ARRAY[$q$Christchurch$q$, $q$Dunedin$q$, $q$Auckland$q$, $q$Wellington$q$], 3),
  ($q$world_history$q$, $q$What is the capital of Egypt?$q$, ARRAY[$q$Cairo$q$, $q$Alexandria$q$, $q$Luxor$q$, $q$Giza$q$], 0),
  ($q$world_history$q$, $q$What is the capital of Morocco?$q$, ARRAY[$q$Fez$q$, $q$Marrakesh$q$, $q$Rabat$q$, $q$Casablanca$q$], 2),
  ($q$world_history$q$, $q$What is the capital of Scotland?$q$, ARRAY[$q$Aberdeen$q$, $q$Edinburgh$q$, $q$Glasgow$q$, $q$Inverness$q$], 1),
  ($q$world_history$q$, $q$What is the capital of Ireland?$q$, ARRAY[$q$Galway$q$, $q$Cork$q$, $q$Belfast$q$, $q$Dublin$q$], 3),
  ($q$world_history$q$, $q$What is the capital of Greece?$q$, ARRAY[$q$Athens$q$, $q$Thessaloniki$q$, $q$Corinth$q$, $q$Sparta$q$], 0),
  ($q$world_history$q$, $q$What is the capital of Vietnam?$q$, ARRAY[$q$Ho Chi Minh City$q$, $q$Hanoi$q$, $q$Da Nang$q$, $q$Hue$q$], 1),
  ($q$world_history$q$, $q$Which is the largest country by area?$q$, ARRAY[$q$United States$q$, $q$Russia$q$, $q$China$q$, $q$Canada$q$], 1),
  ($q$world_history$q$, $q$Which is the smallest country in the world?$q$, ARRAY[$q$Liechtenstein$q$, $q$Vatican City$q$, $q$Monaco$q$, $q$San Marino$q$], 1),
  ($q$world_history$q$, $q$Which continent is the Sahara Desert on?$q$, ARRAY[$q$South America$q$, $q$Australia$q$, $q$Africa$q$, $q$Asia$q$], 2),
  ($q$world_history$q$, $q$Which is the largest hot desert?$q$, ARRAY[$q$Sahara$q$, $q$Kalahari$q$, $q$Gobi$q$, $q$Mojave$q$], 0),
  ($q$world_history$q$, $q$Which is the coldest continent?$q$, ARRAY[$q$North America$q$, $q$Antarctica$q$, $q$Europe$q$, $q$Asia$q$], 1),
  ($q$world_history$q$, $q$How many continents are usually counted?$q$, ARRAY[$q$Seven$q$, $q$Five$q$, $q$Eight$q$, $q$Six$q$], 0),
  ($q$world_history$q$, $q$Which country is shaped like a boot?$q$, ARRAY[$q$Chile$q$, $q$Italy$q$, $q$Spain$q$, $q$Portugal$q$], 1),
  ($q$world_history$q$, $q$Which is the longest country from north to south?$q$, ARRAY[$q$Chile$q$, $q$Japan$q$, $q$Norway$q$, $q$Argentina$q$], 0),
  ($q$world_history$q$, $q$Which country is home to the city of Venice and its canals?$q$, ARRAY[$q$Belgium$q$, $q$Netherlands$q$, $q$France$q$, $q$Italy$q$], 3),
  ($q$world_history$q$, $q$Which city is known for its canals and bicycles in the Netherlands?$q$, ARRAY[$q$Copenhagen$q$, $q$Brussels$q$, $q$Amsterdam$q$, $q$Bruges$q$], 2),
  ($q$world_history$q$, $q$Which ancient wonder stood in the harbour of Alexandria?$q$, ARRAY[$q$The Mausoleum$q$, $q$The Hanging Gardens$q$, $q$The Colossus$q$, $q$The Lighthouse (Pharos)$q$], 3),
  ($q$world_history$q$, $q$Which is the only one of the Seven Wonders of the Ancient World still standing?$q$, ARRAY[$q$The Lighthouse of Alexandria$q$, $q$The Temple of Artemis$q$, $q$The Great Pyramid of Giza$q$, $q$The Colossus of Rhodes$q$], 2),
  ($q$world_history$q$, $q$Where is Machu Picchu?$q$, ARRAY[$q$Bolivia$q$, $q$Peru$q$, $q$Mexico$q$, $q$Chile$q$], 1),
  ($q$world_history$q$, $q$Where is the ancient city of Petra?$q$, ARRAY[$q$Turkey$q$, $q$Lebanon$q$, $q$Egypt$q$, $q$Jordan$q$], 3),
  ($q$world_history$q$, $q$Where is Angkor Wat?$q$, ARRAY[$q$Thailand$q$, $q$Myanmar$q$, $q$Laos$q$, $q$Cambodia$q$], 3),
  ($q$world_history$q$, $q$Where are the moai stone statues?$q$, ARRAY[$q$Hawaii$q$, $q$Easter Island$q$, $q$Tahiti$q$, $q$Fiji$q$], 1),
  ($q$world_history$q$, $q$Where is Stonehenge?$q$, ARRAY[$q$Wales$q$, $q$England$q$, $q$Ireland$q$, $q$Brittany$q$], 1),
  ($q$world_history$q$, $q$In which city is the Eiffel Tower?$q$, ARRAY[$q$Paris$q$, $q$Brussels$q$, $q$Lyon$q$, $q$Geneva$q$], 0),
  ($q$world_history$q$, $q$In which city is the Sydney Opera House?$q$, ARRAY[$q$Melbourne$q$, $q$Brisbane$q$, $q$Auckland$q$, $q$Sydney$q$], 3),
  ($q$world_history$q$, $q$Which city is known as the Big Apple?$q$, ARRAY[$q$Boston$q$, $q$New York$q$, $q$Chicago$q$, $q$Los Angeles$q$], 1),
  ($q$world_history$q$, $q$Which wall, visible across northern China, is famous worldwide?$q$, ARRAY[$q$The Western Wall$q$, $q$Hadrian's Wall$q$, $q$The Great Wall$q$, $q$The Berlin Wall$q$], 2),
  ($q$world_history$q$, $q$Who invented the telephone, by most accounts?$q$, ARRAY[$q$Guglielmo Marconi$q$, $q$Thomas Edison$q$, $q$Nikola Tesla$q$, $q$Alexander Graham Bell$q$], 3),
  ($q$world_history$q$, $q$Who is known for developing a long-lasting electric light bulb in 1879?$q$, ARRAY[$q$Alexander Graham Bell$q$, $q$Michael Faraday$q$, $q$James Watt$q$, $q$Thomas Edison$q$], 3),
  ($q$world_history$q$, $q$Who printed books with movable type in Europe around 1450?$q$, ARRAY[$q$Johannes Gutenberg$q$, $q$William Caxton$q$, $q$Leonardo da Vinci$q$, $q$Galileo$q$], 0),
  ($q$world_history$q$, $q$Which ancient people built pyramids at Giza?$q$, ARRAY[$q$Persians$q$, $q$Egyptians$q$, $q$Greeks$q$, $q$Romans$q$], 1),
  ($q$world_history$q$, $q$What writing system did ancient Egyptians use?$q$, ARRAY[$q$Hieroglyphs$q$, $q$Runes$q$, $q$Kanji$q$, $q$Cuneiform$q$], 0),
  ($q$world_history$q$, $q$Which stone helped scholars read Egyptian hieroglyphs?$q$, ARRAY[$q$The Kaaba stone$q$, $q$The Blarney Stone$q$, $q$The Moonstone$q$, $q$The Rosetta Stone$q$], 3),
  ($q$world_history$q$, $q$Who painted the Mona Lisa?$q$, ARRAY[$q$Leonardo da Vinci$q$, $q$Botticelli$q$, $q$Michelangelo$q$, $q$Raphael$q$], 0),
  ($q$world_history$q$, $q$Who first sailed around the world in an expedition that finished in 1522?$q$, ARRAY[$q$James Cook$q$, $q$Magellan's expedition$q$, $q$Vasco da Gama$q$, $q$Columbus$q$], 1),
  ($q$world_history$q$, $q$Which explorer led three voyages to the Pacific in the 1700s on ships like the Endeavour?$q$, ARRAY[$q$Francis Drake$q$, $q$Abel Tasman$q$, $q$Henry Hudson$q$, $q$James Cook$q$], 3),
  ($q$world_history$q$, $q$Which Norse explorer is said to have reached North America around the year 1000?$q$, ARRAY[$q$Harald Hardrada$q$, $q$Ragnar$q$, $q$Erik the Red$q$, $q$Leif Erikson$q$], 3),
  ($q$world_history$q$, $q$Who was the first person to walk on the Moon?$q$, ARRAY[$q$Neil Armstrong$q$, $q$Buzz Aldrin$q$, $q$Yuri Gagarin$q$, $q$Michael Collins$q$], 0),
  ($q$world_history$q$, $q$In what year did people first walk on the Moon?$q$, ARRAY[$q$1969$q$, $q$1959$q$, $q$1965$q$, $q$1972$q$], 0),
  ($q$world_history$q$, $q$Who was the first person in space?$q$, ARRAY[$q$Neil Armstrong$q$, $q$Valentina Tereshkova$q$, $q$Yuri Gagarin$q$, $q$John Glenn$q$], 2),
  ($q$world_history$q$, $q$Who was the first woman in space?$q$, ARRAY[$q$Helen Sharman$q$, $q$Sally Ride$q$, $q$Mae Jemison$q$, $q$Valentina Tereshkova$q$], 3),
  ($q$world_history$q$, $q$Who discovered penicillin?$q$, ARRAY[$q$Edward Jenner$q$, $q$Marie Curie$q$, $q$Alexander Fleming$q$, $q$Louis Pasteur$q$], 2),
  ($q$world_history$q$, $q$Who was the first person to win two Nobel Prizes?$q$, ARRAY[$q$Marie Curie$q$, $q$Linus Pauling$q$, $q$Albert Einstein$q$, $q$Niels Bohr$q$], 0),
  ($q$world_history$q$, $q$Who proposed the theory of evolution by natural selection, with Alfred Russel Wallace?$q$, ARRAY[$q$Charles Darwin$q$, $q$Gregor Mendel$q$, $q$Carl Linnaeus$q$, $q$Isaac Newton$q$], 0),
  ($q$world_history$q$, $q$What was the name of the ship Darwin sailed on?$q$, ARRAY[$q$The Mayflower$q$, $q$HMS Victory$q$, $q$HMS Beagle$q$, $q$Endeavour$q$], 2),
  ($q$world_history$q$, $q$Who is famous for the laws of motion and gravity?$q$, ARRAY[$q$Johannes Kepler$q$, $q$Isaac Newton$q$, $q$Albert Einstein$q$, $q$Galileo Galilei$q$], 1),
  ($q$world_history$q$, $q$Who used a telescope to see Jupiter's moons in 1610?$q$, ARRAY[$q$Galileo Galilei$q$, $q$Tycho Brahe$q$, $q$Copernicus$q$, $q$Edmond Halley$q$], 0),
  ($q$world_history$q$, $q$Which comet returns about every 76 years?$q$, ARRAY[$q$Comet Encke$q$, $q$Halley's Comet$q$, $q$Shoemaker-Levy 9$q$, $q$Hale-Bopp$q$], 1),
  ($q$world_history$q$, $q$What did the Wright brothers fly in 1903?$q$, ARRAY[$q$The first powered aeroplane$q$, $q$A glider only$q$, $q$A hot-air balloon$q$, $q$A helicopter$q$], 0),
  ($q$world_history$q$, $q$Which brothers made the first hot-air balloon flights in France in 1783?$q$, ARRAY[$q$The Wright brothers$q$, $q$The Grimm brothers$q$, $q$The Lumiere brothers$q$, $q$The Montgolfier brothers$q$], 3),
  ($q$world_history$q$, $q$What was the name of the ship that sank on its first voyage in 1912?$q$, ARRAY[$q$Lusitania$q$, $q$Titanic$q$, $q$Queen Mary$q$, $q$Britannic$q$], 1),
  ($q$world_history$q$, $q$Which ship carried the Pilgrims to North America in 1620?$q$, ARRAY[$q$The Santa Maria$q$, $q$The Endeavour$q$, $q$The Golden Hind$q$, $q$The Mayflower$q$], 3),
  ($q$world_history$q$, $q$What did lighthouses use for light before electricity?$q$, ARRAY[$q$Fire, candles or oil lamps$q$, $q$Glow-worms$q$, $q$Gas from the sea$q$, $q$Mirrors only$q$], 0),
  ($q$world_history$q$, $q$Which lens, invented in the 1820s, made lighthouse beams reach much farther?$q$, ARRAY[$q$Convex mirror$q$, $q$Telescope lens$q$, $q$Fresnel lens$q$, $q$Prism lens of Newton$q$], 2),
  ($q$world_history$q$, $q$What were messages sent by flashing light between ships often written in?$q$, ARRAY[$q$Latin$q$, $q$Semaphore only$q$, $q$Braille$q$, $q$Morse code$q$], 3),
  ($q$world_history$q$, $q$In Morse code, what is SOS?$q$, ARRAY[$q$Two dots, one dash$q$, $q$Three dots, three dashes, three dots$q$, $q$Three dashes, three dots, three dashes$q$, $q$One long dash$q$], 1),
  ($q$world_history$q$, $q$What did sailors use to find latitude from the Sun or stars?$q$, ARRAY[$q$A sundial$q$, $q$A sextant$q$, $q$A compass only$q$, $q$A barometer$q$], 1),
  ($q$world_history$q$, $q$What does a compass needle point towards?$q$, ARRAY[$q$Magnetic north$q$, $q$True south$q$, $q$The nearest coast$q$, $q$The Sun$q$], 0),
  ($q$world_history$q$, $q$Which clockmaker solved the problem of finding longitude at sea?$q$, ARRAY[$q$Isaac Newton$q$, $q$Edmond Halley$q$, $q$John Harrison$q$, $q$Christiaan Huygens$q$], 2),
  ($q$world_history$q$, $q$Which meridian line marks 0 degrees longitude?$q$, ARRAY[$q$The Prime Meridian at Greenwich$q$, $q$The Tropic of Cancer$q$, $q$The Equator$q$, $q$The International Date Line$q$], 0),
  ($q$world_history$q$, $q$What line divides Earth into Northern and Southern Hemispheres?$q$, ARRAY[$q$The Tropic of Capricorn$q$, $q$The Equator$q$, $q$The Arctic Circle$q$, $q$The Prime Meridian$q$], 1),
  ($q$world_history$q$, $q$How many time zones does China officially use?$q$, ARRAY[$q$Two$q$, $q$Three$q$, $q$One$q$, $q$Five$q$], 2),
  ($q$world_history$q$, $q$Which line roughly marks where the calendar day changes?$q$, ARRAY[$q$Prime Meridian$q$, $q$International Date Line$q$, $q$Tropic of Cancer$q$, $q$Equator$q$], 1),
  ($q$world_history$q$, $q$Which country first gave the world paper, by most histories?$q$, ARRAY[$q$Greece$q$, $q$India$q$, $q$Egypt$q$, $q$China$q$], 3),
  ($q$world_history$q$, $q$Where did the game of chess develop from, in its early form?$q$, ARRAY[$q$India$q$, $q$Spain$q$, $q$Egypt$q$, $q$England$q$], 0),
  ($q$world_history$q$, $q$Which civilization built Machu Picchu?$q$, ARRAY[$q$The Aztecs$q$, $q$The Inca$q$, $q$The Olmecs$q$, $q$The Maya$q$], 1),
  ($q$world_history$q$, $q$Which ancient city was buried by Mount Vesuvius in AD 79?$q$, ARRAY[$q$Pompeii$q$, $q$Rome$q$, $q$Athens$q$, $q$Carthage$q$], 0),
  ($q$world_history$q$, $q$What were the Olympic Games first held in honour of, in ancient Greece?$q$, ARRAY[$q$Poseidon$q$, $q$Zeus$q$, $q$Athena$q$, $q$Apollo$q$], 1),
  ($q$world_history$q$, $q$How often are the Summer Olympic Games held?$q$, ARRAY[$q$Every five years$q$, $q$Every year$q$, $q$Every four years$q$, $q$Every two years$q$], 2),
  ($q$world_history$q$, $q$What are the five Olympic rings meant to stand for?$q$, ARRAY[$q$Five inhabited continents joined$q$, $q$Five founding nations$q$, $q$Five oceans$q$, $q$Five sports$q$], 0),
  ($q$world_history$q$, $q$Which sport is played at Wimbledon?$q$, ARRAY[$q$Tennis$q$, $q$Cricket$q$, $q$Golf$q$, $q$Rowing$q$], 0),
  ($q$world_history$q$, $q$How many players are on a football (soccer) team on the pitch?$q$, ARRAY[$q$Ten$q$, $q$Twelve$q$, $q$Eleven$q$, $q$Nine$q$], 2),
  ($q$world_history$q$, $q$What is the national animal of Scotland?$q$, ARRAY[$q$Stag$q$, $q$Lion$q$, $q$Eagle$q$, $q$Unicorn$q$], 3),
  ($q$world_history$q$, $q$Which country gifted the Statue of Liberty to the United States?$q$, ARRAY[$q$Spain$q$, $q$Italy$q$, $q$France$q$, $q$Britain$q$], 2),
  ($q$world_history$q$, $q$In London, what is 'Big Ben' strictly the name of?$q$, ARRAY[$q$A bridge over the Thames$q$, $q$A ship's bell$q$, $q$The whole Parliament building$q$, $q$The great bell in the clock tower$q$], 3),
  ($q$world_history$q$, $q$Which country is famous for the Northern Lights town of Tromso?$q$, ARRAY[$q$Sweden$q$, $q$Norway$q$, $q$Finland$q$, $q$Canada$q$], 1),
  ($q$world_history$q$, $q$Which island is the world's largest (not a continent)?$q$, ARRAY[$q$Greenland$q$, $q$Madagascar$q$, $q$New Guinea$q$, $q$Borneo$q$], 0),
  ($q$world_history$q$, $q$Which is the largest lake in Africa?$q$, ARRAY[$q$Lake Malawi$q$, $q$Lake Chad$q$, $q$Lake Tanganyika$q$, $q$Lake Victoria$q$], 3),
  ($q$world_history$q$, $q$Which lake is the deepest in the world?$q$, ARRAY[$q$Lake Baikal$q$, $q$Lake Titicaca$q$, $q$Loch Ness$q$, $q$Lake Superior$q$], 0),
  ($q$world_history$q$, $q$Which is the largest of the Great Lakes?$q$, ARRAY[$q$Lake Erie$q$, $q$Lake Superior$q$, $q$Lake Michigan$q$, $q$Lake Huron$q$], 1),
  ($q$world_history$q$, $q$Which waterfalls are on the border of Zambia and Zimbabwe?$q$, ARRAY[$q$Niagara Falls$q$, $q$Victoria Falls$q$, $q$Iguazu Falls$q$, $q$Angel Falls$q$], 1),
  ($q$world_history$q$, $q$Which is the tallest waterfall in the world?$q$, ARRAY[$q$Angel Falls$q$, $q$Iguazu Falls$q$, $q$Niagara Falls$q$, $q$Victoria Falls$q$], 0),
  ($q$world_history$q$, $q$What is the name of the canal that links the Atlantic and Pacific through Central America?$q$, ARRAY[$q$Kiel Canal$q$, $q$Panama Canal$q$, $q$Suez Canal$q$, $q$Grand Canal$q$], 1),
  ($q$world_history$q$, $q$Which canal links the Mediterranean and Red Seas?$q$, ARRAY[$q$Panama Canal$q$, $q$Suez Canal$q$, $q$Corinth Canal$q$, $q$Erie Canal$q$], 1),
  ($q$world_history$q$, $q$Which bridge with a famous red-orange colour spans San Francisco's bay entrance?$q$, ARRAY[$q$Golden Gate Bridge$q$, $q$Brooklyn Bridge$q$, $q$Bay Bridge$q$, $q$Tower Bridge$q$], 0),
  ($q$world_history$q$, $q$Which London bridge opens in the middle to let ships pass?$q$, ARRAY[$q$Westminster Bridge$q$, $q$Millennium Bridge$q$, $q$London Bridge$q$, $q$Tower Bridge$q$], 3),
  ($q$world_history$q$, $q$What is the currency of Japan?$q$, ARRAY[$q$Won$q$, $q$Yen$q$, $q$Ringgit$q$, $q$Yuan$q$], 1),
  ($q$world_history$q$, $q$What is the currency of the United Kingdom?$q$, ARRAY[$q$Shilling$q$, $q$Euro$q$, $q$Pound sterling$q$, $q$Crown$q$], 2),
  ($q$world_history$q$, $q$What did the ancient Romans call the Mediterranean, meaning 'our sea'?$q$, ARRAY[$q$Pontus$q$, $q$Mare Tranquillitatis$q$, $q$Mare Nostrum$q$, $q$Oceanus$q$], 2),
  ($q$world_history$q$, $q$What is a person who studies old objects and sites called?$q$, ARRAY[$q$Botanist$q$, $q$Geologist$q$, $q$Archaeologist$q$, $q$Astronomer$q$], 2),
  ($q$world_history$q$, $q$What is the study of maps and map-making called?$q$, ARRAY[$q$Cartography$q$, $q$Topology$q$, $q$Calligraphy$q$, $q$Choreography$q$], 0),
  ($q$world_history$q$, $q$Which ancient library in Egypt was famous for collecting books?$q$, ARRAY[$q$The Vatican Library$q$, $q$The Library of Alexandria$q$, $q$The Library of Babel$q$, $q$The Bodleian$q$], 1),
  ($q$world_history$q$, $q$Which spice route trade made Venice rich, carrying goods like pepper?$q$, ARRAY[$q$The tea clipper route$q$, $q$The spice trade$q$, $q$The salt march$q$, $q$The amber road$q$], 1),
  ($q$world_history$q$, $q$Which fast sailing ships raced to bring tea from China in the 1800s?$q$, ARRAY[$q$Junks$q$, $q$Steamboats$q$, $q$Tea clippers$q$, $q$Galleons$q$], 2),
  ($q$world_history$q$, $q$What was the Cutty Sark?$q$, ARRAY[$q$A battleship$q$, $q$A whaling ship$q$, $q$A lighthouse$q$, $q$A tea clipper$q$], 3),
  ($q$world_history$q$, $q$Which country is famous for tulips and windmills?$q$, ARRAY[$q$Austria$q$, $q$Belgium$q$, $q$Denmark$q$, $q$The Netherlands$q$], 3),
  ($q$world_history$q$, $q$What is the tallest building in the world, as of the 2020s?$q$, ARRAY[$q$Taipei 101$q$, $q$Empire State Building$q$, $q$Shanghai Tower$q$, $q$Burj Khalifa$q$], 3),
  ($q$world_history$q$, $q$In which city is the Burj Khalifa?$q$, ARRAY[$q$Abu Dhabi$q$, $q$Doha$q$, $q$Riyadh$q$, $q$Dubai$q$], 3),
  ($q$world_history$q$, $q$Which famous clock tower leans in Italy?$q$, ARRAY[$q$Giotto's Tower$q$, $q$The Campanile of Venice$q$, $q$The Leaning Tower of Pisa$q$, $q$The Torre del Mangia$q$], 2),
  ($q$world_history$q$, $q$What do people traditionally light on Diwali?$q$, ARRAY[$q$Candles in pumpkins$q$, $q$Paper boats$q$, $q$Lamps (diyas)$q$, $q$Bonfires$q$], 2),
  ($q$world_history$q$, $q$Which festival marks the Lunar New Year in China?$q$, ARRAY[$q$Spring Festival$q$, $q$Qingming Festival$q$, $q$Mid-Autumn Festival$q$, $q$Dragon Boat Festival$q$], 0),
  ($q$world_history$q$, $q$What sweet treat is shared at the Mid-Autumn Festival?$q$, ARRAY[$q$Mooncakes$q$, $q$Dumplings$q$, $q$Spring rolls$q$, $q$Fortune cookies$q$], 0),
  ($q$world_history$q$, $q$Which country celebrates cherry blossom viewing called hanami?$q$, ARRAY[$q$Korea$q$, $q$China$q$, $q$Japan$q$, $q$Thailand$q$], 2),
  ($q$world_history$q$, $q$Which Mexican celebration honours loved ones who have died, with marigolds?$q$, ARRAY[$q$Las Posadas$q$, $q$Carnival$q$, $q$Day of the Dead$q$, $q$Cinco de Mayo$q$], 2),
  ($q$world_history$q$, $q$In which country is Cremona, famous for Stradivari's violins?$q$, ARRAY[$q$Austria$q$, $q$Italy$q$, $q$France$q$, $q$Germany$q$], 1),
  ($q$world_history$q$, $q$Which game uses a board of 64 squares and kings and queens?$q$, ARRAY[$q$Chess$q$, $q$Backgammon$q$, $q$Go$q$, $q$Ludo$q$], 0),
  ($q$world_history$q$, $q$Which board game uses black and white stones on a 19x19 grid?$q$, ARRAY[$q$Mahjong$q$, $q$Go$q$, $q$Draughts$q$, $q$Chess$q$], 1),
  ($q$world_history$q$, $q$In which country did the game of Go originate?$q$, ARRAY[$q$China$q$, $q$India$q$, $q$Japan$q$, $q$Korea$q$], 0),
  ($q$food_music_art$q$, $q$Which country is the home of sushi?$q$, ARRAY[$q$Thailand$q$, $q$Japan$q$, $q$China$q$, $q$Korea$q$], 1),
  ($q$food_music_art$q$, $q$What is the main ingredient of guacamole?$q$, ARRAY[$q$Cucumber$q$, $q$Pea$q$, $q$Lime$q$, $q$Avocado$q$], 3),
  ($q$food_music_art$q$, $q$What is the main ingredient of hummus?$q$, ARRAY[$q$Rice$q$, $q$Chickpeas$q$, $q$Lentils$q$, $q$Peas$q$], 1),
  ($q$food_music_art$q$, $q$Which grain is used to make risotto?$q$, ARRAY[$q$Barley$q$, $q$Oats$q$, $q$Wheat$q$, $q$Rice$q$], 3),
  ($q$food_music_art$q$, $q$Which country is famous for paella?$q$, ARRAY[$q$Portugal$q$, $q$Mexico$q$, $q$Spain$q$, $q$Italy$q$], 2),
  ($q$food_music_art$q$, $q$Which spice gives curry its bright yellow colour?$q$, ARRAY[$q$Cumin$q$, $q$Paprika$q$, $q$Turmeric$q$, $q$Ginger$q$], 2),
  ($q$food_music_art$q$, $q$Which spice comes from the stigmas of a crocus flower?$q$, ARRAY[$q$Clove$q$, $q$Turmeric$q$, $q$Saffron$q$, $q$Cinnamon$q$], 2),
  ($q$food_music_art$q$, $q$Cinnamon comes from which part of a tree?$q$, ARRAY[$q$The bark$q$, $q$The leaves$q$, $q$The roots$q$, $q$The seeds$q$], 0),
  ($q$food_music_art$q$, $q$Which nut is used to make marzipan?$q$, ARRAY[$q$Peanut$q$, $q$Walnut$q$, $q$Almond$q$, $q$Cashew$q$], 2),
  ($q$food_music_art$q$, $q$A peanut is actually a kind of what?$q$, ARRAY[$q$Grain$q$, $q$Seed of a palm$q$, $q$Legume$q$, $q$Tree nut$q$], 2),
  ($q$food_music_art$q$, $q$What is tofu made from?$q$, ARRAY[$q$Wheat$q$, $q$Soybeans$q$, $q$Rice$q$, $q$Chickpeas$q$], 1),
  ($q$food_music_art$q$, $q$What is the main ingredient in a traditional pesto?$q$, ARRAY[$q$Basil$q$, $q$Mint$q$, $q$Parsley$q$, $q$Spinach$q$], 0),
  ($q$food_music_art$q$, $q$Which cheese is traditionally used on a Margherita pizza?$q$, ARRAY[$q$Brie$q$, $q$Feta$q$, $q$Mozzarella$q$, $q$Cheddar$q$], 2),
  ($q$food_music_art$q$, $q$Which country is feta cheese from?$q$, ARRAY[$q$France$q$, $q$Turkey$q$, $q$Greece$q$, $q$Italy$q$], 2),
  ($q$food_music_art$q$, $q$Which French cheese is soft with a white rind, from the town it is named after?$q$, ARRAY[$q$Brie$q$, $q$Roquefort$q$, $q$Emmental$q$, $q$Comte$q$], 0),
  ($q$food_music_art$q$, $q$What kind of food is a croissant?$q$, ARRAY[$q$A pastry$q$, $q$A bread roll with seeds$q$, $q$A cake$q$, $q$A biscuit$q$], 0),
  ($q$food_music_art$q$, $q$Which country is famous for the croissant today?$q$, ARRAY[$q$Belgium$q$, $q$France$q$, $q$Switzerland$q$, $q$Austria only$q$], 1),
  ($q$food_music_art$q$, $q$What is the Japanese dish of raw fish slices without rice called?$q$, ARRAY[$q$Sashimi$q$, $q$Udon$q$, $q$Ramen$q$, $q$Tempura$q$], 0),
  ($q$food_music_art$q$, $q$What is tempura?$q$, ARRAY[$q$A soup$q$, $q$A sweet$q$, $q$Lightly battered fried food$q$, $q$A rice ball$q$], 2),
  ($q$food_music_art$q$, $q$Which Japanese noodles are thick and made from wheat?$q$, ARRAY[$q$Rice vermicelli$q$, $q$Soba$q$, $q$Udon$q$, $q$Ramen$q$], 2),
  ($q$food_music_art$q$, $q$Which Japanese noodles are made from buckwheat?$q$, ARRAY[$q$Somen$q$, $q$Udon$q$, $q$Soba$q$, $q$Ramen$q$], 2),
  ($q$food_music_art$q$, $q$Matcha is a powdered form of what?$q$, ARRAY[$q$Seaweed$q$, $q$Coffee$q$, $q$Green tea$q$, $q$Black tea$q$], 2),
  ($q$food_music_art$q$, $q$Which drink is made from roasted beans?$q$, ARRAY[$q$Tea$q$, $q$Cocoa only$q$, $q$Lemonade$q$, $q$Coffee$q$], 3),
  ($q$food_music_art$q$, $q$Chocolate is made from the beans of which tree?$q$, ARRAY[$q$Cacao$q$, $q$Vanilla$q$, $q$Carob$q$, $q$Coffee$q$], 0),
  ($q$food_music_art$q$, $q$Vanilla comes from which kind of plant?$q$, ARRAY[$q$A palm$q$, $q$An orchid$q$, $q$A lily$q$, $q$A rose$q$], 1),
  ($q$food_music_art$q$, $q$Which fruit is dried to make raisins?$q$, ARRAY[$q$Plums$q$, $q$Figs$q$, $q$Grapes$q$, $q$Dates$q$], 2),
  ($q$food_music_art$q$, $q$Which fruit is dried to make prunes?$q$, ARRAY[$q$Grapes$q$, $q$Plums$q$, $q$Apricots$q$, $q$Cherries$q$], 1),
  ($q$food_music_art$q$, $q$Which fruit has its seeds on the outside?$q$, ARRAY[$q$Raspberry$q$, $q$Strawberry$q$, $q$Blueberry$q$, $q$Cherry$q$], 1),
  ($q$food_music_art$q$, $q$Which fruit is known as the king of fruits in South-east Asia and has a strong smell?$q$, ARRAY[$q$Jackfruit$q$, $q$Lychee$q$, $q$Durian$q$, $q$Mango$q$], 2),
  ($q$food_music_art$q$, $q$What colour is the inside of a ripe dragon fruit, most commonly?$q$, ARRAY[$q$White with black seeds$q$, $q$Blue$q$, $q$Orange$q$, $q$Green$q$], 0),
  ($q$food_music_art$q$, $q$Which vegetable makes your eyes water when you cut it?$q$, ARRAY[$q$Onion$q$, $q$Potato$q$, $q$Cucumber$q$, $q$Carrot$q$], 0),
  ($q$food_music_art$q$, $q$Which root vegetable was once used to make jack-o'-lanterns in Ireland and Scotland?$q$, ARRAY[$q$Beetroot$q$, $q$Turnip$q$, $q$Potato$q$, $q$Carrot$q$], 1),
  ($q$food_music_art$q$, $q$Popcorn is made from which grain?$q$, ARRAY[$q$Wheat$q$, $q$Maize (corn)$q$, $q$Barley$q$, $q$Rice$q$], 1),
  ($q$food_music_art$q$, $q$Which country is the origin of the potato?$q$, ARRAY[$q$Germany$q$, $q$Ireland$q$, $q$Peru and the Andes$q$, $q$India$q$], 2),
  ($q$food_music_art$q$, $q$Tomatoes first came from which continent?$q$, ARRAY[$q$Asia$q$, $q$Europe$q$, $q$South America$q$, $q$Africa$q$], 2),
  ($q$food_music_art$q$, $q$Which bread is flat and baked in a tandoor oven?$q$, ARRAY[$q$Naan$q$, $q$Baguette$q$, $q$Focaccia$q$, $q$Brioche$q$], 0),
  ($q$food_music_art$q$, $q$What is a baguette?$q$, ARRAY[$q$A rye bread$q$, $q$A sweet bun$q$, $q$A round Italian loaf$q$, $q$A long thin French loaf$q$], 3),
  ($q$food_music_art$q$, $q$Which ingredient makes bread rise?$q$, ARRAY[$q$Salt$q$, $q$Sugar$q$, $q$Butter$q$, $q$Yeast$q$], 3),
  ($q$food_music_art$q$, $q$What is sourdough bread risen with?$q$, ARRAY[$q$Baking soda$q$, $q$Beer only$q$, $q$Eggs$q$, $q$A natural starter of wild yeast$q$], 3),
  ($q$food_music_art$q$, $q$What is the Japanese art of folding paper called?$q$, ARRAY[$q$Kintsugi$q$, $q$Ikebana$q$, $q$Origami$q$, $q$Bonsai$q$], 2),
  ($q$food_music_art$q$, $q$What is the Japanese art of arranging flowers called?$q$, ARRAY[$q$Origami$q$, $q$Haiku$q$, $q$Sumi-e$q$, $q$Ikebana$q$], 3),
  ($q$food_music_art$q$, $q$What is kintsugi?$q$, ARRAY[$q$Painting with ink$q$, $q$Mending pottery with gold$q$, $q$Folding paper$q$, $q$Growing tiny trees$q$], 1),
  ($q$food_music_art$q$, $q$What is the art of growing miniature trees in pots called?$q$, ARRAY[$q$Espalier$q$, $q$Ikebana$q$, $q$Bonsai$q$, $q$Topiary$q$], 2),
  ($q$food_music_art$q$, $q$What is the art of beautiful handwriting called?$q$, ARRAY[$q$Calligraphy$q$, $q$Cartography$q$, $q$Lithography$q$, $q$Typography$q$], 0),
  ($q$food_music_art$q$, $q$What do you use a loom for?$q$, ARRAY[$q$Weaving cloth$q$, $q$Carving wood$q$, $q$Spinning pottery$q$, $q$Printing books$q$], 0),
  ($q$food_music_art$q$, $q$Which craft uses needles and yarn to make loops into fabric?$q$, ARRAY[$q$Embroidery$q$, $q$Quilting$q$, $q$Knitting$q$, $q$Weaving$q$], 2),
  ($q$food_music_art$q$, $q$Which craft uses a single hook to make fabric from yarn?$q$, ARRAY[$q$Crochet$q$, $q$Macrame$q$, $q$Tatting$q$, $q$Knitting$q$], 0),
  ($q$food_music_art$q$, $q$What is a quilt made of?$q$, ARRAY[$q$Knitted wool only$q$, $q$Felted fur$q$, $q$One woven sheet$q$, $q$Layers of fabric stitched together$q$], 3),
  ($q$food_music_art$q$, $q$What is a potter's spinning table called?$q$, ARRAY[$q$A wheel$q$, $q$A loom$q$, $q$A kiln$q$, $q$A lathe$q$], 0),
  ($q$food_music_art$q$, $q$What is the oven used to fire pottery called?$q$, ARRAY[$q$A tandoor$q$, $q$A forge$q$, $q$A furnace of glass$q$, $q$A kiln$q$], 3),
  ($q$food_music_art$q$, $q$Who painted The Starry Night?$q$, ARRAY[$q$Edvard Munch$q$, $q$Claude Monet$q$, $q$Paul Gauguin$q$, $q$Vincent van Gogh$q$], 3),
  ($q$food_music_art$q$, $q$Who painted the series of Water Lilies?$q$, ARRAY[$q$Pierre-Auguste Renoir$q$, $q$Edgar Degas$q$, $q$Claude Monet$q$, $q$Paul Cezanne$q$], 2),
  ($q$food_music_art$q$, $q$Which Japanese artist made The Great Wave off Kanagawa?$q$, ARRAY[$q$Utamaro$q$, $q$Sesshu$q$, $q$Hiroshige$q$, $q$Hokusai$q$], 3),
  ($q$food_music_art$q$, $q$Who painted Girl with a Pearl Earring?$q$, ARRAY[$q$Jan van Eyck$q$, $q$Rembrandt$q$, $q$Frans Hals$q$, $q$Johannes Vermeer$q$], 3),
  ($q$food_music_art$q$, $q$Who painted The Scream?$q$, ARRAY[$q$Egon Schiele$q$, $q$Wassily Kandinsky$q$, $q$Edvard Munch$q$, $q$Gustav Klimt$q$], 2),
  ($q$food_music_art$q$, $q$Who painted The Kiss, glowing with gold leaf?$q$, ARRAY[$q$Gustav Klimt$q$, $q$Henri Matisse$q$, $q$Marc Chagall$q$, $q$Edvard Munch$q$], 0),
  ($q$food_music_art$q$, $q$Who painted the ceiling of the Sistine Chapel?$q$, ARRAY[$q$Titian$q$, $q$Leonardo da Vinci$q$, $q$Raphael$q$, $q$Michelangelo$q$], 3),
  ($q$food_music_art$q$, $q$Who painted Sunflowers in a vase, a famous series?$q$, ARRAY[$q$Paul Gauguin$q$, $q$Henri Rousseau$q$, $q$Vincent van Gogh$q$, $q$Georgia O'Keeffe$q$], 2),
  ($q$food_music_art$q$, $q$Which painter is known for flowers and desert landscapes of New Mexico?$q$, ARRAY[$q$Mary Cassatt$q$, $q$Frida Kahlo$q$, $q$Georgia O'Keeffe$q$, $q$Edward Hopper$q$], 2),
  ($q$food_music_art$q$, $q$Which Mexican artist painted many self-portraits with flowers in her hair?$q$, ARRAY[$q$Leonora Carrington$q$, $q$Frida Kahlo$q$, $q$Tamara de Lempicka$q$, $q$Georgia O'Keeffe$q$], 1),
  ($q$food_music_art$q$, $q$Who painted Nighthawks, a late-night diner scene?$q$, ARRAY[$q$Grant Wood$q$, $q$Norman Rockwell$q$, $q$Andrew Wyeth$q$, $q$Edward Hopper$q$], 3),
  ($q$food_music_art$q$, $q$Which art movement did Monet's painting 'Impression, Sunrise' give its name to?$q$, ARRAY[$q$Cubism$q$, $q$Romanticism$q$, $q$Impressionism$q$, $q$Surrealism$q$], 2),
  ($q$food_music_art$q$, $q$Which artist is famous for cutting coloured paper shapes late in life?$q$, ARRAY[$q$Pablo Picasso$q$, $q$Joan Miro$q$, $q$Henri Matisse$q$, $q$Paul Klee$q$], 2),
  ($q$food_music_art$q$, $q$Which artist helped invent Cubism with Georges Braque?$q$, ARRAY[$q$Henri Matisse$q$, $q$Pablo Picasso$q$, $q$Salvador Dali$q$, $q$Marc Chagall$q$], 1),
  ($q$food_music_art$q$, $q$Which painter is famous for melting clocks?$q$, ARRAY[$q$Rene Magritte$q$, $q$Salvador Dali$q$, $q$Max Ernst$q$, $q$Joan Miro$q$], 1),
  ($q$food_music_art$q$, $q$What are the three primary colours in traditional painting?$q$, ARRAY[$q$Red, yellow, blue$q$, $q$Black, white, grey$q$, $q$Orange, purple, green$q$, $q$Red, green, blue$q$], 0),
  ($q$food_music_art$q$, $q$What colour do you get mixing blue and yellow paint?$q$, ARRAY[$q$Purple$q$, $q$Orange$q$, $q$Brown$q$, $q$Green$q$], 3),
  ($q$food_music_art$q$, $q$What colour do you get mixing red and blue paint?$q$, ARRAY[$q$Pink$q$, $q$Purple$q$, $q$Green$q$, $q$Orange$q$], 1),
  ($q$food_music_art$q$, $q$What is a painting of fruit, flowers or objects on a table called?$q$, ARRAY[$q$A still life$q$, $q$A fresco$q$, $q$A landscape$q$, $q$A portrait$q$], 0),
  ($q$food_music_art$q$, $q$What is a painting made on wet plaster called?$q$, ARRAY[$q$An etching$q$, $q$A collage$q$, $q$A fresco$q$, $q$A mosaic$q$], 2),
  ($q$food_music_art$q$, $q$What is a picture made from small pieces of coloured glass or stone called?$q$, ARRAY[$q$A stencil$q$, $q$A mosaic$q$, $q$A tapestry$q$, $q$A fresco$q$], 1),
  ($q$food_music_art$q$, $q$In which museum is the Mona Lisa?$q$, ARRAY[$q$The Louvre$q$, $q$The Prado$q$, $q$The Uffizi$q$, $q$The British Museum$q$], 0),
  ($q$food_music_art$q$, $q$How many strings does a standard violin have?$q$, ARRAY[$q$Six$q$, $q$Four$q$, $q$Three$q$, $q$Five$q$], 1),
  ($q$food_music_art$q$, $q$How many strings does a standard guitar have?$q$, ARRAY[$q$Twelve$q$, $q$Five$q$, $q$Four$q$, $q$Six$q$], 3),
  ($q$food_music_art$q$, $q$How many keys does a standard piano have?$q$, ARRAY[$q$76$q$, $q$88$q$, $q$66$q$, $q$100$q$], 1),
  ($q$food_music_art$q$, $q$Which instrument family does the flute belong to?$q$, ARRAY[$q$Strings$q$, $q$Percussion$q$, $q$Brass$q$, $q$Woodwind$q$], 3),
  ($q$food_music_art$q$, $q$Which is the largest instrument in the string family of an orchestra?$q$, ARRAY[$q$Viola$q$, $q$Double bass$q$, $q$Harp$q$, $q$Cello$q$], 1),
  ($q$food_music_art$q$, $q$Which brass instrument has a slide?$q$, ARRAY[$q$Trumpet$q$, $q$French horn$q$, $q$Tuba$q$, $q$Trombone$q$], 3),
  ($q$food_music_art$q$, $q$Which instrument has pedals and 47 strings in its concert form?$q$, ARRAY[$q$Piano$q$, $q$Cello$q$, $q$Lute$q$, $q$Harp$q$], 3),
  ($q$food_music_art$q$, $q$Which instrument's name means 'soft-loud' in Italian?$q$, ARRAY[$q$Cello$q$, $q$Piano (pianoforte)$q$, $q$Oboe$q$, $q$Violin$q$], 1),
  ($q$food_music_art$q$, $q$What does a metronome keep?$q$, ARRAY[$q$The key$q$, $q$The pitch$q$, $q$A steady beat$q$, $q$The volume$q$], 2),
  ($q$food_music_art$q$, $q$In music, what does 'forte' mean?$q$, ARRAY[$q$Soft$q$, $q$Fast$q$, $q$Loud$q$, $q$Slow$q$], 2),
  ($q$food_music_art$q$, $q$In music, what does 'piano' mean as a direction?$q$, ARRAY[$q$Soft$q$, $q$Smoothly$q$, $q$Quickly$q$, $q$Loud$q$], 0),
  ($q$food_music_art$q$, $q$In music, what does 'largo' mean?$q$, ARRAY[$q$Loud$q$, $q$Short notes$q$, $q$Slow and broad$q$, $q$Very fast$q$], 2),
  ($q$food_music_art$q$, $q$How many lines are there on a musical staff?$q$, ARRAY[$q$Four$q$, $q$Five$q$, $q$Seven$q$, $q$Six$q$], 1),
  ($q$food_music_art$q$, $q$How many notes are in a major scale before the octave repeats?$q$, ARRAY[$q$Five$q$, $q$Seven$q$, $q$Twelve$q$, $q$Nine$q$], 1),
  ($q$food_music_art$q$, $q$A pentatonic scale has how many notes?$q$, ARRAY[$q$Five$q$, $q$Four$q$, $q$Six$q$, $q$Seven$q$], 0),
  ($q$food_music_art$q$, $q$Which composer wrote The Four Seasons?$q$, ARRAY[$q$Joseph Haydn$q$, $q$Johann Sebastian Bach$q$, $q$Antonio Vivaldi$q$, $q$George Frideric Handel$q$], 2),
  ($q$food_music_art$q$, $q$Which composer wrote Water Music for a royal boat party on the Thames?$q$, ARRAY[$q$George Frideric Handel$q$, $q$Henry Purcell$q$, $q$Vivaldi$q$, $q$Edward Elgar$q$], 0),
  ($q$food_music_art$q$, $q$Which composer kept writing music after becoming deaf?$q$, ARRAY[$q$Ludwig van Beethoven$q$, $q$Franz Schubert$q$, $q$Frederic Chopin$q$, $q$Wolfgang Amadeus Mozart$q$], 0),
  ($q$food_music_art$q$, $q$Which composer wrote Clair de Lune?$q$, ARRAY[$q$Erik Satie$q$, $q$Maurice Ravel$q$, $q$Gabriel Faure$q$, $q$Claude Debussy$q$], 3),
  ($q$food_music_art$q$, $q$Which composer wrote the gentle piano pieces called Gymnopedies?$q$, ARRAY[$q$Franz Liszt$q$, $q$Erik Satie$q$, $q$Claude Debussy$q$, $q$Robert Schumann$q$], 1),
  ($q$food_music_art$q$, $q$Which composer wrote La Mer, a piece about the sea?$q$, ARRAY[$q$Richard Wagner$q$, $q$Claude Debussy$q$, $q$Jean Sibelius$q$, $q$Edvard Grieg$q$], 1),
  ($q$food_music_art$q$, $q$Which composer wrote The Nutcracker?$q$, ARRAY[$q$Pyotr Ilyich Tchaikovsky$q$, $q$Sergei Prokofiev$q$, $q$Igor Stravinsky$q$, $q$Nikolai Rimsky-Korsakov$q$], 0),
  ($q$food_music_art$q$, $q$Which composer wrote Swan Lake?$q$, ARRAY[$q$Johannes Brahms$q$, $q$Giuseppe Verdi$q$, $q$Pyotr Ilyich Tchaikovsky$q$, $q$Igor Stravinsky$q$], 2),
  ($q$food_music_art$q$, $q$Which composer wrote The Magic Flute?$q$, ARRAY[$q$Wolfgang Amadeus Mozart$q$, $q$Franz Schubert$q$, $q$Gioachino Rossini$q$, $q$Joseph Haydn$q$], 0),
  ($q$food_music_art$q$, $q$Which composer wrote the Fingal's Cave overture, inspired by a sea cave?$q$, ARRAY[$q$Richard Wagner$q$, $q$Hector Berlioz$q$, $q$Felix Mendelssohn$q$, $q$Johannes Brahms$q$], 2),
  ($q$food_music_art$q$, $q$Which Norwegian composer wrote 'Morning Mood'?$q$, ARRAY[$q$Carl Nielsen$q$, $q$Ole Bull$q$, $q$Jean Sibelius$q$, $q$Edvard Grieg$q$], 3),
  ($q$food_music_art$q$, $q$A sea shanty was traditionally sung for what purpose?$q$, ARRAY[$q$Dancing at weddings$q$, $q$Keeping rhythm while working on ships$q$, $q$Lullabies for babies$q$, $q$Church services$q$], 1),
  ($q$food_music_art$q$, $q$In a shanty, the singer who leads the verse is called the…?$q$, ARRAY[$q$Piper$q$, $q$Bosun$q$, $q$Cox$q$, $q$Shantyman$q$], 3),
  ($q$food_music_art$q$, $q$Which instrument with bellows and buttons is linked with sailors' music?$q$, ARRAY[$q$Concertina$q$, $q$Bagpipes$q$, $q$Banjo$q$, $q$Harmonica$q$], 0),
  ($q$food_music_art$q$, $q$What is a group of four musicians called?$q$, ARRAY[$q$Duet$q$, $q$Quintet$q$, $q$Quartet$q$, $q$Trio$q$], 2),
  ($q$food_music_art$q$, $q$What do you call a piece for a solo singer in an opera?$q$, ARRAY[$q$An aria$q$, $q$An overture$q$, $q$A chorus$q$, $q$A sonata$q$], 0),
  ($q$food_music_art$q$, $q$What is the opening instrumental piece of an opera called?$q$, ARRAY[$q$Encore$q$, $q$Overture$q$, $q$Finale$q$, $q$Interval$q$], 1),
  ($q$food_music_art$q$, $q$Which dance is from Argentina and Uruguay?$q$, ARRAY[$q$Samba$q$, $q$Polka$q$, $q$Flamenco$q$, $q$Tango$q$], 3),
  ($q$food_music_art$q$, $q$Which dance comes from Andalusia in Spain?$q$, ARRAY[$q$Flamenco$q$, $q$Tango$q$, $q$Polka$q$, $q$Waltz$q$], 0),
  ($q$food_music_art$q$, $q$Which dance is in three-four time and swirls in pairs?$q$, ARRAY[$q$Waltz$q$, $q$Jig$q$, $q$Foxtrot$q$, $q$Tango$q$], 0),
  ($q$food_music_art$q$, $q$Which Irish dance music is often in six-eight time?$q$, ARRAY[$q$Tango$q$, $q$Jig$q$, $q$Waltz$q$, $q$March$q$], 1),
  ($q$food_music_art$q$, $q$How many squares are on a chessboard?$q$, ARRAY[$q$81$q$, $q$64$q$, $q$100$q$, $q$49$q$], 1),
  ($q$food_music_art$q$, $q$In chess, which piece moves in an L shape?$q$, ARRAY[$q$Bishop$q$, $q$Queen$q$, $q$Knight$q$, $q$Rook$q$], 2),
  ($q$food_music_art$q$, $q$In chess, which piece can move any number of squares in any direction?$q$, ARRAY[$q$King$q$, $q$Knight$q$, $q$Queen$q$, $q$Bishop$q$], 2),
  ($q$food_music_art$q$, $q$How many dots in total are on a standard six-sided die?$q$, ARRAY[$q$21$q$, $q$20$q$, $q$18$q$, $q$24$q$], 0),
  ($q$food_music_art$q$, $q$Which word game uses letter tiles with points on a 15x15 board?$q$, ARRAY[$q$Boggle$q$, $q$Scrabble$q$, $q$Bananagrams$q$, $q$Wordle$q$], 1),
  ($q$food_music_art$q$, $q$In Scrabble, which letter tiles are worth 10 points (English set)?$q$, ARRAY[$q$K and V$q$, $q$W and Y$q$, $q$Q and Z$q$, $q$X and J$q$], 2),
  ($q$food_music_art$q$, $q$How many tiles are in a standard set of dominoes (double-six)?$q$, ARRAY[$q$36$q$, $q$24$q$, $q$32$q$, $q$28$q$], 3),
  ($q$food_music_art$q$, $q$Which puzzle has 9x9 squares to fill with digits 1 to 9?$q$, ARRAY[$q$Nonogram$q$, $q$Kakuro$q$, $q$Crossword$q$, $q$Sudoku$q$], 3),
  ($q$food_music_art$q$, $q$What is a jigsaw puzzle's straight-edged piece at a corner called?$q$, ARRAY[$q$A tab$q$, $q$A key$q$, $q$A corner piece$q$, $q$A blank$q$], 2),
  ($q$food_music_art$q$, $q$Which card game for one person is also called Patience?$q$, ARRAY[$q$Bridge$q$, $q$Snap$q$, $q$Solitaire$q$, $q$Rummy$q$], 2),
  ($q$food_music_art$q$, $q$How many cards are in a standard deck, without jokers?$q$, ARRAY[$q$52$q$, $q$56$q$, $q$48$q$, $q$54$q$], 0),
  ($q$food_music_art$q$, $q$How many suits are in a standard deck of cards?$q$, ARRAY[$q$Five$q$, $q$Three$q$, $q$Six$q$, $q$Four$q$], 3),
  ($q$food_music_art$q$, $q$Which tile game from China uses tiles with bamboo, characters and dots?$q$, ARRAY[$q$Mahjong$q$, $q$Xiangqi$q$, $q$Go$q$, $q$Dominoes$q$], 0),
  ($q$food_music_art$q$, $q$What is the cooking term for simmering food gently in liquid in a covered pot over a long time?$q$, ARRAY[$q$Searing$q$, $q$Grilling$q$, $q$Frying$q$, $q$Braising$q$], 3),
  ($q$food_music_art$q$, $q$What is cooking food over steam called?$q$, ARRAY[$q$Roasting$q$, $q$Steaming$q$, $q$Broiling$q$, $q$Poaching$q$], 1),
  ($q$food_music_art$q$, $q$Which pastry is used to make eclairs and profiteroles?$q$, ARRAY[$q$Puff pastry$q$, $q$Filo$q$, $q$Shortcrust$q$, $q$Choux pastry$q$], 3),
  ($q$food_music_art$q$, $q$Which thin pastry is used for baklava?$q$, ARRAY[$q$Choux$q$, $q$Brioche dough$q$, $q$Shortcrust$q$, $q$Filo$q$], 3),
  ($q$food_music_art$q$, $q$What is the Italian word for coffee with steamed milk foam, often drunk in the morning?$q$, ARRAY[$q$Affogato$q$, $q$Cappuccino$q$, $q$Ristretto$q$, $q$Espresso$q$], 1),
  ($q$food_music_art$q$, $q$Which tea is flavoured with oil of bergamot?$q$, ARRAY[$q$Oolong$q$, $q$Earl Grey$q$, $q$Darjeeling$q$, $q$Assam$q$], 1),
  ($q$food_music_art$q$, $q$Which Indian region gives its name to a famous light black tea, the 'champagne of teas'?$q$, ARRAY[$q$Darjeeling$q$, $q$Nilgiri$q$, $q$Kerala$q$, $q$Assam$q$], 0),
  ($q$food_music_art$q$, $q$Which drink is made by soaking tea leaves in water, then adding spices and milk in India?$q$, ARRAY[$q$Matcha latte$q$, $q$Kombucha$q$, $q$Masala chai$q$, $q$Lassi$q$], 2),
  ($q$food_music_art$q$, $q$What is a lassi?$q$, ARRAY[$q$A yoghurt drink$q$, $q$A lentil soup$q$, $q$A rice pudding$q$, $q$A spiced tea$q$], 0);


-- ─── redefined: the screen learns Echoes turns; rooms and keepsakes learn 077 ─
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
  -- 077: an Echoes turn (a line, or a drawing via screen-drawing). Passed: the
  -- turn is done and the chain moves on. Held: its player may try again
  -- until the turn's 24 hours run out.
  ELSIF p_table = 'echo_turns' THEN
    UPDATE public.echo_turns SET screen = p_verdict, screen_reason = CASE WHEN p_verdict = 'held' THEN p_reason END,
                                 done_at = CASE WHEN p_verdict = 'ok' THEN now() END
    WHERE id = p_id AND screen IS NULL AND submitted_at IS NOT NULL AND done_at IS NULL
    RETURNING user_id INTO v_author;
    IF v_author IS NOT NULL AND p_verdict = 'ok' THEN
      PERFORM public.echo_next((SELECT chain_id FROM public.echo_turns WHERE id = p_id));
    END IF;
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
  -- 076: Night Watch — the last 60 lines; others' free lines only once screened.
  ELSIF r.kind = 'night_watch' THEN
    extra := jsonb_build_object(
      'wrote_free_line', EXISTS (SELECT 1 FROM public.room_lines WHERE room_id = p_room AND user_id = uid AND kind = 'watch'),
      'lines', COALESCE((
        SELECT jsonb_agg(x.j ORDER BY x.at) FROM (
          SELECT l.created_at AS at, jsonb_build_object(
            'id', l.id, 'alias', p.alias, 'mine', l.user_id = uid, 'preset', l.card_seq, 'body', l.body,
            'state', CASE WHEN l.kind = 'preset' THEN 'ok' WHEN l.screen IS NULL THEN 'pending' ELSE l.screen END,
            'reason', CASE WHEN l.user_id = uid THEN l.screen_reason END) AS j
          FROM public.room_lines l JOIN public.member_profiles p ON p.user_id = l.user_id
          WHERE l.room_id = p_room AND l.kind IN ('preset', 'watch')
            AND (l.user_id = uid OR l.kind = 'preset' OR l.screen = 'ok')
          ORDER BY l.created_at DESC LIMIT 60) x), '[]'::jsonb));
  -- 076: Blackout Tide — the page, my words; everyone's once the tide is out.
  ELSIF r.kind = 'blackout_tide' AND r.starts_at IS NOT NULL THEN
    extra := jsonb_build_object(
      'page', (SELECT jsonb_build_object('body', b.body, 'source', b.source, 'author', b.author)
               FROM public.blackout_pages b WHERE b.id = r.prompt::int),
      'my_words', COALESCE((SELECT to_jsonb(words) FROM public.blackout_poems WHERE room_id = p_room AND user_id = uid), '[]'::jsonb),
      'gallery', CASE WHEN ended THEN COALESCE((
        SELECT jsonb_agg(jsonb_build_object('alias', p.alias, 'mine', b.user_id = uid, 'words', b.words) ORDER BY p.alias)
        FROM public.blackout_poems b JOIN public.member_profiles p ON p.user_id = b.user_id
        WHERE b.room_id = p_room AND cardinality(b.words) > 0), '[]'::jsonb) END);
  -- 076: Sea Shanty — every row, who holds it (alias), and which is mine.
  ELSIF r.kind = 'sea_shanty' AND r.starts_at IS NOT NULL THEN
    extra := jsonb_build_object('rows', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('instrument', s.instrument, 'steps', s.steps, 'alias', p.alias, 'mine', s.user_id = uid)
                       ORDER BY s.instrument)
      FROM public.shanty_rows s JOIN public.member_profiles p ON p.user_id = s.user_id
      WHERE s.room_id = p_room), '[]'::jsonb));
  -- 076: Constellation Night — shapes; names and myths once screened (yours always).
  ELSIF r.kind = 'constellation' AND r.starts_at IS NOT NULL THEN
    extra := jsonb_build_object('shapes', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'alias', p.alias, 'mine', c.user_id = uid, 'stars', c.stars,
        'named', c.line_id IS NOT NULL,
        'myth', CASE WHEN c.user_id = uid OR l.screen = 'ok' THEN l.body END,
        'state', CASE WHEN c.line_id IS NULL THEN NULL WHEN l.screen IS NULL THEN 'pending' ELSE l.screen END,
        'reason', CASE WHEN c.user_id = uid THEN l.screen_reason END) ORDER BY p.alias)
      FROM public.constellations c JOIN public.member_profiles p ON p.user_id = c.user_id
      LEFT JOIN public.room_lines l ON l.id = c.line_id
      WHERE c.room_id = p_room), '[]'::jsonb));
  -- 077: Quiz — questions up to the current one; answers and the team's pick
  -- only once a question's 30 seconds are over; live picks and reactions now.
  ELSIF r.kind = 'quiz' THEN
    extra := jsonb_build_object(
      'seq', public.quiz_seq(r), 'target', 7,
      'score', (SELECT count(*) FROM public.room_quiz q JOIN public.quiz_questions b ON b.id = q.question_id
                WHERE q.room_id = p_room AND q.seq < public.quiz_seq(r)
                  AND public.quiz_team_choice(p_room, q.seq) = b.answer),
      'questions', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'seq', q.seq, 'topic', b.topic, 'body', b.body, 'options', b.options,
          'answer', CASE WHEN q.seq < public.quiz_seq(r) THEN b.answer END,
          'team', CASE WHEN q.seq < public.quiz_seq(r) THEN public.quiz_team_choice(p_room, q.seq) END,
          'mine', (SELECT choice FROM public.quiz_picks WHERE room_id = p_room AND seq = q.seq AND user_id = uid),
          'picks', CASE WHEN q.seq = public.quiz_seq(r) THEN COALESCE((
            SELECT jsonb_agg(jsonb_build_object('alias', p.alias, 'choice', k.choice) ORDER BY k.at)
            FROM public.quiz_picks k JOIN public.member_profiles p ON p.user_id = k.user_id
            WHERE k.room_id = p_room AND k.seq = q.seq AND k.user_id <> uid), '[]'::jsonb) END,
          'reactions', CASE WHEN q.seq = public.quiz_seq(r) THEN COALESCE((
            SELECT jsonb_agg(jsonb_build_object('alias', p.alias, 'mine', l.user_id = uid, 'reaction', l.card_seq) ORDER BY l.created_at)
            FROM public.room_lines l JOIN public.member_profiles p ON p.user_id = l.user_id
            WHERE l.room_id = p_room AND l.kind = 'preset' AND l.turn = q.seq), '[]'::jsonb) END)
          ORDER BY q.seq)
        FROM public.room_quiz q JOIN public.quiz_questions b ON b.id = q.question_id
        WHERE q.room_id = p_room AND q.seq <= public.quiz_seq(r)), '[]'::jsonb));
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

CREATE OR REPLACE FUNCTION public.get_keepsakes()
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
    'stories', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', r.id, 'at', r.ends_at, 'prompt', r.prompt,
        'lines', COALESCE((
          SELECT jsonb_agg(jsonb_build_object('alias', p.alias, 'body', l.body) ORDER BY l.turn)
          FROM public.room_lines l JOIN public.member_profiles p ON p.user_id = l.user_id
          WHERE l.room_id = r.id AND l.kind = 'story' AND l.screen = 'ok'), '[]'::jsonb))
        ORDER BY r.ends_at DESC)
      FROM public.activity_runs a JOIN public.rooms r ON r.id = a.room_id
      WHERE a.user_id = uid AND a.kind = 'chain_story'), '[]'::jsonb),
    -- Only drawings the screen passed.
    'drawings', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', d.id, 'at', d.created_at, 'prompt', d.prompt, 'strokes', d.strokes)
                       ORDER BY d.created_at DESC)
      FROM public.activity_runs a JOIN public.drawings d ON d.room_id = a.room_id
      WHERE a.user_id = uid AND a.kind = 'sand_drawing' AND d.screen = 'ok'), '[]'::jsonb),
    -- 076: Blackout galleries, Shanty loops, skies of constellations.
    'poems', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', r.id, 'at', r.ends_at, 'page', b.body, 'source', b.source, 'author', b.author,
        'poems', (SELECT jsonb_agg(jsonb_build_object('alias', p.alias, 'mine', q.user_id = uid, 'words', q.words) ORDER BY p.alias)
                  FROM public.blackout_poems q JOIN public.member_profiles p ON p.user_id = q.user_id
                  WHERE q.room_id = r.id AND cardinality(q.words) > 0)) ORDER BY r.ends_at DESC)
      FROM public.activity_runs a JOIN public.rooms r ON r.id = a.room_id
      JOIN public.blackout_pages b ON b.id = r.prompt::int
      WHERE a.user_id = uid AND a.kind = 'blackout_tide'
        AND EXISTS (SELECT 1 FROM public.blackout_poems q WHERE q.room_id = r.id AND cardinality(q.words) > 0)), '[]'::jsonb),
    'loops', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', r.id, 'at', r.ends_at,
        'rows', (SELECT jsonb_agg(jsonb_build_object('instrument', s.instrument, 'steps', s.steps) ORDER BY s.instrument)
                 FROM public.shanty_rows s WHERE s.room_id = r.id)) ORDER BY r.ends_at DESC)
      FROM public.activity_runs a JOIN public.rooms r ON r.id = a.room_id
      WHERE a.user_id = uid AND a.kind = 'sea_shanty'
        AND EXISTS (SELECT 1 FROM public.shanty_rows s WHERE s.room_id = r.id AND s.steps > 0)), '[]'::jsonb),
    'skies', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', r.id, 'at', r.ends_at,
        'shapes', (SELECT jsonb_agg(jsonb_build_object('alias', p.alias, 'mine', c.user_id = uid, 'stars', c.stars, 'myth', l.body) ORDER BY p.alias)
                   FROM public.constellations c JOIN public.member_profiles p ON p.user_id = c.user_id
                   JOIN public.room_lines l ON l.id = c.line_id AND l.screen = 'ok'
                   WHERE c.room_id = r.id)) ORDER BY r.ends_at DESC)
      FROM public.activity_runs a JOIN public.rooms r ON r.id = a.room_id
      WHERE a.user_id = uid AND a.kind = 'constellation'
        AND EXISTS (SELECT 1 FROM public.constellations c JOIN public.room_lines l ON l.id = c.line_id AND l.screen = 'ok'
                    WHERE c.room_id = r.id)), '[]'::jsonb),
    -- 077: finished Echoes reels with at least two passed turns.
    'reels', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', e.id, 'at', e.finished_at, 'prompt', e.prompt,
        'items', (SELECT jsonb_agg(public.echo_item(t) ORDER BY t.seq) FROM public.echo_turns t
                  WHERE t.chain_id = e.id AND NOT t.skipped AND t.screen = 'ok')) ORDER BY e.finished_at DESC)
      FROM public.echo_members m JOIN public.echo_chains e ON e.id = m.chain_id
      WHERE m.user_id = uid AND e.finished_at IS NOT NULL
        AND (SELECT count(*) FROM public.echo_turns t WHERE t.chain_id = e.id AND NOT t.skipped AND t.screen = 'ok') >= 2), '[]'::jsonb));
END;
$$;

DO $$
BEGIN
  PERFORM cron.unschedule('advance-echoes') WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'advance-echoes');
  PERFORM cron.schedule('advance-echoes', '*/15 * * * *', 'SELECT public.advance_echoes()');
END $$;

ALTER TABLE public.quiz_questions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.room_quiz      ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quiz_picks     ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.echo_chains    ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.echo_members   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.echo_turns     ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.quiz_questions, public.room_quiz, public.quiz_picks, public.echo_chains, public.echo_members,
  public.echo_turns FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.quiz_questions, public.room_quiz, public.quiz_picks, public.echo_chains,
  public.echo_members, public.echo_turns TO service_role;
GRANT USAGE ON SEQUENCE public.quiz_questions_id_seq TO service_role;

-- ─── grants ─────────────────────────────────────────────────────────────────
REVOKE EXECUTE ON FUNCTION
  public.quiz_next_slot(UUID), public.quiz_seq(public.rooms), public.quiz_team_choice(UUID, INT), public.get_quiz(),
  public.join_quiz(), public.pick_quiz(UUID, INT, INT), public.react_quiz(UUID, INT), public.echo_strokes_ok(JSONB),
  public.echo_request_screen(UUID), public.echo_notify(UUID), public.echo_next(UUID), public.echo_begin(UUID),
  public.join_echoes(), public.echo_my_turn(UUID, UUID), public.submit_echo_drawing(UUID, JSONB),
  public.submit_echo_line(UUID, TEXT), public.leave_echoes(UUID), public.advance_echoes(), public.echo_item(public.echo_turns),
  public.get_echoes()
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION
  public.get_quiz(), public.join_quiz(), public.pick_quiz(UUID, INT, INT), public.react_quiz(UUID, INT),
  public.join_echoes(), public.submit_echo_drawing(UUID, JSONB), public.submit_echo_line(UUID, TEXT),
  public.leave_echoes(UUID), public.get_echoes()
TO authenticated;
