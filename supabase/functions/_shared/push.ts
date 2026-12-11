import webpush from 'npm:web-push@3.6.7'
import type { SupabaseClient } from 'https://esm.sh/@supabase/supabase-js@2'

// Web Push to every device a user subscribed (migration 044), for v3 pushes
// (push-gathering).
// ponytail: push-notify keeps its own copy of this while it can't be
// redeployed (AGENTS §6.4); point it here once that freeze lifts. Payloads carry a
// generic line and a deep link, never a person. Retired endpoints (404/410)
// are pruned.

export type Payload = { title: string; body: string; url: string }

const VAPID_PUBLIC_KEY = Deno.env.get('VAPID_PUBLIC_KEY')
const VAPID_PRIVATE_KEY = Deno.env.get('VAPID_PRIVATE_KEY')
const VAPID_SUBJECT = Deno.env.get('VAPID_SUBJECT') ?? 'mailto:hello@glassbottles.app'

export const pushConfigured = !!(VAPID_PUBLIC_KEY && VAPID_PRIVATE_KEY)
if (pushConfigured) webpush.setVapidDetails(VAPID_SUBJECT, VAPID_PUBLIC_KEY!, VAPID_PRIVATE_KEY!)

export async function pushToUser(supabase: SupabaseClient, userId: string, payload: Payload) {
  const { data: subs } = await supabase
    .from('push_subscriptions')
    .select('endpoint, p256dh, auth')
    .eq('user_id', userId)
  await Promise.all(
    (subs ?? []).map(async (s: { endpoint: string; p256dh: string; auth: string }) => {
      try {
        await webpush.sendNotification(
          { endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } },
          JSON.stringify(payload),
        )
      } catch (err) {
        const status = (err as { statusCode?: number }).statusCode
        if (status === 404 || status === 410) {
          await supabase.from('push_subscriptions').delete().eq('endpoint', s.endpoint)
        } else {
          console.error('[push] send failed:', status ?? (err as Error).message)
        }
      }
    }),
  )
}
