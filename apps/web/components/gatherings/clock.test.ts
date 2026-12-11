import { describe, expect, it } from 'vitest'
import { mmss } from './useServerClock'

describe('mmss', () => {
  it('rounds up to the second and never goes negative', () => {
    expect(mmss(0)).toBe('0:00')
    expect(mmss(1)).toBe('0:01')
    expect(mmss(61_000)).toBe('1:01')
    expect(mmss(25 * 60_000)).toBe('25:00')
    expect(mmss(-5000)).toBe('0:00')
  })
})
