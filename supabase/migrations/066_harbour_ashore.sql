-- Migration 066: the Harbour comes ashore (v3).
--
-- Kayak voyages are gone from the app. This stops them and takes away every
-- RPC the client used, and forgets everyone's city. Apply it only after the
-- client that stopped calling these RPCs is live (AGENTS §6.4).
--
-- ponytail: Kayak tables and the internal helpers stay, dormant. 065's admin
-- and moderation functions (apply_enforcement, admin_remove_content,
-- admin_person, rescreen_pending, erase_old_evidence, ...) still read them, so
-- dropping the tables means rewriting those. Do it with the vvs rework for v3
-- reports. kayak_blocks, block_bottle_sender and unblock_all_kayaks stay live:
-- bottle blocks use them.

-- ─── voyages stop ───────────────────────────────────────────────────────────
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'advance-kayaks') THEN
    PERFORM cron.unschedule('advance-kayaks');
  END IF;
END $$;

DROP FUNCTION IF EXISTS public.advance_kayaks();

-- ─── the client's Kayak RPCs go ─────────────────────────────────────────────
DROP FUNCTION IF EXISTS public.get_harbour();
DROP FUNCTION IF EXISTS public.get_kayak(UUID);
DROP FUNCTION IF EXISTS public.get_visit(UUID);
DROP FUNCTION IF EXISTS public.get_treasure();
DROP FUNCTION IF EXISTS public.save_kayak_look(UUID, JSONB);
DROP FUNCTION IF EXISTS public.check_kayak_look(JSONB);
DROP FUNCTION IF EXISTS public.delete_kayak(UUID);
DROP FUNCTION IF EXISTS public.load_gems(UUID, INT);
DROP FUNCTION IF EXISTS public.unload_gem(UUID, UUID);
DROP FUNCTION IF EXISTS public.launch_kayak(UUID, TEXT);
DROP FUNCTION IF EXISTS public.edit_note(UUID, TEXT);
DROP FUNCTION IF EXISTS public.recall_kayak(UUID);
DROP FUNCTION IF EXISTS public.leave_comment(UUID, UUID, TEXT);
DROP FUNCTION IF EXISTS public.wave_on(UUID);
DROP FUNCTION IF EXISTS public.report_note(UUID, TEXT);
DROP FUNCTION IF EXISTS public.report_comment(UUID, TEXT);
DROP FUNCTION IF EXISTS public.block_visit(UUID);
DROP FUNCTION IF EXISTS public.ack_kayak_notice(TEXT, UUID);

-- ─── cities are forgotten ───────────────────────────────────────────────────
-- Privacy no longer mentions city capture, so none may stay stored.
UPDATE public.kayak_visits SET city = NULL WHERE city IS NOT NULL;
ALTER TABLE public.profiles
  DROP COLUMN IF EXISTS city,
  DROP COLUMN IF EXISTS city_updated_at;
