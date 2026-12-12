import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { Resvg, initWasm } from 'npm:@resvg/resvg-wasm@2.6.2'
import { encodeBase64 } from 'https://deno.land/std@0.224.0/encoding/base64.ts'
import { chatJSON } from '../_shared/openrouter.ts'
import { sandSvg, type Stroke } from '../_shared/sand.ts'
import { DRAWING_PROMPT, DRAWING_SCHEMA, parseDrawingVerdict } from './drawing.ts'

// screen-drawing — the vision screen for finished Sand Drawings (072) and
// Echoes drawings (077).
//
// Called by the drawings insert trigger through pg_net, and again by the
// rescreen-drawings cron. Draws the stored strokes server-side (never trusting
// a picture from a browser), rasterises them with resvg, and asks a vision
// model. Fail-closed: any failure leaves the drawing unscreened, which means
// nobody sees it; after 6 tries the cron holds it for review.

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!
const SERVICE_ROLE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
const OPENROUTER_API_KEY = Deno.env.get('OPENROUTER_API_KEY')
// A vision-capable model; the text screen's default is one.
const DRAWING_MODEL = Deno.env.get('OPENROUTER_DRAWING_MODEL') ?? Deno.env.get('OPENROUTER_MODEL')

const supabase = createClient(SUPABASE_URL, SERVICE_ROLE_KEY)
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } })

let wasm: Promise<void> | null = null
const ready = () => (wasm ??= initWasm(fetch('https://unpkg.com/@resvg/resvg-wasm@2.6.2/index_bg.wasm')))

Deno.serve(async (req) => {
  if (req.headers.get('Authorization')?.replace('Bearer ', '') !== SERVICE_ROLE_KEY) {
    return json({ error: 'Unauthorized' }, 401)
  }
  if (req.method !== 'POST') return new Response('Method not allowed', { status: 405 })
  if (!OPENROUTER_API_KEY) return json({ result: 'unscreened', reason: 'no model key' }, 502)

  // A finished Sand Drawing (072), or one Echoes turn's drawing (077).
  const { drawing_id, echo_turn_id } = (await req.json().catch(() => ({}))) as { drawing_id?: string; echo_turn_id?: string }
  const id = drawing_id ?? echo_turn_id
  if (!id) return json({ error: 'drawing_id or echo_turn_id required' }, 400)
  const table = echo_turn_id ? 'echo_turns' : 'drawings'
  const { data, error } = await supabase.from(table).select('strokes, screen').eq('id', id).single()
  if (error || !data?.strokes) return json({ error: 'drawing not found' }, 404)
  if (data.screen) return json({ result: 'already_screened' })

  try {
    await ready()
    const png = new Resvg(sandSvg(data.strokes as Stroke[], 512)).render().asPng()
    const answer = await chatJSON({
      apiKey: OPENROUTER_API_KEY,
      model: DRAWING_MODEL,
      system: DRAWING_PROMPT,
      user: 'Check this drawing.',
      imagePng: encodeBase64(png),
      name: 'drawing_verdict',
      schema: DRAWING_SCHEMA as unknown as Record<string, unknown>,
      maxTokens: 60,
    })
    const verdict = parseDrawingVerdict(answer)
    if (!verdict) return json({ result: 'unscreened' }, 502)
    const reason = verdict.verdict === 'held' ? verdict.reason : null
    const { data: result, error: applyErr } = echo_turn_id
      ? await supabase.rpc('apply_text_screen', { p_table: 'echo_turns', p_id: id, p_verdict: verdict.verdict, p_reason: reason })
      : await supabase.rpc('apply_drawing_screen', { p_id: id, p_verdict: verdict.verdict, p_reason: reason })
    if (applyErr) {
      console.error('[screen-drawing] apply', applyErr.message)
      return json({ error: 'apply failed' }, 500)
    }
    return json({ result })
  } catch (err) {
    console.error('[screen-drawing]', err instanceof Error ? err.message : err)
    return json({ result: 'unscreened' }, 502)
  }
})
