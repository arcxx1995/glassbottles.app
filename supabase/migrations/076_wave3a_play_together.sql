-- Migration 076: Wave 3a, play together (v3).
--
-- Night Watch: a room that only opens 23:00–04:00 in each member's own time.
--   Preset lines anyone can say, plus one short free line a visit, screened
--   before others see it (crisis → held, helplines). Up to 12 people.
-- Blackout Tide: a table of 2–6 for 10 minutes. Everyone gets the same public-
--   domain page and keeps words; the rest blacks out. A poem is word indices
--   only, so there is nothing to screen. The gallery is kept in Cabins.
-- Sea Shanty: a table of up to 4 for 10 minutes. A 16-step loop; each player
--   claims one of five instruments (a row). Patterns only, kept in Cabins.
-- Constellation Night: a table of 3–5 for 15 minutes. One shared star field
--   (drawn from the room id on the client); each joins stars into a shape,
--   then names it with one myth line (screened). Kept in Cabins.

-- ─── rooms learn four kinds ─────────────────────────────────────────────────
ALTER TABLE public.rooms DROP CONSTRAINT IF EXISTS rooms_kind_check;
ALTER TABLE public.rooms ADD CONSTRAINT rooms_kind_check
  CHECK (kind IN ('quiet_shift', 'deep_water', 'chain_story', 'sand_drawing', 'tidy_tide',
                  'night_watch', 'blackout_tide', 'sea_shanty', 'constellation'));
ALTER TABLE public.notices DROP CONSTRAINT IF EXISTS notices_kind_check;
ALTER TABLE public.notices ADD CONSTRAINT notices_kind_check
  CHECK (kind IN ('quiet_shift', 'deep_water', 'chain_story', 'sand_drawing', 'tidy_tide',
                  'blackout_tide', 'sea_shanty', 'constellation'));

-- Lines: Night Watch presets (an index, no text) and free lines; constellation myths.
ALTER TABLE public.room_lines DROP CONSTRAINT IF EXISTS room_lines_kind_check;
ALTER TABLE public.room_lines DROP CONSTRAINT IF EXISTS room_lines_check;
ALTER TABLE public.room_lines ADD CONSTRAINT room_lines_kind_check
  CHECK (kind IN ('answer', 'pass', 'story', 'preset', 'watch', 'myth'));
ALTER TABLE public.room_lines ADD CONSTRAINT room_lines_check
  CHECK ((kind IN ('pass', 'preset')) = (body IS NULL));

CREATE OR REPLACE FUNCTION public.table_spec(p_kind TEXT, OUT cap INT, OUT min INT, OUT length INT)
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
  SELECT c, m, l FROM (VALUES
    ('deep_water', 2, 2, 15),
    ('chain_story', 5, 3, 30),
    ('sand_drawing', 4, 2, 10),
    ('tidy_tide', 6, 1, 15),
    ('blackout_tide', 6, 2, 10),
    ('sea_shanty', 4, 1, 10),
    ('constellation', 5, 3, 15)) v(k, c, m, l)
  WHERE k = p_kind;
$$;

-- ─── Night Watch ────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.night_watch_open(p_uid UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT extract(hour FROM now() AT TIME ZONE COALESCE((SELECT timezone FROM public.profiles WHERE id = p_uid), 'UTC'))
         IN (23, 0, 1, 2, 3);
$$;

CREATE OR REPLACE FUNCTION public.get_night_watch()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid UUID := public.gathering_member();
BEGIN
  RETURN jsonb_build_object(
    'open', public.night_watch_open(uid),
    'here', (SELECT COALESCE(sum(public.room_headcount(r.id)), 0) FROM public.rooms r
             WHERE r.kind = 'night_watch' AND public.room_live(r)));
END;
$$;

-- Sit by the lantern: a live watch with room and time left, or a new one (an hour).
CREATE OR REPLACE FUNCTION public.join_night_watch()
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid    UUID := public.gathering_member();
  v_room UUID;
BEGIN
  IF NOT public.night_watch_open(uid) THEN
    RAISE EXCEPTION 'not_night' USING ERRCODE = '22023';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('night_watch'));
  SELECT r.id INTO v_room FROM public.rooms r JOIN public.room_members m ON m.room_id = r.id
  WHERE r.kind = 'night_watch' AND public.room_live(r) AND m.user_id = uid AND m.left_at IS NULL;
  IF v_room IS NOT NULL THEN
    RETURN v_room;
  END IF;
  SELECT r.id INTO v_room FROM public.rooms r
  WHERE r.kind = 'night_watch' AND public.room_live(r) AND r.ends_at > now() + interval '15 minutes'
    AND public.room_headcount(r.id) < 12
  ORDER BY public.room_headcount(r.id) DESC, r.created_at
  LIMIT 1;
  IF v_room IS NULL THEN
    INSERT INTO public.rooms (kind, length_min, starts_at, ends_at, cap)
    VALUES ('night_watch', 60, now(), now() + interval '60 minutes', 12) RETURNING id INTO v_room;
  END IF;
  PERFORM public.take_seat(uid, v_room);
  RETURN v_room;
