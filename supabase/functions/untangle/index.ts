import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { chatJSON } from '../_shared/openrouter.ts'
import { findCrisis } from '../screen-bottle/screen.ts'
import { STEPS_SCHEMA, UNTANGLE_PROMPT, parseSteps } from './untangle.ts'

// untangle — Task Untangler (migration 073). A member's task in, 3–7 tiny
// steps out, saved to their private list. Members only, 10 a day (checked by
// can_untangle before the model is called). A task that reads as someone in
// crisis gets helplines instead of steps. Tasks are private: they are never
// shown to anyone else, so only the crisis check runs, not the full screen.

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!
const SUPABASE_ANON_KEY = Deno.env.get('SUPABASE_ANON_KEY')!
const OPENROUTER_API_KEY = Deno.env.get('OPENROUTER_API_KEY')
const OPENROUTER_MODEL = Deno.env.get('OPENROUTER_MODEL')

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json' } })

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS })
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405)

  const { task } = (await req.json().catch(() => ({}))) as { task?: unknown }
  const text = typeof task === 'string' ? task.trim() : ''
  if (!text || text.length > 200) return json({ error: 'bad_task' }, 400)

  const asUser = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, {
    global: { headers: { Authorization: req.headers.get('Authorization') ?? '' } },
  })
  const { data: allowed, error } = await asUser.rpc('can_untangle')
  if (error) return json({ error: error.message.includes('members_only') ? 'members_only' : 'unauthorized' }, 401)
  if (!allowed) return json({ error: 'rate_limited' }, 429)
  if (findCrisis(text)) return json({ crisis: true })
  if (!OPENROUTER_API_KEY) return json({ error: 'unavailable' }, 503)

  try {
    const answer = await chatJSON({
      apiKey: OPENROUTER_API_KEY,
      model: OPENROUTER_MODEL,
      system: UNTANGLE_PROMPT,
      user: `<task>\n${text}\n</task>`,
      name: 'steps',
      schema: STEPS_SCHEMA as unknown as Record<string, unknown>,
      temperature: 0.4,
      maxTokens: 300,
    })
    const steps = parseSteps(answer)
    if (!steps) return json({ error: 'unavailable' }, 503)
    const { data, error: saveErr } = await asUser.rpc('save_untangle', { p_task: text, p_steps: steps })
    if (saveErr) return json({ error: saveErr.message.includes('rate_limited') ? 'rate_limited' : 'failed' }, 400)
    return json({ untangle: data })
  } catch (err) {
    console.error('[untangle]', err instanceof Error ? err.message : err)
    return json({ error: 'unavailable' }, 503)
  }
})
