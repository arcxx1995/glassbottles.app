-- Migration 071: Chain Story, prompts and keepsakes (v3, C5b).
--
-- Chain Story: 3 to 5 people write one line each in turn, a minute a turn, for
-- six rounds, from an opening line. A missed turn passes; a line is screened
-- before the others see it (a held one just leaves a gap). The finished story
-- is a keepsake in every Cabin that stayed to the end. Sand Drawing prompts are
-- seeded here too, so begin_room changes once.

CREATE TABLE public.story_openers (id SERIAL PRIMARY KEY, body TEXT NOT NULL UNIQUE);
CREATE TABLE public.sand_prompts  (id SERIAL PRIMARY KEY, body TEXT NOT NULL UNIQUE);
ALTER TABLE public.story_openers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sand_prompts  ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.story_openers, public.sand_prompts FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.story_openers, public.sand_prompts TO service_role;

INSERT INTO public.story_openers (body) VALUES
  ('The lighthouse keeper found a bottle on the stairs that hadn''t been there yesterday.'),
  ('Every night at exactly 3:17, the tide brought back one small, polite thing.'),
  ('The ferry was empty except for a crab wearing a very small scarf.'),
  ('Nobody in the harbour town remembered planting the orange tree on the pier.'),
  ('The map in the attic had one island drawn in pencil, and it was moving.'),
  ('On the quietest night of the year, the sea started humming a song I knew.'),
  ('The library on the cliff only opened when it rained.'),
  ('My grandmother''s compass never pointed north; it pointed to whoever needed help.'),
  ('The otter left a stone on my windowsill every morning for a week.'),
  ('At low tide, a staircase appeared in the sand and went down.'),
  ('The last bus of the night stopped somewhere that wasn''t on the route.'),
  ('A seagull delivered a letter addressed to someone I used to be.'),
  ('The snow fell upward for exactly one minute, and then everyone pretended it hadn''t.'),
  ('There was a door in the lighthouse that only opened from the other side.'),
  ('The café at the end of the pier served one dish, and it was different for everyone.'),
  ('The moon was late, and the stars were getting worried.'),
  ('I found a jar of fog labelled with my handwriting.'),
  ('The tide went out and, for the first time in a hundred years, did not come back.'),
  ('The whale surfaced beside our little boat and seemed to be waiting for an answer.'),
  ('Someone had been tending the garden on the abandoned ship.'),
  ('Every shell on that beach had a tiny word written inside it.'),
  ('The radio only picked up one station, and it was reading out tomorrow''s weather for a town that didn''t exist.'),
  ('We were told never to whistle on the night ferry, and then somebody did.'),
  ('The kite came back down with a key tied to its string.'),
  ('The old fisherman said the fog was shy, and that you had to be patient with it.'),
  ('The puffins had started building something on the rocks, and it wasn''t a nest.'),
  ('My reflection in the rock pool blinked a second after I did.'),
  ('The postcard showed our house, but with a light on in a room we don''t have.'),
  ('On the first warm day of spring, the boats all turned to face the same way.'),
  ('The bakery opened at midnight for anyone who couldn''t sleep.');

INSERT INTO public.sand_prompts (body) VALUES
  ('A lighthouse at night'),
  ('Your favourite sea creature'),
  ('A boat you''d like to live on'),
  ('The view from a window you love'),
  ('A cup of something warm'),
  ('The moon over the water'),
  ('A tiny island with one tree'),
  ('A whale saying hello'),
  ('Something you''d find in a rock pool'),
  ('A cozy reading corner'),
  ('A storm, from inside'),
  ('A garden by the sea'),
  ('A shell with a secret'),
  ('Footprints on the beach'),
  ('A message in a bottle'),
  ('A sleepy cat on a boat'),
  ('Fish in a school, going somewhere'),
  ('A hot air balloon over the sea'),
  ('A jellyfish lantern'),
  ('Your perfect sandwich'),
  ('A pier at sunset'),
  ('A treasure map'),
  ('A crab having a good day'),
  ('Rain on a window'),
  ('A kite in the wind'),
  ('An octopus juggling'),
  ('A campfire on the beach'),
  ('A snail racing a turtle'),
  ('A fishing hut'),
  ('The stars as a map'),
  ('A mermaid''s kitchen'),
  ('A sea monster who is shy'),
  ('Waves'),
  ('A sailboat with patched sails'),
  ('A bird you''d like to be'),
  ('A sandcastle city'),
  ('A walk in the fog'),
  ('A tea party under the sea'),
  ('Something that makes you calm'),
  ('A door to somewhere better');

