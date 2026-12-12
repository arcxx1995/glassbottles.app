-- Migration 072: Sand Drawing (v3, C5c).
--
-- Two to four people draw on one patch of sand for ten minutes, from a prompt:
-- one soft pen, six colours, undo your own last stroke. Strokes travel live
-- between the people at the table (a Realtime hint, then a re-read). When the
-- table ends, the drawing is snapshotted and screened by a vision model
-- (edge function screen-drawing, fail-closed); only a passed drawing becomes a
-- keepsake in the Cabins of those who stayed.
--
-- ponytail: strokes are not screened one by one while drawing, only the kept
-- drawing is. Table members see each other's strokes live, as they see each
-- other in a Quiet Shift; add a report button in the room if that's abused.
-- Drawings carry no strike: a shared canvas has no single author.

CREATE TABLE public.room_strokes (
  id         BIGSERIAL PRIMARY KEY,
  room_id    UUID NOT NULL REFERENCES public.rooms(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  color      SMALLINT NOT NULL CHECK (color BETWEEN 0 AND 5),
  points     JSONB NOT NULL, -- [[x, y], ...], 0..1000 each
  created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  undone_at  TIMESTAMPTZ
);
CREATE INDEX room_strokes_room_idx ON public.room_strokes (room_id, id);

CREATE TABLE public.drawings (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id         UUID NOT NULL UNIQUE REFERENCES public.rooms(id) ON DELETE CASCADE,
  prompt          TEXT,
  strokes         JSONB NOT NULL, -- [{c, p}], the same shape the client draws
  created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  screen          TEXT CHECK (screen IN ('ok', 'held')),
  screen_reason   TEXT,
  screen_attempts SMALLINT NOT NULL DEFAULT 0
);
CREATE INDEX drawings_unscreened_idx ON public.drawings (created_at) WHERE screen IS NULL;

ALTER TABLE public.room_strokes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.drawings     ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.room_strokes, public.drawings FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.room_strokes, public.drawings TO service_role;
GRANT USAGE ON SEQUENCE public.room_strokes_id_seq TO service_role;

-- ─── screening drawings ─────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.request_drawing_screen(p_drawing UUID)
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
  IF v_url IS NOT NULL AND v_key IS NOT NULL THEN
    PERFORM net.http_post(
      url     := v_url || '/functions/v1/screen-drawing',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_key),
      body    := jsonb_build_object('drawing_id', p_drawing));
  END IF;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'request_drawing_screen(%): %', p_drawing, SQLERRM;
END;
$$;

CREATE OR REPLACE FUNCTION public.screen_new_drawing()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.request_drawing_screen(NEW.id);
  RETURN NULL;
END;
$$;
CREATE TRIGGER drawings_screen AFTER INSERT ON public.drawings
  FOR EACH ROW EXECUTE FUNCTION public.screen_new_drawing();

CREATE OR REPLACE FUNCTION public.apply_drawing_screen(p_id UUID, p_verdict TEXT, p_reason TEXT DEFAULT NULL)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_verdict NOT IN ('ok', 'held') THEN
    RAISE EXCEPTION 'bad verdict %', p_verdict;
  END IF;
  UPDATE public.drawings SET screen = p_verdict, screen_reason = CASE WHEN p_verdict = 'held' THEN p_reason END
  WHERE id = p_id AND screen IS NULL;
  RETURN CASE WHEN FOUND THEN p_verdict ELSE 'already_screened' END;
END;
$$;

-- Unscreened drawings get another try every 5 minutes; after 6 they're held.
CREATE OR REPLACE FUNCTION public.rescreen_drawings()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  d RECORD;
  n INTEGER := 0;
BEGIN
  FOR d IN SELECT id, screen_attempts FROM public.drawings
           WHERE screen IS NULL AND created_at < now() - interval '2 minutes' ORDER BY created_at LIMIT 50 LOOP
    IF d.screen_attempts >= 6 THEN
      PERFORM public.apply_drawing_screen(d.id, 'held', 'review');
    ELSE
      UPDATE public.drawings SET screen_attempts = screen_attempts + 1 WHERE id = d.id;
      PERFORM public.request_drawing_screen(d.id);
    END IF;
    n := n + 1;
  END LOOP;
  RETURN n;
END;
$$;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'rescreen-drawings') THEN
    PERFORM cron.unschedule('rescreen-drawings');
  END IF;
  PERFORM cron.schedule('rescreen-drawings', '*/5 * * * *', 'SELECT public.rescreen_drawings()');
END $$;

