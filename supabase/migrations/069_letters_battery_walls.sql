-- Migration 069: letters, social battery, Crew wall and Driftwood wall (v3, C4).
--
-- Letters: crew only, ≤1,000 characters, one a day to each crewmate (sender's
-- local day). Screened like bottles before they travel; they arrive ≥1 hour
-- later, or with "send slow" the next morning in the reader's time. No read
-- receipts, no "arrived": the writer only ever sees "on its way".
-- Battery: Full / Half / Low; eases back to Half at the member's local 6 am
-- unless they set it since. Low keeps you out of wake-up pings.
-- Crew wall: up to 8 crew the owner picks, shown unranked. Nobody is told.
-- Driftwood wall: crew leave one 140-character note a week on a Cabin; the
-- owner can hide any. Visiting a Cabin is crew-only.
-- Removing crew: each keeps the letters they received; anything still
-- floating between them is quietly dropped.

-- ─── battery ────────────────────────────────────────────────────────────────
ALTER TABLE public.member_profiles
  ADD COLUMN battery        TEXT NOT NULL DEFAULT 'half' CHECK (battery IN ('full', 'half', 'low')),
  ADD COLUMN battery_set_at TIMESTAMPTZ;

-- The battery as it stands now: a setting older than the member's most
-- recent local 6 am has eased back to Half.
CREATE OR REPLACE FUNCTION public.battery_of(p_uid UUID)
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  WITH z AS (
    SELECT COALESCE(p.timezone, 'UTC') AS tz FROM public.profiles p WHERE p.id = p_uid),
  six AS (
    SELECT (CASE WHEN (now() AT TIME ZONE tz) >= date_trunc('day', now() AT TIME ZONE tz) + interval '6 hours'
                 THEN date_trunc('day', now() AT TIME ZONE tz) + interval '6 hours'
                 ELSE date_trunc('day', now() AT TIME ZONE tz) - interval '18 hours' END) AT TIME ZONE tz AS at
    FROM z)
  SELECT CASE WHEN m.battery_set_at >= (SELECT at FROM six) THEN m.battery ELSE 'half' END
  FROM public.member_profiles m WHERE m.user_id = p_uid;
$$;

CREATE OR REPLACE FUNCTION public.set_battery(p_level TEXT)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
BEGIN
  IF p_level NOT IN ('full', 'half', 'low') THEN
    RAISE EXCEPTION 'bad_level' USING ERRCODE = '22023';
  END IF;
  UPDATE public.member_profiles SET battery = p_level, battery_set_at = now() WHERE user_id = uid;
  RETURN p_level;
END;
$$;

-- ─── tables ─────────────────────────────────────────────────────────────────
CREATE TABLE public.letters (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  from_id         UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  to_id           UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  body            TEXT NOT NULL CHECK (char_length(body) BETWEEN 1 AND 1000),
  slow            BOOLEAN NOT NULL DEFAULT FALSE,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  deliver_at      TIMESTAMPTZ NOT NULL,
  screen          TEXT CHECK (screen IN ('ok', 'held')),
  screen_reason   TEXT,
  screen_attempts SMALLINT NOT NULL DEFAULT 0,
  dropped_at      TIMESTAMPTZ, -- crew ended while it floated
  read_at         TIMESTAMPTZ, -- the reader's own unread state; never shown to the writer
  hidden_at       TIMESTAMPTZ, -- the reader reported it
  CHECK (from_id <> to_id)
);
CREATE INDEX letters_to_idx ON public.letters (to_id, deliver_at DESC);
CREATE INDEX letters_from_idx ON public.letters (from_id, created_at DESC);
CREATE INDEX letters_unscreened_idx ON public.letters (created_at) WHERE screen IS NULL;

CREATE TABLE public.crew_wall (
  owner_id  UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  member_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  PRIMARY KEY (owner_id, member_id)
);

CREATE TABLE public.driftwood_notes (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id        UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  author_id       UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  body            TEXT NOT NULL CHECK (char_length(body) BETWEEN 1 AND 140),
  created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  screen          TEXT CHECK (screen IN ('ok', 'held')),
  screen_reason   TEXT,
  screen_attempts SMALLINT NOT NULL DEFAULT 0,
  hidden_at       TIMESTAMPTZ,
  CHECK (owner_id <> author_id)
);
CREATE INDEX driftwood_owner_idx ON public.driftwood_notes (owner_id, created_at DESC);
CREATE INDEX driftwood_unscreened_idx ON public.driftwood_notes (created_at) WHERE screen IS NULL;

