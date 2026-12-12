// Pure pieces of the untangle function (Wave 1, Task Untangler), tested from
// apps/web/lib/untangle.test.ts.

export const UNTANGLE_PROMPT = `You help someone with ADHD start a task that feels too big.
Break the task into 3 to 7 tiny, concrete steps, in order.
Rules:
- The first step is tiny: under two minutes, one hand, no decisions, smaller than feels useful
  ("Put one plate in the sink", "Open the letter", "Find a pen"). Never a whole area or a whole job.
- Each step is one physical or obvious action, at most 12 words, no numbering, no emoji.
- Kind and plain; no advice, no motivation speeches, no questions.
- If the task is not a task (a feeling, a question, a greeting), make the steps gentle and practical anyway.`

export const STEPS_SCHEMA = {
  type: 'object',
  properties: { steps: { type: 'array', items: { type: 'string' }, minItems: 3, maxItems: 7 } },
  required: ['steps'],
  additionalProperties: false,
} as const

/** Clean steps from the model's answer, or null when it gave nothing usable. */
export function parseSteps(answer: unknown): string[] | null {
  const steps = (answer as { steps?: unknown } | null)?.steps
  if (!Array.isArray(steps)) return null
  const clean = steps
    .filter((s): s is string => typeof s === 'string')
    .map((s) => s.replace(/^\s*(?:\d+[.)]|[-*•])\s*/, '').trim().slice(0, 120))
    .filter((s) => s.length > 0)
    .slice(0, 8)
  return clean.length >= 1 ? clean : null
}