-- ─── drawing ────────────────────────────────────────────────────────────────
-- A hint for the others at the table: re-read the strokes.
CREATE OR REPLACE FUNCTION public.stroke_ping(p_room UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM realtime.send(jsonb_build_object('room', p_room), 'stroke', 'room:' || p_room::text, TRUE);
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'stroke_ping(%): %', p_room, SQLERRM;
END;
$$;

CREATE OR REPLACE FUNCTION public.sand_member(p_room UUID)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
  r   public.rooms%ROWTYPE;
BEGIN
  SELECT * INTO r FROM public.rooms WHERE id = p_room;
  IF r.kind IS DISTINCT FROM 'sand_drawing' OR r.starts_at IS NULL OR NOT public.room_live(r)
     OR NOT EXISTS (SELECT 1 FROM public.room_members WHERE room_id = p_room AND user_id = uid AND left_at IS NULL) THEN
    RAISE EXCEPTION 'not_now' USING ERRCODE = '22023';
  END IF;
  RETURN uid;
END;
$$;

CREATE OR REPLACE FUNCTION public.add_stroke(p_room UUID, p_color INT, p_points JSONB)
RETURNS BIGINT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid  UUID := public.sand_member(p_room);
  v_id BIGINT;
BEGIN
  IF p_color NOT BETWEEN 0 AND 5 OR jsonb_typeof(p_points) <> 'array'
     OR jsonb_array_length(p_points) NOT BETWEEN 1 AND 200
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_points) pt
                WHERE jsonb_typeof(pt) <> 'array' OR jsonb_array_length(pt) <> 2
                   OR jsonb_typeof(pt -> 0) <> 'number' OR jsonb_typeof(pt -> 1) <> 'number'
                   OR (pt ->> 0)::numeric NOT BETWEEN 0 AND 1000 OR (pt ->> 1)::numeric NOT BETWEEN 0 AND 1000
                   OR (pt ->> 0)::numeric <> round((pt ->> 0)::numeric) OR (pt ->> 1)::numeric <> round((pt ->> 1)::numeric)) THEN
    RAISE EXCEPTION 'bad_stroke' USING ERRCODE = '22023';
  END IF;
  IF (SELECT count(*) FROM public.room_strokes WHERE room_id = p_room AND user_id = uid) >= 600 THEN
    RAISE EXCEPTION 'too_many_strokes' USING ERRCODE = '54000';
  END IF;
  INSERT INTO public.room_strokes (room_id, user_id, color, points) VALUES (p_room, uid, p_color, p_points)
  RETURNING id INTO v_id;
  PERFORM public.stroke_ping(p_room);
  RETURN v_id;
END;
$$;

-- Undo your own last stroke.
CREATE OR REPLACE FUNCTION public.undo_stroke(p_room UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.sand_member(p_room);
BEGIN
  UPDATE public.room_strokes SET undone_at = now()
  WHERE id = (SELECT id FROM public.room_strokes
              WHERE room_id = p_room AND user_id = uid AND undone_at IS NULL ORDER BY id DESC LIMIT 1);
  PERFORM public.stroke_ping(p_room);
END;
$$;

-- ponytail: the whole drawing on every read (≤ a few hundred strokes in ten
-- minutes). Read only strokes after the last seen id if it grows.
CREATE OR REPLACE FUNCTION public.get_strokes(p_room UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := auth.uid();
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.room_members WHERE room_id = p_room AND user_id = uid) THEN
    RAISE EXCEPTION 'not_in_room' USING ERRCODE = '42501';
  END IF;
  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object('id', s.id, 'c', s.color, 'p', s.points, 'mine', s.user_id = uid) ORDER BY s.id)
    FROM public.room_strokes s WHERE s.room_id = p_room AND s.undone_at IS NULL), '[]'::jsonb);
END;
$$;

-- ─── closing and keepsakes (071's, plus drawings) ───────────────────────────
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
    -- A finished Sand Drawing becomes a drawing, screened before it is kept.
    IF r.kind = 'sand_drawing' AND EXISTS (SELECT 1 FROM public.room_strokes WHERE room_id = r.id AND undone_at IS NULL) THEN
      INSERT INTO public.drawings (room_id, prompt, strokes)
      SELECT r.id, r.prompt, jsonb_agg(jsonb_build_object('c', s.color, 'p', s.points) ORDER BY s.id)
      FROM public.room_strokes s WHERE s.room_id = r.id AND s.undone_at IS NULL
      ON CONFLICT (room_id) DO NOTHING;
    END IF;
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
      WHERE a.user_id = uid AND a.kind = 'sand_drawing' AND d.screen = 'ok'), '[]'::jsonb));
END;
$$;

-- ─── grants ─────────────────────────────────────────────────────────────────
REVOKE EXECUTE ON FUNCTION
  public.request_drawing_screen(UUID), public.screen_new_drawing(), public.apply_drawing_screen(UUID, TEXT, TEXT),
  public.rescreen_drawings(), public.stroke_ping(UUID), public.sand_member(UUID),
  public.add_stroke(UUID, INT, JSONB), public.undo_stroke(UUID), public.get_strokes(UUID)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.add_stroke(UUID, INT, JSONB), public.undo_stroke(UUID), public.get_strokes(UUID)
TO authenticated;
GRANT EXECUTE ON FUNCTION public.apply_drawing_screen(UUID, TEXT, TEXT) TO service_role;