ALTER TABLE public.letters         ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.crew_wall       ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.driftwood_notes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.letters, public.crew_wall, public.driftwood_notes FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.letters, public.crew_wall, public.driftwood_notes TO service_role;

CREATE TRIGGER letters_guard BEFORE INSERT ON public.letters
  FOR EACH ROW EXECUTE FUNCTION public.guard_user_content('body');
CREATE TRIGGER letters_screen AFTER INSERT ON public.letters
  FOR EACH ROW EXECUTE FUNCTION public.screen_new_social();
CREATE TRIGGER driftwood_guard BEFORE INSERT ON public.driftwood_notes
  FOR EACH ROW EXECUTE FUNCTION public.guard_user_content('body');
CREATE TRIGGER driftwood_screen AFTER INSERT ON public.driftwood_notes
  FOR EACH ROW EXECUTE FUNCTION public.screen_new_social();

-- Reports on letters and notes go to the vvs list like bottle reports.
-- ponytail: the console's "remove" action only knows bottles and Kayak items;
-- warn / suspend / ban work. The reporter is already protected (hidden + crew
-- ended). Teach admin_remove_content these kinds in the vvs rework.
ALTER TABLE public.user_reports DROP CONSTRAINT IF EXISTS user_reports_kind_check;
ALTER TABLE public.user_reports ADD CONSTRAINT user_reports_kind_check
  CHECK (kind IN ('bottle', 'kayak_note', 'kayak_comment', 'block', 'strikes', 'letter', 'driftwood_note'));

-- ─── helpers ────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.is_crew(p_a UUID, p_b UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (SELECT 1 FROM public.crew WHERE a = LEAST(p_a, p_b) AND b = GREATEST(p_a, p_b));
$$;

CREATE OR REPLACE FUNCTION public.member_uid(p_public UUID)
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT user_id FROM public.member_profiles WHERE public_id = p_public;
$$;

-- When a slow letter arrives: 8 am the reader's time, tomorrow (today if it's
-- still before 6 there), and never sooner than an hour.
CREATE OR REPLACE FUNCTION public.slow_delivery(p_reader UUID)
RETURNS TIMESTAMPTZ
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  WITH z AS (SELECT COALESCE(timezone, 'UTC') AS tz FROM public.profiles WHERE id = p_reader)
  SELECT GREATEST(now() + interval '1 hour',
    (CASE WHEN (now() AT TIME ZONE tz) < date_trunc('day', now() AT TIME ZONE tz) + interval '6 hours'
          THEN date_trunc('day', now() AT TIME ZONE tz) + interval '8 hours'
          ELSE date_trunc('day', now() AT TIME ZONE tz) + interval '32 hours' END) AT TIME ZONE tz)
  FROM z;
$$;

-- A received letter the reader can see.
CREATE OR REPLACE FUNCTION public.letter_arrived(l public.letters)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SET search_path = public, pg_temp
AS $$
  SELECT l.screen = 'ok' AND l.deliver_at <= now() AND l.dropped_at IS NULL AND l.hidden_at IS NULL;
$$;