-- ─── turns ──────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.story_seats(p_room UUID)
RETURNS INTEGER
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT GREATEST(count(*), 1)::INT FROM public.room_members WHERE room_id = p_room AND turn_order IS NOT NULL;
$$;

CREATE OR REPLACE FUNCTION public.story_turns(p_room UUID)
RETURNS INTEGER
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT 6 * public.story_seats(p_room);
$$;

-- The turn running now: one minute each, from the start.
CREATE OR REPLACE FUNCTION public.story_turn(p_room UUID)
RETURNS INTEGER
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT LEAST(floor(extract(epoch FROM now() - starts_at) / 60)::INT, public.story_turns(p_room) - 1)
  FROM public.rooms WHERE id = p_room AND starts_at IS NOT NULL;
$$;

CREATE OR REPLACE FUNCTION public.post_story_line(p_room UUID, p_body TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid  UUID := public.gathering_member();
  r    public.rooms%ROWTYPE;
  t    INT;
  body TEXT := btrim(COALESCE(p_body, ''));
BEGIN
  SELECT * INTO r FROM public.rooms WHERE id = p_room;
  t := public.story_turn(p_room);
  IF r.kind IS DISTINCT FROM 'chain_story' OR r.starts_at IS NULL OR NOT public.room_live(r)
     OR NOT EXISTS (SELECT 1 FROM public.room_members WHERE room_id = p_room AND user_id = uid AND left_at IS NULL
                    AND turn_order = t % public.story_seats(p_room)) THEN
    RAISE EXCEPTION 'not_your_turn' USING ERRCODE = '22023';
  END IF;
  IF body = '' OR char_length(body) > 140 THEN
    RAISE EXCEPTION 'bad_length' USING ERRCODE = '22001';
  END IF;
  IF EXISTS (SELECT 1 FROM public.room_lines WHERE room_id = p_room AND kind = 'story' AND turn = t) THEN
    RAISE EXCEPTION 'already_written' USING ERRCODE = '23505';
  END IF;
  INSERT INTO public.room_lines (room_id, user_id, kind, turn, body) VALUES (p_room, uid, 'story', t, body);
  PERFORM public.room_ping(p_room);
END;
$$;

-- ─── keepsakes: finished stories you stayed for ─────────────────────────────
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
      WHERE a.user_id = uid AND a.kind = 'chain_story'), '[]'::jsonb));
END;
$$;

-- ─── begin_room and get_room (070's, plus prompts and the story) ────────────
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
  SET prompt = CASE kind
        WHEN 'chain_story'  THEN (SELECT body FROM public.story_openers ORDER BY random() LIMIT 1)
        WHEN 'sand_drawing' THEN (SELECT body FROM public.sand_prompts ORDER BY random() LIMIT 1)
      END,
      starts_at = now(),
      length_min = CASE WHEN kind = 'chain_story' THEN 6 * public.room_headcount(p_room) ELSE length_min END,
      ends_at = now() + make_interval(mins => CASE WHEN kind = 'chain_story' THEN 6 * public.room_headcount(p_room) ELSE length_min END)
  WHERE id = p_room;
  PERFORM public.room_ping(p_room);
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

-- ─── join_room: Quiet Shift rooms only (068's, one more check) ──────────────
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
  -- Tables are joined through find_table, before they begin (070).
  IF NOT FOUND OR r.kind <> 'quiet_shift' OR NOT public.room_open(r) THEN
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

-- ─── grants ─────────────────────────────────────────────────────────────────
REVOKE EXECUTE ON FUNCTION
  public.story_seats(UUID), public.story_turns(UUID), public.story_turn(UUID),
  public.post_story_line(UUID, TEXT), public.get_keepsakes()
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.post_story_line(UUID, TEXT), public.get_keepsakes() TO authenticated;
