-- Runnable check for migration 066.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/066_harbour_ashore.test.sql
-- Runs inside one transaction and rolls back.

BEGIN;

DO $$
DECLARE
  f TEXT;
BEGIN
  -- Voyages no longer sail.
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'advance-kayaks') THEN
    RAISE EXCEPTION 'BUG: advance-kayaks is still scheduled';
  END IF;

  -- No client Kayak RPC is left.
  FOREACH f IN ARRAY ARRAY[
    'get_harbour', 'get_kayak', 'get_visit', 'get_treasure', 'save_kayak_look', 'check_kayak_look',
    'delete_kayak', 'load_gems', 'unload_gem', 'launch_kayak', 'edit_note', 'recall_kayak',
    'leave_comment', 'wave_on', 'report_note', 'report_comment', 'block_visit', 'ack_kayak_notice',
    'advance_kayaks'
  ] LOOP
    IF EXISTS (SELECT 1 FROM pg_proc WHERE proname = f AND pronamespace = 'public'::regnamespace) THEN
      RAISE EXCEPTION 'BUG: public.% still exists', f;
    END IF;
  END LOOP;

  -- Bottle blocks still work through the old names.
  FOREACH f IN ARRAY ARRAY['block_bottle_sender', 'unblock_all_kayaks', 'my_notices', 'ack_notice'] LOOP
    IF NOT has_function_privilege('authenticated',
         (SELECT oid FROM pg_proc WHERE proname = f AND pronamespace = 'public'::regnamespace), 'EXECUTE') THEN
      RAISE EXCEPTION 'BUG: authenticated lost public.%', f;
    END IF;
  END LOOP;

  -- No city is stored anywhere.
  IF EXISTS (SELECT 1 FROM information_schema.columns
             WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name IN ('city', 'city_updated_at')) THEN
    RAISE EXCEPTION 'BUG: profiles still has a city column';
  END IF;
  IF EXISTS (SELECT 1 FROM public.kayak_visits WHERE city IS NOT NULL) THEN
    RAISE EXCEPTION 'BUG: a kayak visit still holds a city';
  END IF;

  RAISE NOTICE 'ok: harbour ashore — cron off, client RPCs gone, blocks kept, cities forgotten';
END;
$$;

ROLLBACK;