-- Ends a crew pair from either side: walls cleared, floating letters dropped,
-- taps forgotten. The other person is never told.
CREATE OR REPLACE FUNCTION public.end_crew(p_a UUID, p_b UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  DELETE FROM public.crew WHERE a = LEAST(p_a, p_b) AND b = GREATEST(p_a, p_b);
  DELETE FROM public.keep_in_touch WHERE (from_id, to_id) IN ((p_a, p_b), (p_b, p_a));
  DELETE FROM public.crew_wall WHERE (owner_id, member_id) IN ((p_a, p_b), (p_b, p_a));
  UPDATE public.letters SET dropped_at = now()
  WHERE ((from_id, to_id) IN ((p_a, p_b), (p_b, p_a)))
    AND dropped_at IS NULL AND (deliver_at > now() OR screen IS DISTINCT FROM 'ok');
END;
$$;

-- 068's remove_crew, now through end_crew.
CREATE OR REPLACE FUNCTION public.remove_crew(p_member UUID)
RETURNS VOID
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
  PERFORM public.end_crew(uid, public.member_uid(p_member));
END;
$$;

-- ─── letters ────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.send_letter(p_to UUID, p_body TEXT, p_slow BOOLEAN DEFAULT FALSE)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid  UUID := public.gathering_member();
  rdr  UUID := public.member_uid(p_to);
  body TEXT := btrim(COALESCE(p_body, ''));
  v_id UUID;
BEGIN
  IF rdr IS NULL OR NOT public.is_crew(uid, rdr) THEN
    RAISE EXCEPTION 'crew_only' USING ERRCODE = '42501';
  END IF;
  IF body = '' OR char_length(body) > 1000 THEN
    RAISE EXCEPTION 'bad_length' USING ERRCODE = '22001';
  END IF;
  -- One a day to each crewmate, by the writer's local day. A held letter
  -- doesn't use it up: rewrite and send again.
  IF EXISTS (
    SELECT 1 FROM public.letters
    WHERE from_id = uid AND to_id = rdr AND screen IS DISTINCT FROM 'held'
      AND (created_at AT TIME ZONE COALESCE((SELECT timezone FROM public.profiles WHERE id = uid), 'UTC'))::date
          = public.user_local_date(uid)) THEN
    RAISE EXCEPTION 'one_a_day' USING ERRCODE = '54000';
  END IF;
  INSERT INTO public.letters (from_id, to_id, body, slow, deliver_at)
  VALUES (uid, rdr, body, COALESCE(p_slow, FALSE),
          CASE WHEN p_slow THEN public.slow_delivery(rdr) ELSE now() + interval '1 hour' END)
  RETURNING id INTO v_id;
  RETURN public.letter_thread(uid, rdr);
END;
$$;

-- Internal: one thread as `p_me` sees it.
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
      WHERE from_id = p_me AND to_id = p_other AND screen IS DISTINCT FROM 'held'
        AND (created_at AT TIME ZONE COALESCE((SELECT timezone FROM public.profiles WHERE id = p_me), 'UTC'))::date
            = public.user_local_date(p_me)),
    'letters', COALESCE((
      SELECT jsonb_agg(x.j ORDER BY x.at) FROM (
        -- What they sent and has arrived.
        SELECT l.deliver_at AS at, jsonb_build_object(
          'id', l.id, 'mine', FALSE, 'body', l.body, 'at', l.deliver_at, 'unread', l.read_at IS NULL) AS j
        FROM public.letters l
        WHERE l.from_id = p_other AND l.to_id = p_me AND public.letter_arrived(l)
        UNION ALL
        -- What I sent, while we're crew: never more than "on its way".
        SELECT l.created_at, jsonb_build_object(
          'id', l.id, 'mine', TRUE, 'body', l.body, 'at', l.created_at, 'slow', l.slow,
          'state', CASE WHEN l.screen IS NULL THEN 'pending' WHEN l.screen = 'held' THEN 'held' ELSE 'sent' END,
          'reason', l.screen_reason)
        FROM public.letters l
        WHERE l.from_id = p_me AND l.to_id = p_other AND l.dropped_at IS NULL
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
       SELECT 1 FROM public.letters l WHERE l.from_id = other AND l.to_id = uid AND public.letter_arrived(l))) THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;
  RETURN public.letter_thread(uid, other);
END;
$$;

-- Every thread: current crew first-class, ex-crew only for letters you kept.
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
                 WHERE l.from_id = t.other AND l.to_id = uid AND l.read_at IS NULL AND public.letter_arrived(l)),
      'last_at', (SELECT max(l.deliver_at) FROM public.letters l
                  WHERE l.from_id = t.other AND l.to_id = uid AND public.letter_arrived(l)))
      ORDER BY t.crew DESC, p.alias)
    FROM (
      SELECT CASE WHEN c.a = uid THEN c.b ELSE c.a END AS other, TRUE AS crew
      FROM public.crew c WHERE c.a = uid OR c.b = uid
      UNION
      SELECT DISTINCT l.from_id, FALSE FROM public.letters l
      WHERE l.to_id = uid AND public.letter_arrived(l) AND NOT public.is_crew(uid, l.from_id)) t
    JOIN public.member_profiles p ON p.user_id = t.other), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.letters_unread()
RETURNS INTEGER
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT count(*)::INT FROM public.letters l
  WHERE l.to_id = auth.uid() AND l.read_at IS NULL AND public.letter_arrived(l);
$$;

CREATE OR REPLACE FUNCTION public.mark_letters_read(p_member UUID)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  UPDATE public.letters l SET read_at = now()
  WHERE l.to_id = auth.uid() AND l.from_id = public.member_uid(p_member)
    AND l.read_at IS NULL AND public.letter_arrived(l);
$$;

-- The reader reports a letter: it's hidden, crew ends quietly, an admin sees it.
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
  RETURN TRUE;