END;
$$;

-- A preset (0–9, no text) at most every 20 seconds; one free line (≤80) a visit.
CREATE OR REPLACE FUNCTION public.post_watch_line(p_room UUID, p_preset INT, p_body TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid  UUID := public.gathering_member();
  r    public.rooms%ROWTYPE;
  body TEXT := btrim(COALESCE(p_body, ''));
BEGIN
  SELECT * INTO r FROM public.rooms WHERE id = p_room;
  IF r.kind IS DISTINCT FROM 'night_watch' OR NOT public.room_live(r)
     OR NOT EXISTS (SELECT 1 FROM public.room_members WHERE room_id = p_room AND user_id = uid AND left_at IS NULL) THEN
    RAISE EXCEPTION 'not_in_room' USING ERRCODE = '42501';
  END IF;
  IF p_preset IS NOT NULL THEN
    IF p_preset NOT BETWEEN 0 AND 9 THEN
      RAISE EXCEPTION 'bad_preset' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM public.room_lines WHERE room_id = p_room AND user_id = uid AND kind = 'preset'
               AND created_at > clock_timestamp() - interval '20 seconds') THEN
      RAISE EXCEPTION 'rate_limited' USING ERRCODE = '54000';
    END IF;
    INSERT INTO public.room_lines (room_id, user_id, kind, card_seq) VALUES (p_room, uid, 'preset', p_preset);
  ELSE
    IF body = '' OR char_length(body) > 80 THEN
      RAISE EXCEPTION 'bad_length' USING ERRCODE = '22001';
    END IF;
    IF EXISTS (SELECT 1 FROM public.room_lines WHERE room_id = p_room AND user_id = uid AND kind = 'watch') THEN
      RAISE EXCEPTION 'already_written' USING ERRCODE = '23505';
    END IF;
    INSERT INTO public.room_lines (room_id, user_id, kind, body) VALUES (p_room, uid, 'watch', body);
  END IF;
  PERFORM public.room_ping(p_room);
END;
$$;

