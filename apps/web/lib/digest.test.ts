import { describe, expect, it } from 'vitest'
import { digestEmail, digestPush } from '../../../supabase/functions/send-digest/digest'

describe('daily digest', () => {
  it('pushes one line, or the first and a count', () => {
    expect(digestPush(['Your pen pal wrote back.']).body).toBe('Your pen pal wrote back.')
    expect(digestPush(['A', 'B', 'C']).body).toBe('A And 2 more small things.')
  })
  it('escapes lines in the email and links the Cabin', () => {
    const e = digestEmail(['<b>hi</b>'], 'https://test.glassbottles.app')
    expect(e.layout.paragraphs).toEqual(['&lt;b&gt;hi&lt;/b&gt;'])
    expect(e.layout.cta.href).toBe('https://test.glassbottles.app/cabin')
  })
})