END;
$$;

-- ─── Crew wall ──────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.set_crew_wall(p_members UUID[])
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid  UUID := public.gathering_member();
  ids  UUID[];
BEGIN
  SELECT COALESCE(array_agg(DISTINCT public.member_uid(m)), '{}') INTO ids FROM unnest(COALESCE(p_members, '{}')) m;
  IF array_length(ids, 1) > 8 THEN
    RAISE EXCEPTION 'too_many' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (SELECT 1 FROM unnest(ids) i WHERE i IS NULL OR NOT public.is_crew(uid, i)) THEN
    RAISE EXCEPTION 'crew_only' USING ERRCODE = '42501';
  END IF;
  DELETE FROM public.crew_wall WHERE owner_id = uid;
  INSERT INTO public.crew_wall (owner_id, member_id) SELECT uid, i FROM unnest(ids) i;
END;
$$;

-- ─── Driftwood wall ─────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.driftwood_view(p_owner UUID, p_viewer UUID)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(jsonb_agg(x.j ORDER BY x.at DESC), '[]'::jsonb) FROM (
    SELECT n.created_at AS at, jsonb_build_object(
      'id', n.id, 'alias', p.alias, 'avatar', p.avatar, 'body', n.body, 'at', n.created_at,
      'mine', n.author_id = p_viewer) AS j
    FROM public.driftwood_notes n JOIN public.member_profiles p ON p.user_id = n.author_id
    WHERE n.owner_id = p_owner AND n.screen = 'ok' AND n.hidden_at IS NULL
      AND public.is_crew(n.owner_id, n.author_id)
    ORDER BY n.created_at DESC
    LIMIT 12) x;
$$;

CREATE OR REPLACE FUNCTION public.write_driftwood(p_owner UUID, p_body TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid   UUID := public.gathering_member();
  owner UUID := public.member_uid(p_owner);
  body  TEXT := btrim(COALESCE(p_body, ''));
BEGIN
  IF owner IS NULL OR NOT public.is_crew(uid, owner) THEN
    RAISE EXCEPTION 'crew_only' USING ERRCODE = '42501';
  END IF;
  IF body = '' OR char_length(body) > 140 THEN
    RAISE EXCEPTION 'bad_length' USING ERRCODE = '22001';
  END IF;
  IF EXISTS (SELECT 1 FROM public.driftwood_notes
             WHERE owner_id = owner AND author_id = uid AND screen IS DISTINCT FROM 'held'
               AND created_at > now() - interval '7 days') THEN
    RAISE EXCEPTION 'one_a_week' USING ERRCODE = '54000';
  END IF;
  INSERT INTO public.driftwood_notes (owner_id, author_id, body) VALUES (owner, uid, body);
  RETURN public.get_cabin(p_owner);
END;
$$;

CREATE OR REPLACE FUNCTION public.hide_driftwood(p_note UUID)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  UPDATE public.driftwood_notes SET hidden_at = now() WHERE id = p_note AND owner_id = auth.uid();
$$;

CREATE OR REPLACE FUNCTION public.report_driftwood(p_note UUID, p_reason TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := auth.uid();
  n   public.driftwood_notes%ROWTYPE;
BEGIN
  SELECT * INTO n FROM public.driftwood_notes WHERE id = p_note AND owner_id = uid AND screen = 'ok';
  IF uid IS NULL OR NOT FOUND THEN
    RETURN FALSE;
  END IF;
  PERFORM public.file_user_report('driftwood_note', n.id, n.author_id, uid, COALESCE(p_reason, 'other'), n.body);
  UPDATE public.driftwood_notes SET hidden_at = now() WHERE id = n.id;
  PERFORM public.end_crew(uid, n.author_id);
  RETURN TRUE;
END;
$$;

-- ─── Cabins: your own (067's view, plus battery and walls) and a crewmate's ──
CREATE OR REPLACE FUNCTION public.crew_wall_view(p_owner UUID, p_with_ids BOOLEAN)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  -- Unranked: shuffled on every read.
  SELECT COALESCE(jsonb_agg(
    CASE WHEN p_with_ids THEN jsonb_build_object('id', p.public_id, 'alias', p.alias, 'avatar', p.avatar)
         ELSE jsonb_build_object('alias', p.alias, 'avatar', p.avatar) END
    ORDER BY random()), '[]'::jsonb)
  FROM public.crew_wall w JOIN public.member_profiles p ON p.user_id = w.member_id
  WHERE w.owner_id = p_owner AND public.is_crew(w.owner_id, w.member_id);
$$;

CREATE OR REPLACE FUNCTION public.cabin_view(p_uid UUID)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object(
    'member',     public.is_keeper(p_uid),
    'alias',      m.alias,
    'can_reroll', m.alias_rerolls = 0,
    'avatar',     m.avatar,
    'cabin',      m.cabin,
    'battery',    public.battery_of(p_uid),
    'crew_wall',  public.crew_wall_view(p_uid, TRUE),
    'driftwood',  public.driftwood_view(p_uid, p_uid),
    'note', (
      SELECT jsonb_build_object(
        'body',   n.body,
        'state',  COALESCE(n.screen, 'pending'),
        'reason', n.screen_reason)
      FROM public.cabin_notes n
      WHERE n.owner_id = p_uid AND n.superseded_at IS NULL
      ORDER BY n.created_at DESC
      LIMIT 1))
  FROM public.member_profiles m
  WHERE m.user_id = p_uid;
$$;

-- A crewmate's Cabin, as a visitor sees it. Crew only.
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

-- 068's get_crew, plus each crewmate's battery and whether they're on your wall.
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
        'on_wall', EXISTS (SELECT 1 FROM public.crew_wall w WHERE w.owner_id = uid AND w.member_id = p.user_id))
        ORDER BY c.created_at)
      FROM public.crew c
      JOIN public.member_profiles p ON p.user_id = CASE WHEN c.a = uid THEN c.b ELSE c.a END
      WHERE c.a = uid OR c.b = uid), '[]'::jsonb));
