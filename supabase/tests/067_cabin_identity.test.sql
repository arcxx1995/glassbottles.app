-- Runnable check for migration 067.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/067_cabin_identity.test.sql
-- Runs inside one transaction and rolls back.

BEGIN;

ALTER TABLE public.profiles ALTER COLUMN age_confirmed_at SET DEFAULT now();

INSERT INTO auth.users (id, email, email_confirmed_at) VALUES
  ('00000000-0000-4000-8000-000000000670', 'cabin-free@example.invalid', now()),
  ('00000000-0000-4000-8000-000000000671', 'cabin-member@example.invalid', now()),
  ('00000000-0000-4000-8000-000000000672', 'cabin-lapsed@example.invalid', now());
INSERT INTO public.memberships (user_id, plan, status, access_until) VALUES
  ('00000000-0000-4000-8000-000000000671', 'yearly', 'active', now() + interval '30 days'),
  ('00000000-0000-4000-8000-000000000672', 'yearly', 'active', now() + interval '30 days');

-- Clients can't touch the tables, only the RPCs.
DO $$
BEGIN
  IF has_table_privilege('authenticated', 'public.member_profiles', 'SELECT')
     OR has_table_privilege('authenticated', 'public.cabin_notes', 'SELECT')
     OR has_function_privilege('authenticated', 'public.apply_cabin_screen(uuid, text, text)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.cabin_view(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'BUG: clients can reach Cabin tables or internals';
  END IF;
  RAISE NOTICE 'ok: tables closed';
END;
$$;

-- Aliases: two words from the lists, never the same word twice.
DO $$
DECLARE
  a TEXT;
  i INT;
BEGIN
  FOR i IN 1..200 LOOP
    a := public.new_alias();
    IF a !~ '^[A-Z][A-Za-z-]+ [A-Z][a-z]+$' OR split_part(a, ' ', 1) = split_part(a, ' ', 2) THEN
      RAISE EXCEPTION 'BUG: alias %', a;
    END IF;
  END LOOP;
  IF NOT public.valid_avatar(public.random_avatar()) THEN
    RAISE EXCEPTION 'BUG: random avatar fails its own check';
  END IF;
  IF public.valid_avatar('{"species":"cat","coat":0,"eyes":"dot","hat":"none","neck":"none","accent":"sky","blush":true}')
     OR public.valid_avatar('{"species":"seal","coat":0,"eyes":"dot","hat":"none","neck":"none","accent":"sky","blush":true,"x":1}')
     OR public.valid_avatar('{"species":"seal","coat":"0","eyes":"dot","hat":"none","neck":"none","accent":"sky","blush":true}')
     OR public.valid_avatar('{"species":"seal","coat":4,"eyes":"dot","hat":"none","neck":"none","accent":"sky","blush":true}') THEN
    RAISE EXCEPTION 'BUG: a bad avatar passed';
  END IF;
  IF public.valid_cabin('{"wood":"brass","blanket":"sky"}') OR NOT public.valid_cabin('{"wood":"teak","blanket":"sky"}') THEN
    RAISE EXCEPTION 'BUG: cabin check';
  END IF;
  RAISE NOTICE 'ok: aliases and checks';
END;
$$;

SET LOCAL role authenticated;

-- A free user gets no Cabin and can't write one.
SELECT set_config('request.jwt.claims',
  '{"sub":"00000000-0000-4000-8000-000000000670","role":"authenticated"}', true);
DO $$
BEGIN
  IF public.get_my_cabin() <> '{"member": false}'::jsonb THEN
    RAISE EXCEPTION 'BUG: free user got a Cabin';
  END IF;
  BEGIN
    PERFORM public.save_cabin_note('hello');
    RAISE EXCEPTION 'BUG: free user pinned a note';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RAISE NOTICE 'ok: free user locked out';
END;
$$;

-- A member: Cabin made on first visit, one reroll, checked writes.
SELECT set_config('request.jwt.claims',
  '{"sub":"00000000-0000-4000-8000-000000000671","role":"authenticated"}', true);
DO $$
DECLARE
  c   JSONB := public.get_my_cabin();
  c2  JSONB;
BEGIN
  IF NOT (c ->> 'member')::boolean OR c ->> 'alias' IS NULL OR NOT (c ->> 'can_reroll')::boolean
     OR c -> 'note' <> 'null'::jsonb OR c ->> 'user_id' IS NOT NULL THEN
    RAISE EXCEPTION 'BUG: first Cabin %', c;
  END IF;
  IF public.get_my_cabin() ->> 'alias' <> c ->> 'alias' THEN
    RAISE EXCEPTION 'BUG: second visit made a second alias';
  END IF;
  c2 := public.reroll_alias();
  IF (c2 ->> 'can_reroll')::boolean THEN
    RAISE EXCEPTION 'BUG: reroll still offered';
  END IF;
  BEGIN
    PERFORM public.reroll_alias();
    RAISE EXCEPTION 'BUG: second reroll allowed';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  c2 := public.save_avatar('{"species":"heron","coat":2,"eyes":"sleepy","hat":"beret","neck":"scarf","accent":"rose","blush":false}');
  IF c2 -> 'avatar' ->> 'species' <> 'heron' THEN
    RAISE EXCEPTION 'BUG: avatar not saved';
  END IF;
  BEGIN
    PERFORM public.save_avatar('{"species":"<script>"}');
    RAISE EXCEPTION 'BUG: bad avatar saved';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  BEGIN
    PERFORM public.save_cabin('{"wood":"brass","blanket":"rose"}');
    RAISE EXCEPTION 'BUG: locked wood saved';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  BEGIN
    PERFORM public.save_cabin_note(repeat('a', 281));
    RAISE EXCEPTION 'BUG: long note saved';
  EXCEPTION WHEN string_data_right_truncation THEN NULL;
  END;
  c2 := public.save_cabin_note('  I like rain on the hull.  ');
  IF c2 -> 'note' <> '{"body": "I like rain on the hull.", "state": "pending", "reason": null}'::jsonb THEN
    RAISE EXCEPTION 'BUG: pinned note reads %', c2 -> 'note';
  END IF;
  RAISE NOTICE 'ok: member Cabin';
END;
$$;

RESET role;
SELECT set_config('request.jwt.claims', '', true);

-- Screen verdicts: ok sticks and replaces older; held shows to the owner; a
-- passed note stays up while a newer draft waits; empty text takes it down.
DO $$
DECLARE
  uid UUID := '00000000-0000-4000-8000-000000000671';
  n1  UUID;
  n2  UUID;
  c   JSONB;
  i   INT;
BEGIN
  SELECT id INTO n1 FROM public.cabin_notes WHERE owner_id = uid AND superseded_at IS NULL;
  IF public.apply_cabin_screen(n1, 'ok') <> 'ok' OR public.apply_cabin_screen(n1, 'held', 'harm') <> 'already_screened' THEN
    RAISE EXCEPTION 'BUG: verdicts not idempotent';
  END IF;

  INSERT INTO public.cabin_notes (owner_id, body) VALUES (uid, 'second') RETURNING id INTO n2;
  c := public.cabin_view(uid);
  IF c -> 'note' ->> 'body' <> 'second' OR c -> 'note' ->> 'state' <> 'pending' THEN
    RAISE EXCEPTION 'BUG: owner should see the newest draft, got %', c -> 'note';
  END IF;
  IF (SELECT superseded_at FROM public.cabin_notes WHERE id = n1) IS NOT NULL THEN
    RAISE EXCEPTION 'BUG: passed note came down before the new one passed';
  END IF;

  PERFORM public.apply_cabin_screen(n2, 'crisis');
  IF (SELECT screen_reason FROM public.cabin_notes WHERE id = n2) <> 'crisis'
     OR public.cabin_view(uid) -> 'note' ->> 'state' <> 'held' THEN
    RAISE EXCEPTION 'BUG: crisis must hold, got %', public.cabin_view(uid) -> 'note';
  END IF;

  INSERT INTO public.cabin_notes (owner_id, body) VALUES (uid, 'third') RETURNING id INTO n2;
  PERFORM public.apply_cabin_screen(n2, 'ok');
  IF (SELECT superseded_at FROM public.cabin_notes WHERE id = n1) IS NULL THEN
    RAISE EXCEPTION 'BUG: older passed note still up';
  END IF;
  IF public.cabin_view(uid) -> 'note' ->> 'body' <> 'third' THEN
    RAISE EXCEPTION 'BUG: live note is not the newest passed';
  END IF;
  FOR i IN 1..3 LOOP
    INSERT INTO public.cabin_notes (owner_id, body) VALUES (uid, 'bad ' || i) RETURNING id INTO n2;
    PERFORM public.apply_cabin_screen(n2, 'held', 'harm');
  END LOOP;
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = uid AND suspended_at IS NOT NULL)
     AND NOT EXISTS (SELECT 1 FROM public.user_reports WHERE kind = 'strikes' AND subject_id = uid) THEN
    RAISE EXCEPTION 'BUG: three harmful notes did not count as strikes';
  END IF;
  UPDATE public.profiles SET suspended_at = NULL WHERE id = uid;
  RAISE NOTICE 'ok: screen verdicts';
