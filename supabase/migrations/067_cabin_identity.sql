-- Migration 067: identity and the Cabin (v3, step C2).
--
-- Every member gets a generated alias, an avatar built from drawn parts and a
-- Cabin (a ship's cabin below deck) with one pinned note about themselves.
-- None of it ever joins to bottles: an alias can't be traced to anything
-- someone threw. Clients reach these tables only through the RPCs below.
--
-- Members only (is_keeper). A lapsed member still reads their Cabin, frozen;
-- every write needs a live membership.

-- ─── tables ─────────────────────────────────────────────────────────────────
CREATE TABLE public.member_profiles (
  user_id       UUID PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  -- From the word lists below, never typed: no screening needed.
  alias         TEXT NOT NULL UNIQUE,
  alias_rerolls SMALLINT NOT NULL DEFAULT 0 CHECK (alias_rerolls BETWEEN 0 AND 1),
  avatar        JSONB NOT NULL,
  cabin         JSONB NOT NULL DEFAULT '{"wood": "teak", "blanket": "seafoam"}',
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- The pinned note. Each save is a new row, screened on insert like a bottle;
-- the newest passed one is what others will see, older ones are superseded.
CREATE TABLE public.cabin_notes (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id        UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  body            TEXT NOT NULL CHECK (char_length(body) BETWEEN 1 AND 280),
  screen          TEXT CHECK (screen IN ('ok', 'held')),
  screen_reason   TEXT,
  screen_attempts SMALLINT NOT NULL DEFAULT 0,
  -- clock_timestamp: two saves in one transaction still order newest-first.
  created_at      TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  superseded_at   TIMESTAMPTZ
);
CREATE INDEX cabin_notes_owner_idx ON public.cabin_notes (owner_id, created_at DESC);
CREATE INDEX cabin_notes_unscreened_idx ON public.cabin_notes (created_at) WHERE screen IS NULL;

ALTER TABLE public.member_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cabin_notes     ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.member_profiles, public.cabin_notes FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.member_profiles, public.cabin_notes TO service_role;

-- Same guard and screen as every other text that reaches people (051, 063).
CREATE TRIGGER cabin_notes_guard BEFORE INSERT ON public.cabin_notes
  FOR EACH ROW EXECUTE FUNCTION public.guard_user_content('body');
CREATE TRIGGER cabin_notes_screen AFTER INSERT ON public.cabin_notes
  FOR EACH ROW EXECUTE FUNCTION public.screen_new_social();

-- ─── aliases ────────────────────────────────────────────────────────────────
-- "Quiet Heron". 48 × 48 = 2,304 pairs.
-- ponytail: past ~1,500 members pairs run short and the number suffix kicks
-- in ("Quiet Heron 7"); add a third word list then.
CREATE OR REPLACE FUNCTION public.new_alias()
RETURNS TEXT
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  adj  TEXT[] := ARRAY[
    'Quiet', 'Gentle', 'Drifting', 'Sleepy', 'Patient', 'Wandering', 'Moonlit', 'Misty',
    'Lantern', 'Tidal', 'Salt', 'Silver', 'Hushed', 'Dreaming', 'Slow', 'Soft',
    'Starlit', 'Foggy', 'Mellow', 'Kind', 'Brave', 'Curious', 'Thoughtful', 'Lucky',
    'Windward', 'Leeward', 'Northern', 'Southern', 'Evening', 'Morning', 'Midnight', 'Dawn',
    'Amber', 'Indigo', 'Sea-Green', 'Pearl', 'Driftwood', 'Harbour', 'Coastal', 'Rainy',
    'Snowy', 'Sunny', 'Little', 'Old', 'Humble', 'Steady', 'Hopeful', 'Cosy'];
  noun TEXT[] := ARRAY[
    'Heron', 'Otter', 'Seal', 'Puffin', 'Crab', 'Octopus', 'Turtle', 'Walrus',
    'Gull', 'Tern', 'Pelican', 'Cormorant', 'Albatross', 'Petrel', 'Plover', 'Sandpiper',
    'Whale', 'Dolphin', 'Porpoise', 'Narwhal', 'Manatee', 'Seahorse', 'Starfish', 'Urchin',
    'Jellyfish', 'Anemone', 'Lobster', 'Shrimp', 'Mackerel', 'Herring', 'Eel', 'Ray',
    'Lighthouse', 'Lantern', 'Anchor', 'Buoy', 'Compass', 'Harbour', 'Tide', 'Current',
    'Driftwood', 'Pebble', 'Shell', 'Kelp', 'Reef', 'Dune', 'Cove', 'Wave'];
  v    TEXT;
  i    INT;
BEGIN
  FOR i IN 1..20 LOOP
    v := adj[1 + floor(random() * array_length(adj, 1))::INT] || ' '
      || noun[1 + floor(random() * array_length(noun, 1))::INT];
    IF split_part(v, ' ', 1) <> split_part(v, ' ', 2)
       AND NOT EXISTS (SELECT 1 FROM public.member_profiles WHERE alias = v) THEN
      RETURN v;
    END IF;
  END LOOP;
  -- Crowded: a number keeps it unique.
  LOOP
    v := v || ' ' || (2 + floor(random() * 98))::INT;
    IF NOT EXISTS (SELECT 1 FROM public.member_profiles WHERE alias = v) THEN
      RETURN v;
    END IF;
    v := split_part(v, ' ', 1) || ' ' || split_part(v, ' ', 2);
  END LOOP;
END;
$$;

-- ─── avatar and cabin checks ────────────────────────────────────────────────
-- Mirrors apps/web/lib/avatar/avatar.ts (SPECIES, EYES, HATS, NECKS, ACCENTS).
CREATE OR REPLACE FUNCTION public.valid_avatar(p JSONB)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_typeof(p) = 'object'
    AND (SELECT count(*) FROM jsonb_object_keys(p)) = 7
    AND p ->> 'species' = ANY (ARRAY['otter', 'seal', 'heron', 'puffin', 'crab', 'octopus', 'turtle', 'walrus'])
    AND jsonb_typeof(p -> 'coat') = 'number' AND (p ->> 'coat') IN ('0', '1', '2', '3')
    AND p ->> 'eyes' = ANY (ARRAY['dot', 'shine', 'sleepy', 'happy'])
    AND p ->> 'hat' = ANY (ARRAY['none', 'beanie', 'souwester', 'captain', 'bucket', 'beret', 'shells'])
    AND p ->> 'neck' = ANY (ARRAY['none', 'scarf', 'bandana', 'bowtie', 'collar', 'necklace'])
    AND p ->> 'accent' = ANY (ARRAY['seafoam', 'coral', 'butter', 'lilac', 'sky', 'rose', 'sage', 'rust'])
    AND jsonb_typeof(p -> 'blush') = 'boolean';
$$;

-- ponytail: teak only until decor unlocks exist (Wave 5); driftwood and
-- captain's brass are drawn and waiting in lib/cabin/scene.ts.
CREATE OR REPLACE FUNCTION public.valid_cabin(p JSONB)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_typeof(p) = 'object'
    AND (SELECT count(*) FROM jsonb_object_keys(p)) = 2
    AND p ->> 'wood' = 'teak'
    AND p ->> 'blanket' = ANY (ARRAY['seafoam', 'coral', 'butter', 'lilac', 'sky', 'rose', 'sage', 'rust']);
$$;

CREATE OR REPLACE FUNCTION public.random_avatar()
RETURNS JSONB
LANGUAGE sql
VOLATILE
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object(
    'species', (ARRAY['otter', 'seal', 'heron', 'puffin', 'crab', 'octopus', 'turtle', 'walrus'])[1 + floor(random() * 8)::INT],
    'coat',    floor(random() * 4)::INT,
    'eyes',    (ARRAY['dot', 'shine'])[1 + floor(random() * 2)::INT],
    'hat',     'none',
    'neck',    'none',
    'accent',  (ARRAY['seafoam', 'coral', 'butter', 'lilac', 'sky', 'rose', 'sage', 'rust'])[1 + floor(random() * 8)::INT],
    'blush',   random() < 0.5);
$$;

-- ─── the member's own Cabin ─────────────────────────────────────────────────
-- Internal: what the owner sees. note.state is pending | ok | held.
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

-- The Cabin, made on a member's first visit. A non-member who never had one
-- gets {member: false}; a lapsed member gets theirs, frozen.
CREATE OR REPLACE FUNCTION public.get_my_cabin()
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
  IF NOT EXISTS (SELECT 1 FROM public.member_profiles WHERE user_id = uid) THEN
    IF NOT public.is_keeper(uid) THEN
      RETURN jsonb_build_object('member', FALSE);
    END IF;
    -- Two tabs on a first visit: the unique alias or key may collide once.
    BEGIN
      INSERT INTO public.member_profiles (user_id, alias, avatar)
      VALUES (uid, public.new_alias(), public.random_avatar());
    EXCEPTION WHEN unique_violation THEN
      NULL;
    END;
  END IF;
  RETURN public.cabin_view(uid);
END;
$$;

-- Internal: every write starts here.
CREATE OR REPLACE FUNCTION public.cabin_writer()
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
  IF NOT EXISTS (SELECT 1 FROM public.member_profiles WHERE user_id = uid) THEN
    RAISE EXCEPTION 'no_cabin' USING ERRCODE = 'P0002';
  END IF;
  IF EXISTS (SELECT 1 FROM public.profiles WHERE id = uid AND suspended_at IS NOT NULL) THEN
    RAISE EXCEPTION 'account_suspended' USING ERRCODE = '42501';
  END IF;
  RETURN uid;
END;
$$;

-- One new name, once ever.
CREATE OR REPLACE FUNCTION public.reroll_alias()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.cabin_writer();
BEGIN
  UPDATE public.member_profiles
  SET alias = public.new_alias(), alias_rerolls = alias_rerolls + 1, updated_at = now()
  WHERE user_id = uid AND alias_rerolls = 0;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'reroll_used' USING ERRCODE = '22023';
  END IF;
  RETURN public.cabin_view(uid);
END;
$$;

CREATE OR REPLACE FUNCTION public.save_avatar(p_avatar JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.cabin_writer();
BEGIN
  IF NOT public.valid_avatar(p_avatar) THEN
    RAISE EXCEPTION 'bad_avatar' USING ERRCODE = '22023';
  END IF;
  UPDATE public.member_profiles SET avatar = p_avatar, updated_at = now() WHERE user_id = uid;
  RETURN public.cabin_view(uid);
END;
$$;

CREATE OR REPLACE FUNCTION public.save_cabin(p_cabin JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.cabin_writer();
BEGIN
  IF NOT public.valid_cabin(p_cabin) THEN
    RAISE EXCEPTION 'bad_cabin' USING ERRCODE = '22023';
  END IF;
  UPDATE public.member_profiles SET cabin = p_cabin, updated_at = now() WHERE user_id = uid;
  RETURN public.cabin_view(uid);
END;
$$;

-- Pin a new note (screened before anyone else sees it) or, with empty text,
-- take the note down. 20 saves a day: each one costs a screen.
CREATE OR REPLACE FUNCTION public.save_cabin_note(p_body TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid  UUID := public.cabin_writer();
  body TEXT := btrim(COALESCE(p_body, ''));
BEGIN
  IF char_length(body) > 280 THEN
    RAISE EXCEPTION 'note_too_long' USING ERRCODE = '22001';
  END IF;
  IF body = '' THEN
    UPDATE public.cabin_notes SET superseded_at = now()
    WHERE owner_id = uid AND superseded_at IS NULL;
    RETURN public.cabin_view(uid);
  END IF;
  IF (SELECT count(*) FROM public.cabin_notes
      WHERE owner_id = uid AND created_at > now() - interval '1 day') >= 20 THEN
    RAISE EXCEPTION 'rate_limited' USING ERRCODE = '54000';
  END IF;
  -- A held or waiting draft gives way to the new one; a passed note stays
  -- up until the new one passes.
  UPDATE public.cabin_notes SET superseded_at = now()
  WHERE owner_id = uid AND superseded_at IS NULL AND screen IS DISTINCT FROM 'ok';
  INSERT INTO public.cabin_notes (owner_id, body) VALUES (uid, body);
  RETURN public.cabin_view(uid);
END;
$$;

-- ─── the screen's verdict on a note ─────────────────────────────────────────
-- 052's rules: crisis is held (no strike); sexual, harm and minor strike.
-- ponytail: held notes aren't queued for admins; the owner just rewrites.
-- Queue them when the vvs console learns v3 kinds.
CREATE OR REPLACE FUNCTION public.apply_cabin_screen(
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
  v_owner UUID;
BEGIN
  IF p_verdict = 'crisis' THEN
    p_verdict := 'held';
    p_reason  := 'crisis';
  END IF;
  IF p_verdict NOT IN ('ok', 'held') THEN
    RAISE EXCEPTION 'bad verdict %', p_verdict;
  END IF;
  UPDATE public.cabin_notes
  SET screen = p_verdict, screen_reason = CASE WHEN p_verdict = 'held' THEN p_reason END
  WHERE id = p_id AND screen IS NULL
  RETURNING owner_id INTO v_owner;
  IF NOT FOUND THEN
    RETURN 'already_screened'; -- pg_net may deliver twice, or the row is gone
  END IF;
  IF p_verdict = 'ok' THEN
    -- Only the newest live note counts; a passed note that lost the race to a
    -- newer save is set aside.
    UPDATE public.cabin_notes o SET superseded_at = now()
    WHERE o.owner_id = v_owner AND o.id <> p_id AND o.superseded_at IS NULL
      AND o.created_at < (SELECT created_at FROM public.cabin_notes WHERE id = p_id);
  ELSIF p_reason IN ('sexual', 'harm', 'minor') THEN
    PERFORM public.record_strike(v_owner, p_reason);
  END IF;
  RETURN p_verdict;
END;
$$;

-- ─── rescreen: 063's body, plus Cabin notes ─────────────────────────────────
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
    ORDER BY created_at
    LIMIT 100
  LOOP
    IF r.screen_attempts >= 6 THEN
      IF r.tbl = 'cabin_notes' THEN
        PERFORM public.apply_cabin_screen(r.id, 'held', 'review');
      ELSE
        PERFORM public.apply_kayak_screen(r.tbl, r.id, 'held', 'review');
      END IF;
    ELSE
      IF r.tbl = 'kayak_notes' THEN
        UPDATE public.kayak_notes SET screen_attempts = screen_attempts + 1 WHERE id = r.id;
      ELSIF r.tbl = 'kayak_comments' THEN
        UPDATE public.kayak_comments SET screen_attempts = screen_attempts + 1 WHERE id = r.id;
      ELSE
        UPDATE public.cabin_notes SET screen_attempts = screen_attempts + 1 WHERE id = r.id;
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

-- ─── strikes: 065's body, plus Cabin notes ─────────────────────────────────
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

-- ─── grants ─────────────────────────────────────────────────────────────────
REVOKE EXECUTE ON FUNCTION
  public.new_alias(), public.valid_avatar(JSONB), public.valid_cabin(JSONB), public.random_avatar(),
  public.cabin_view(UUID), public.cabin_writer(), public.apply_cabin_screen(UUID, TEXT, TEXT),
  public.get_my_cabin(), public.reroll_alias(), public.save_avatar(JSONB), public.save_cabin(JSONB),
  public.save_cabin_note(TEXT)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION
  public.get_my_cabin(), public.reroll_alias(), public.save_avatar(JSONB), public.save_cabin(JSONB),
  public.save_cabin_note(TEXT)
TO authenticated;
GRANT EXECUTE ON FUNCTION public.apply_cabin_screen(UUID, TEXT, TEXT) TO service_role;