-- ─── Blackout Tide ──────────────────────────────────────────────────────────
CREATE TABLE public.blackout_pages (
  id     SERIAL PRIMARY KEY,
  source TEXT NOT NULL,
  author TEXT NOT NULL,
  body   TEXT NOT NULL UNIQUE
);
CREATE TABLE public.blackout_poems (
  room_id    UUID NOT NULL REFERENCES public.rooms(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  words      SMALLINT[] NOT NULL DEFAULT '{}',
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (room_id, user_id)
);

CREATE OR REPLACE FUNCTION public.page_words(p_page INT)
RETURNS INTEGER
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  -- Split exactly like the client: on runs of whitespace.
  SELECT cardinality(regexp_split_to_array(btrim(body), '\s+')) FROM public.blackout_pages WHERE id = p_page;
$$;

-- Keep these words (indices into the page), up to 60, while the tide runs.
CREATE OR REPLACE FUNCTION public.save_blackout(p_room UUID, p_words INT[])
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid   UUID := public.gathering_member();
  r     public.rooms%ROWTYPE;
  n     INT;
  words SMALLINT[];
BEGIN
  SELECT * INTO r FROM public.rooms WHERE id = p_room;
  IF r.kind IS DISTINCT FROM 'blackout_tide' OR r.starts_at IS NULL OR NOT public.room_live(r)
     OR NOT EXISTS (SELECT 1 FROM public.room_members WHERE room_id = p_room AND user_id = uid AND left_at IS NULL) THEN
    RAISE EXCEPTION 'not_now' USING ERRCODE = '22023';
  END IF;
  n := public.page_words(r.prompt::int);
  words := ARRAY(SELECT DISTINCT w FROM unnest(COALESCE(p_words, '{}')) w ORDER BY w)::SMALLINT[];
  IF cardinality(words) > 60 OR EXISTS (SELECT 1 FROM unnest(words) w WHERE w < 0 OR w >= n) THEN
    RAISE EXCEPTION 'bad_words' USING ERRCODE = '22023';
  END IF;
  INSERT INTO public.blackout_poems (room_id, user_id, words) VALUES (p_room, uid, words)
  ON CONFLICT (room_id, user_id) DO UPDATE SET words = EXCLUDED.words, updated_at = now();
  -- No ping: others don't see poems until the tide ends.
END;
$$;

-- ─── Sea Shanty ─────────────────────────────────────────────────────────────
CREATE TABLE public.shanty_rows (
  room_id    UUID NOT NULL REFERENCES public.rooms(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  instrument SMALLINT NOT NULL CHECK (instrument BETWEEN 0 AND 4),
  steps      INTEGER NOT NULL DEFAULT 0 CHECK (steps BETWEEN 0 AND 65535),
  PRIMARY KEY (room_id, user_id),
  UNIQUE (room_id, instrument)
);

-- Claim an instrument (a row) and set its 16 steps as a bitmask.
CREATE OR REPLACE FUNCTION public.set_shanty_row(p_room UUID, p_instrument INT, p_steps INT)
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
  IF r.kind IS DISTINCT FROM 'sea_shanty' OR r.starts_at IS NULL OR NOT public.room_live(r)
     OR NOT EXISTS (SELECT 1 FROM public.room_members WHERE room_id = p_room AND user_id = uid AND left_at IS NULL) THEN
    RAISE EXCEPTION 'not_now' USING ERRCODE = '22023';
  END IF;
  IF p_instrument NOT BETWEEN 0 AND 4 OR p_steps NOT BETWEEN 0 AND 65535 THEN
    RAISE EXCEPTION 'bad_row' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (SELECT 1 FROM public.shanty_rows WHERE room_id = p_room AND instrument = p_instrument AND user_id <> uid) THEN
    RAISE EXCEPTION 'taken' USING ERRCODE = '23505';
  END IF;
  INSERT INTO public.shanty_rows (room_id, user_id, instrument, steps) VALUES (p_room, uid, p_instrument, p_steps)
  ON CONFLICT (room_id, user_id) DO UPDATE SET instrument = EXCLUDED.instrument, steps = EXCLUDED.steps;
  PERFORM public.room_ping(p_room);
END;
$$;

-- ─── Constellation Night ────────────────────────────────────────────────────
CREATE TABLE public.constellations (
  room_id UUID NOT NULL REFERENCES public.rooms(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  stars   SMALLINT[] NOT NULL,
  line_id UUID REFERENCES public.room_lines(id) ON DELETE SET NULL,
  PRIMARY KEY (room_id, user_id)
);

-- Join 2–12 stars of the room's 40 into a shape (redraw any time before naming).
CREATE OR REPLACE FUNCTION public.save_constellation(p_room UUID, p_stars INT[])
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
  IF r.kind IS DISTINCT FROM 'constellation' OR r.starts_at IS NULL OR NOT public.room_live(r)
     OR NOT EXISTS (SELECT 1 FROM public.room_members WHERE room_id = p_room AND user_id = uid AND left_at IS NULL) THEN
    RAISE EXCEPTION 'not_now' USING ERRCODE = '22023';
  END IF;
  IF cardinality(p_stars) NOT BETWEEN 2 AND 12 OR EXISTS (SELECT 1 FROM unnest(p_stars) s WHERE s IS NULL OR s NOT BETWEEN 0 AND 39) THEN
    RAISE EXCEPTION 'bad_stars' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (SELECT 1 FROM public.constellations WHERE room_id = p_room AND user_id = uid AND line_id IS NOT NULL) THEN
    RAISE EXCEPTION 'already_named' USING ERRCODE = '23505';
  END IF;
  INSERT INTO public.constellations (room_id, user_id, stars) VALUES (p_room, uid, p_stars::SMALLINT[])
  ON CONFLICT (room_id, user_id) DO UPDATE SET stars = EXCLUDED.stars;
  PERFORM public.room_ping(p_room);
END;
$$;

-- Name it and tell its myth: one screened line, "name\nmyth".
CREATE OR REPLACE FUNCTION public.name_constellation(p_room UUID, p_name TEXT, p_myth TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  uid  UUID := public.gathering_member();
  r    public.rooms%ROWTYPE;
  nm   TEXT := btrim(regexp_replace(COALESCE(p_name, ''), '\s+', ' ', 'g'));
  myth TEXT := btrim(regexp_replace(COALESCE(p_myth, ''), '\s+', ' ', 'g'));
  v_id UUID;
BEGIN
  SELECT * INTO r FROM public.rooms WHERE id = p_room;
  IF r.kind IS DISTINCT FROM 'constellation' OR NOT public.room_live(r)
     OR NOT EXISTS (SELECT 1 FROM public.constellations WHERE room_id = p_room AND user_id = uid) THEN
    RAISE EXCEPTION 'not_now' USING ERRCODE = '22023';
  END IF;
  IF nm = '' OR char_length(nm) > 40 OR myth = '' OR char_length(myth) > 140 THEN
    RAISE EXCEPTION 'bad_length' USING ERRCODE = '22001';
  END IF;
  IF EXISTS (SELECT 1 FROM public.constellations WHERE room_id = p_room AND user_id = uid AND line_id IS NOT NULL) THEN
    RAISE EXCEPTION 'already_named' USING ERRCODE = '23505';
  END IF;
  INSERT INTO public.room_lines (room_id, user_id, kind, body) VALUES (p_room, uid, 'myth', nm || E'\n' || myth)
  RETURNING id INTO v_id;
  UPDATE public.constellations SET line_id = v_id WHERE room_id = p_room AND user_id = uid;
  PERFORM public.room_ping(p_room);
END;
$$;

INSERT INTO public.blackout_pages (source, author, body) VALUES
  ($p$Moby-Dick$p$, $p$Herman Melville$p$, $p$Call me Ishmael. Some years ago—never mind how long precisely—having little or no money in my purse, and nothing particular to interest me on shore, I thought I would sail about a little and see the watery part of the world. It is a way I have of driving off the spleen and regulating the circulation. Whenever I find myself growing grim about the mouth; whenever it is a damp, drizzly November in my soul; whenever I find myself involuntarily pausing before coffin warehouses, and bringing up the rear of every funeral I meet; then, I account it high time to get to sea as soon as I can.$p$),
  ($p$Moby-Dick$p$, $p$Herman Melville$p$, $p$Circumambulate the city of a dreamy Sabbath afternoon. Go from Corlears Hook to Coenties Slip, and from thence, by Whitehall, northward. What do you see?—Posted like silent sentinels all around the town, stand thousands upon thousands of mortal men fixed in ocean reveries. Some leaning against the spiles; some seated upon the pier-heads; some looking over the bulwarks of ships from China; some high aloft in the rigging, as if striving to get a still better seaward peep.$p$),
  ($p$Moby-Dick$p$, $p$Herman Melville$p$, $p$Yes, as every one knows, meditation and water are wedded for ever. Why did the old Persians hold the sea holy? Why did the Greeks give it a separate deity, and own brother of Jove? Surely all this is not without meaning. And still deeper the meaning of that story of Narcissus, who because he could not grasp the tormenting, mild image he saw in the fountain, plunged into it and was drowned. But that same image, we ourselves see in all rivers and oceans. It is the image of the ungraspable phantom of life; and this is the key to it all.$p$),
  ($p$Moby-Dick$p$, $p$Herman Melville$p$, $p$Would to God these blessed calms would last. But the mingled, mingling threads of life are woven by warp and woof: calms crossed by storms, a storm for every calm. There is no steady unretracing progress in this life; we do not advance through fixed gradations, and at the last one pause:—through infancy's unconscious spell, boyhood's thoughtless faith, adolescence' doubt, then scepticism, then disbelief, resting at last in manhood's pondering repose of If.$p$),
  ($p$Moby-Dick$p$, $p$Herman Melville$p$, $p$There you stand, a hundred feet above the silent decks, striding along the deep, as if the masts were gigantic stilts, while beneath you and between your legs, as it were, swim the hugest monsters of the sea, even as ships once sailed between the boots of the famous Colossus at old Rhodes. There you stand, lost in the infinite series of the sea, with nothing ruffled but the waves. The tranced ship indolently rolls; the drowsy trade winds blow; everything resolves you into languor.$p$),
  ($p$Moby-Dick$p$, $p$Herman Melville$p$, $p$It was a clear steel-blue day. The firmaments of air and sea were hardly separable in that all-pervading azure; only, the pensive air was transparently pure and soft, with a woman's look, and the robust and man-like sea heaved with long, strong, lingering swells, as Samson's chest in his sleep.$p$),
  ($p$Moby-Dick$p$, $p$Herman Melville$p$, $p$For as this appalling ocean surrounds the verdant land, so in the soul of man there lies one insular Tahiti, full of peace and joy, but encompassed by all the horrors of the half known life. God keep thee! Push not off from that isle, thou canst never return!$p$),
  ($p$Moby-Dick$p$, $p$Herman Melville$p$, $p$But even so, amid the tornadoed Atlantic of my being, do I myself still for ever centrally disport in mute calm; and while ponderous planets of unwaning woe revolve round me, deep down and deep inland there I still bathe me in eternal mildness of joy.$p$),
  ($p$Moby-Dick$p$, $p$Herman Melville$p$, $p$By reason of these things, then, the whaling voyage was welcome; the great flood-gates of the wonder-world swung open, and in the wild conceits that swayed me to my purpose, two and two there floated into my inmost soul, endless processions of the whale, and, mid most of them all, one grand hooded phantom, like a snow hill in the air.$p$),
  ($p$Walden$p$, $p$Henry David Thoreau$p$, $p$I went to the woods because I wished to live deliberately, to front only the essential facts of life, and see if I could not learn what it had to teach, and not, when I came to die, discover that I had not lived. I did not wish to live what was not life, living is so dear; nor did I wish to practise resignation, unless it was quite necessary. I wanted to live deep and suck out all the marrow of life.$p$),
  ($p$Walden$p$, $p$Henry David Thoreau$p$, $p$This is a delicious evening, when the whole body is one sense, and imbibes delight through every pore. I go and come with a strange liberty in Nature, a part of herself. As I walk along the stony shore of the pond in my shirt-sleeves, though it is cool as well as cloudy and windy, and I see nothing special to attract me, all the elements are unusually congenial to me. The bullfrogs trump to usher in the night, and the note of the whip-poor-will is borne on the rippling wind from over the water.$p$),
  ($p$Walden$p$, $p$Henry David Thoreau$p$, $p$A lake is the landscape's most beautiful and expressive feature. It is earth's eye; looking into which the beholder measures the depth of his own nature.$p$),
  ($p$Walden$p$, $p$Henry David Thoreau$p$, $p$Time is but the stream I go a-fishing in. I drink at it; but while I drink I see the sandy bottom and detect how shallow it is. Its thin current slides away, but eternity remains. I would drink deeper; fish in the sky, whose bottom is pebbly with stars.$p$),
  ($p$Walden$p$, $p$Henry David Thoreau$p$, $p$If a man does not keep pace with his companions, perhaps it is because he hears a different drummer. Let him step to the music which he hears, however measured or far away. However mean your life is, meet it and live it; do not shun it and call it hard names. Love your life, poor as it is.$p$),
  ($p$Walden$p$, $p$Henry David Thoreau$p$, $p$I did not read books the first summer; I hoed beans. Nay, I often did better than this. There were times when I could not afford to sacrifice the bloom of the present moment to any work, whether of the head or hands. I love a broad margin to my life. Sometimes, in a summer morning, having taken my accustomed bath, I sat in my sunny doorway from sunrise till noon, rapt in a revery, amidst the pines and hickories and sumachs, in undisturbed solitude and stillness, while the birds sang around or flitted noiseless through the house.$p$),
  ($p$Walden$p$, $p$Henry David Thoreau$p$, $p$I have a great deal of company in my house; especially in the morning, when nobody calls. I never found the companion that was so companionable as solitude. We are for the most part more lonely when we go abroad among men than when we stay in our chambers.$p$),
  ($p$Walden$p$, $p$Henry David Thoreau$p$, $p$Walden was dead and is alive again. The day is an epitome of the year. The night is the winter, the morning and evening are the spring and fall, and the noon is the summer.$p$),
  ($p$Cape Cod$p$, $p$Henry David Thoreau$p$, $p$The sea-shore is a sort of neutral ground, a most advantageous point from which to contemplate this world. A man may stand there and put all America behind him.$p$),
  ($p$Leaves of Grass$p$, $p$Walt Whitman$p$, $p$On the beach at night alone, as the old mother sways her to and fro singing her husky song, as I watch the bright stars shining, I think a thought of the clef of the universes and of the future. A vast similitude interlocks all, all spheres, grown, ungrown, small, large, suns, moons, planets, all distances of place however wide, all distances of time.$p$),
  ($p$Leaves of Grass$p$, $p$Walt Whitman$p$, $p$When I heard the learn'd astronomer, when the proofs, the figures, were ranged in columns before me, when I was shown the charts and diagrams, to add, divide, and measure them, when I sitting heard the astronomer where he lectured with much applause in the lecture-room, how soon unaccountable I became tired and sick, till rising and gliding out I wander'd off by myself, in the mystical moist night-air, and from time to time, look'd up in perfect silence at the stars.$p$),
  ($p$Leaves of Grass$p$, $p$Walt Whitman$p$, $p$A noiseless patient spider, I mark'd where on a little promontory it stood isolated, mark'd how to explore the vacant vast surrounding, it launch'd forth filament, filament, filament, out of itself, ever unreeling them, ever tirelessly speeding them. And you O my soul where you stand, surrounded, detached, in measureless oceans of space, ceaselessly musing, venturing, throwing, seeking the spheres to connect them.$p$),
  ($p$Leaves of Grass$p$, $p$Walt Whitman$p$, $p$I celebrate myself, and sing myself, and what I assume you shall assume, for every atom belonging to me as good belongs to you. I loafe and invite my soul, I lean and loafe at my ease observing a spear of summer grass.$p$),
  ($p$Leaves of Grass$p$, $p$Walt Whitman$p$, $p$A child said What is the grass? fetching it to me with full hands; how could I answer the child? I do not know what it is any more than he. I guess it must be the flag of my disposition, out of hopeful green stuff woven.$p$),
  ($p$Leaves of Grass$p$, $p$Walt Whitman$p$, $p$Why, who makes much of a miracle? As to me I know of nothing else but miracles, whether I walk the streets of Manhattan, or dart my sight over the roofs of houses toward the sky, or wade with naked feet along the beach just in the edge of the water, or stand under trees in the woods.$p$),
  ($p$Leaves of Grass$p$, $p$Walt Whitman$p$, $p$I saw in Louisiana a live-oak growing, all alone stood it and the moss hung down from the branches, without any companion it grew there uttering joyous leaves of dark green, and its look, rude, unbending, lusty, made me think of myself.$p$),
  ($p$Leaves of Grass$p$, $p$Walt Whitman$p$, $p$Afoot and light-hearted I take to the open road, healthy, free, the world before me, the long brown path before me leading wherever I choose. Henceforth I ask not good-fortune, I myself am good-fortune, henceforth I whimper no more, postpone no more, need nothing, done with indoor complaints, libraries, querulous criticisms, strong and content I travel the open road.$p$),
  ($p$Youth$p$, $p$Joseph Conrad$p$, $p$And this is how I see the East. I have seen its secret places and have looked into its very soul; but now I see it always from a small boat, a high outline of mountains, blue and afar in the morning; like faint mist at noon; a jagged wall of purple at sunset.$p$),
  ($p$Youth$p$, $p$Joseph Conrad$p$, $p$I remember my youth and the feeling that will never come back any more—the feeling that I could last for ever, outlast the sea, the earth, and all men; the deceitful feeling that lures us on to joys, to perils, to love, to vain effort; the triumphant conviction of strength, the heat of life in the handful of dust, the glow in the heart that with every year grows dim, grows cold, grows small.$p$),
  ($p$Heart of Darkness$p$, $p$Joseph Conrad$p$, $p$The Nellie, a cruising yawl, swung to her anchor without a flutter of the sails, and was at rest. The flood had made, the wind was nearly calm, and being bound down the river, the only thing for it was to come to and wait for the turn of the tide. The sea-reach of the Thames stretched before us like the beginning of an interminable waterway. In the offing the sea and the sky were welded together without a joint, and in the luminous space the tanned sails of the barges drifting up with the tide seemed to stand still in red clusters of canvas sharply peaked, with gleams of varnished sprits.$p$),
  ($p$Heart of Darkness$p$, $p$Joseph Conrad$p$, $p$The old river in its broad reach rested unruffled at the decline of day, after ages of good service done to the race that peopled its banks, spread out in the tranquil dignity of a waterway leading to the uttermost ends of the earth.$p$),
  ($p$A Child's Garden of Verses$p$, $p$Robert Louis Stevenson$p$, $p$My bed is like a little boat; Nurse helps me in when I embark; she girds me in my sailor's coat and starts me in the dark. At night, I go on board and say good-night to all my friends on shore; I shut my eyes and sail away and see and hear no more. All night across the dark we steer; but when the day returns at last, safe in my room, beside the pier, I find my vessel fast.$p$),
  ($p$A Child's Garden of Verses$p$, $p$Robert Louis Stevenson$p$, $p$Dark brown is the river, golden is the sand. It flows along for ever, with trees on either hand. Green leaves a-floating, castles of the foam, boats of mine a-boating, where will all come home? On goes the river and out past the mill, away down the valley, away down the hill. Away down the river, a hundred miles or more, other little children shall bring my boats ashore.$p$),
  ($p$A Child's Garden of Verses$p$, $p$Robert Louis Stevenson$p$, $p$From breakfast on through all the day at home among my friends I stay; but every night I go abroad afar into the land of Nod. All by myself I have to go, with none to tell me what to do, all alone beside the streams and up the mountain-sides of dreams.$p$),
  ($p$The Awakening$p$, $p$Kate Chopin$p$, $p$The voice of the sea is seductive; never ceasing, whispering, clamoring, murmuring, inviting the soul to wander for a spell in abysses of solitude; to lose itself in mazes of inward contemplation. The voice of the sea speaks to the soul.$p$),
  ($p$The Awakening$p$, $p$Kate Chopin$p$, $p$A green and yellow parrot, which hung in a cage outside the door, kept repeating over and over: Allez vous-en! Allez vous-en! Sapristi! That's all right! He could speak a little Spanish, and also a language which nobody understood, unless it was the mocking-bird that hung on the other side of the door, whistling his fluty notes out upon the breeze with maddening persistence.$p$),
  ($p$The Country of the Pointed Firs$p$, $p$Sarah Orne Jewett$p$, $p$There was something about the coast town of Dunnet which made it seem more attractive than other maritime villages of eastern Maine. Perhaps it was the simple fact of acquaintance with that neighborhood which made it so attaching, and gave such interest to the rocky shore and dark woods, and the few houses which seemed to be securely wedged and tree-nailed in among the ledges by the Landing.$p$);


-- ─── redefined: Blackout pages at begin; rooms and keepsakes for 076 kinds ──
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
        -- 076: Blackout Tide's page (by id).
        WHEN 'blackout_tide' THEN (SELECT id::text FROM public.blackout_pages ORDER BY random() LIMIT 1)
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
                    WHERE c.room_id = r.id)), '[]'::jsonb));
END;
$$;

ALTER TABLE public.blackout_pages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.blackout_poems ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.shanty_rows    ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.constellations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.blackout_pages, public.blackout_poems, public.shanty_rows, public.constellations FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.blackout_pages, public.blackout_poems, public.shanty_rows, public.constellations
  TO service_role;
GRANT USAGE ON SEQUENCE public.blackout_pages_id_seq TO service_role;

-- ─── grants ─────────────────────────────────────────────────────────────────
REVOKE EXECUTE ON FUNCTION
  public.night_watch_open(UUID), public.page_words(INT), public.get_night_watch(), public.join_night_watch(),
  public.post_watch_line(UUID, INT, TEXT), public.save_blackout(UUID, INT[]), public.set_shanty_row(UUID, INT, INT),
  public.save_constellation(UUID, INT[]), public.name_constellation(UUID, TEXT, TEXT)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION
  public.get_night_watch(), public.join_night_watch(), public.post_watch_line(UUID, INT, TEXT),
  public.save_blackout(UUID, INT[]), public.set_shanty_row(UUID, INT, INT),
  public.save_constellation(UUID, INT[]), public.name_constellation(UUID, TEXT, TEXT)
TO authenticated;
