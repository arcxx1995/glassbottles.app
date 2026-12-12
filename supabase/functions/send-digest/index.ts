import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { emailHtml } from '../_shared/email.ts'
import { pushConfigured, pushToUser } from '../_shared/push.ts'
import { digestEmail, digestPush } from './digest.ts'

// send-digest — the daily digest (Wave 2, 075). send_digests() (hourly cron)
// picks who is due and what to say; this delivers: push if the member has a
// device subscribed, otherwise email if they allow email. Resend is paced
// (~2 requests/s limit).

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!
const SERVICE_ROLE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
const RESEND_API_KEY = Deno.env.get('RESEND_API_KEY')
const FROM_ADDRESS = Deno.env.get('RESEND_FROM_ADDRESS') ?? 'glassbottles <hello@glassbottles.app>'
const APP_URL = Deno.env.get('DIGEST_APP_URL') ?? 'https://test.glassbottles.app'

const supabase = createClient(SUPABASE_URL, SERVICE_ROLE_KEY)
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } })
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

type Digest = { user_id: string; lines: string[]; email_ok: boolean }

Deno.serve(async (req) => {
  if (req.headers.get('Authorization')?.replace('Bearer ', '') !== SERVICE_ROLE_KEY) {
    return json({ error: 'Unauthorized' }, 401)
  }
  const { digests } = (await req.json().catch(() => ({}))) as { digests?: Digest[] }
  if (!Array.isArray(digests)) return json({ error: 'digests required' }, 400)

  let pushed = 0
  let emailed = 0
  for (const d of digests.slice(0, 500)) {
    const lines = (d.lines ?? []).filter((l) => typeof l === 'string').slice(0, 6)
    if (!lines.length) continue
    const { count } = await supabase.from('push_subscriptions').select('endpoint', { count: 'exact', head: true }).eq('user_id', d.user_id)
    if (pushConfigured && (count ?? 0) > 0) {
      await pushToUser(supabase, d.user_id, digestPush(lines))
      pushed++
      continue
    }
    if (!d.email_ok || !RESEND_API_KEY) continue
    const { data: user } = await supabase.auth.admin.getUserById(d.user_id)
    const address = user?.user?.email
    if (!address) continue
    const email = digestEmail(lines, APP_URL)
    const res = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: { Authorization: `Bearer ${RESEND_API_KEY}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ from: FROM_ADDRESS, to: [address], subject: email.subject, html: emailHtml(email.layout), text: email.text }),
    })
    if (res.ok) emailed++
    else console.error('[send-digest] resend', res.status)
    await sleep(600)
  }
  return json({ pushed, emailed })
})
