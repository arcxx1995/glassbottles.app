import { describe, expect, it } from 'vitest'
import { STEPS_SCHEMA, parseSteps } from '../../../supabase/functions/untangle/untangle'

describe('untangle steps', () => {
  it('cleans numbering and keeps 1–8 short steps', () => {
    expect(parseSteps({ steps: ['1. Open the laptop', '- Find the file', '  ', 'x'.repeat(200), 42] })).toEqual([
      'Open the laptop', 'Find the file', 'x'.repeat(120),
    ])
    expect(parseSteps({ steps: Array.from({ length: 12 }, (_, i) => `step ${i}`) })).toHaveLength(8)
  })
  it('gives null for unusable answers', () => {
    expect(parseSteps(null)).toBeNull()
    expect(parseSteps({ steps: [] })).toBeNull()
    expect(parseSteps({ steps: 'do it' })).toBeNull()
    expect(STEPS_SCHEMA.required).toEqual(['steps'])
  })
})