END;
$$;

SET LOCAL role authenticated;
SELECT set_config('request.jwt.claims',
  '{"sub":"00000000-0000-4000-8000-000000000671","role":"authenticated"}', true);
DO $$
BEGIN
  IF public.save_cabin_note('') -> 'note' <> 'null'::jsonb THEN
    RAISE EXCEPTION 'BUG: empty note did not take it down';
  END IF;
  RAISE NOTICE 'ok: note taken down';
END;
$$;

-- A lapsed member keeps a frozen Cabin: readable, not writable.
SELECT set_config('request.jwt.claims',
  '{"sub":"00000000-0000-4000-8000-000000000672","role":"authenticated"}', true);
SELECT public.get_my_cabin();
RESET role;
UPDATE public.memberships SET access_until = now() - interval '1 day'
WHERE user_id = '00000000-0000-4000-8000-000000000672';
SET LOCAL role authenticated;
DO $$
DECLARE
  c JSONB := public.get_my_cabin();
BEGIN
  IF (c ->> 'member')::boolean OR c ->> 'alias' IS NULL THEN
    RAISE EXCEPTION 'BUG: lapsed Cabin %', c;
  END IF;
  BEGIN
    PERFORM public.save_cabin('{"wood":"teak","blanket":"sky"}');
    RAISE EXCEPTION 'BUG: lapsed member wrote';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RAISE NOTICE 'ok: lapsed Cabin frozen';
END;
$$;

ROLLBACK;