END;
$$;

-- ─── Low battery: no wake-up pings (068's start_shift_now, one more filter) ──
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
      AND public.battery_of(p.user_id) <> 'low'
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

-- ─── screening: letters and Driftwood notes ─────────────────────────────────
-- 052's rules: crisis is held (no strike); sexual, harm and minor strike.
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
  ELSE
    RAISE EXCEPTION 'bad table %', p_table;
  END IF;
  IF v_author IS NULL THEN
    RETURN 'already_screened';
  END IF;
  IF p_verdict = 'held' AND p_reason IN ('sexual', 'harm', 'minor') THEN
    PERFORM public.record_strike(v_author, p_reason);
  END IF;
  RETURN p_verdict;
END;
$$;


-- ─── strikes and rescreen: 067's bodies, plus letters and Driftwood notes ───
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
    ORDER BY created_at
    LIMIT 100
  LOOP
    IF r.screen_attempts >= 6 THEN
      IF r.tbl = 'cabin_notes' THEN
        PERFORM public.apply_cabin_screen(r.id, 'held', 'review');
      ELSIF r.tbl IN ('letters', 'driftwood_notes') THEN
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
      ELSE
        UPDATE public.driftwood_notes SET screen_attempts = screen_attempts + 1 WHERE id = r.id;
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

-- ─── grants ─────────────────────────────────────────────────────────────────
REVOKE EXECUTE ON FUNCTION
  public.battery_of(UUID), public.is_crew(UUID, UUID), public.member_uid(UUID), public.slow_delivery(UUID),
  public.letter_arrived(public.letters), public.end_crew(UUID, UUID), public.letter_thread(UUID, UUID),
  public.driftwood_view(UUID, UUID), public.crew_wall_view(UUID, BOOLEAN), public.apply_text_screen(TEXT, UUID, TEXT, TEXT),
  public.set_battery(TEXT), public.send_letter(UUID, TEXT, BOOLEAN), public.get_letter_thread(UUID),
  public.get_letters(), public.letters_unread(), public.mark_letters_read(UUID), public.report_letter(UUID, TEXT),
  public.set_crew_wall(UUID[]), public.write_driftwood(UUID, TEXT), public.hide_driftwood(UUID),
  public.report_driftwood(UUID, TEXT), public.get_cabin(UUID)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION
  public.set_battery(TEXT), public.send_letter(UUID, TEXT, BOOLEAN), public.get_letter_thread(UUID),
  public.get_letters(), public.letters_unread(), public.mark_letters_read(UUID), public.report_letter(UUID, TEXT),
  public.set_crew_wall(UUID[]), public.write_driftwood(UUID, TEXT), public.hide_driftwood(UUID),
  public.report_driftwood(UUID, TEXT), public.get_cabin(UUID)
TO authenticated;
GRANT EXECUTE ON FUNCTION public.apply_text_screen(TEXT, UUID, TEXT, TEXT) TO service_role;
