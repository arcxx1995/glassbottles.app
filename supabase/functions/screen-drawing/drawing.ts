// The drawing screen's prompt and answer (migration 072). Pure, so
// apps/web/lib/drawing.test.ts can check it without Deno.

export type DrawingVerdict = { verdict: 'ok' } | { verdict: 'held'; reason: 'sexual' | 'contact' | 'harm' | 'review' }

export const DRAWING_PROMPT = `You check a simple finger drawing made together by adults in an anonymous, calm app.
Answer "held" if the drawing shows any of:
- sexual content, nudity or genitals (reason "sexual");
- contact details or identifying text: phone numbers, digits that could be one, email addresses, web links, social handles, or written names (reason "contact");
- hate symbols, violence, gore, weapons aimed at people, or self-harm (reason "harm").
If you cannot tell what it shows and it might be one of those, answer "held" with reason "review".
Ordinary drawings, doodles, scribbles, shapes, animals, landscapes and single harmless words are "ok".`

export const DRAWING_SCHEMA = {
  type: 'object',
  properties: {
    verdict: { type: 'string', enum: ['ok', 'held'] },
    reason: { type: 'string', enum: ['none', 'sexual', 'contact', 'harm', 'review'] },
  },
  required: ['verdict', 'reason'],
  additionalProperties: false,
} as const

/** A usable verdict, or null (the drawing stays unscreened: fail-closed). */
export function parseDrawingVerdict(answer: unknown): DrawingVerdict | null {
  const a = answer as { verdict?: unknown; reason?: unknown } | null
  if (!a || typeof a !== 'object') return null
  if (a.verdict === 'ok') return { verdict: 'ok' }
  if (a.verdict === 'held') {
    const r = a.reason
    return { verdict: 'held', reason: r === 'sexual' || r === 'contact' || r === 'harm' ? r : 'review' }
  }
  return null
}
