import { describe, expect, it } from 'vitest'
import { noticeSlots } from './wave2'

describe('noticeSlots', () => {
  it('starts at the next :00/:30 at least 10 minutes away and stops at 12 hours', () => {
    const s = noticeSlots(new Date('2026-12-12T10:21:30Z'))
    expect(s[0].toISOString()).toBe('2026-12-12T11:00:00.000Z')
    expect(s.at(-1)!.toISOString()).toBe('2026-12-12T22:00:00.000Z')
    expect(s.every((d) => d.getUTCMinutes() % 30 === 0)).toBe(true)
  })
  it('keeps an exact half hour 10 minutes away', () => {
    expect(noticeSlots(new Date('2026-12-12T10:20:00Z'))[0].toISOString()).toBe('2026-12-12T10:30:00.000Z')
  })
})
