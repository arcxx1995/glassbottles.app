import { describe, expect, it } from 'vitest'
import { hasStep, MIN_GAP, pageWords, splitMyth, starField, toggleStep, WATCH_PRESETS, INSTRUMENTS } from './wave3'

describe('wave 3a helpers', () => {
  it('match the SQL bounds', () => {
    expect(WATCH_PRESETS).toHaveLength(10)
    expect(INSTRUMENTS).toHaveLength(5)
    expect(starField('a')).toHaveLength(40)
  })
  it('draws the same sky from the same room', () => {
    expect(starField('room-1')).toEqual(starField('room-1'))
    expect(starField('room-1')).not.toEqual(starField('room-2'))
    expect(starField('x').every((s) => s.x >= 0 && s.x <= 100 && s.y >= 0 && s.y <= 100)).toBe(true)
  })
  it('keeps every star tappable on its own', () => {
    for (const seed of ['a', 'b', '3f1c', 'room-xyz', '00000000-0000-4000-8000-000000000761']) {
      const st = starField(seed)
      expect(st).toHaveLength(40)
      for (let i = 0; i < st.length; i++)
        for (let j = i + 1; j < st.length; j++) expect(Math.hypot(st[i].x - st[j].x, st[i].y - st[j].y)).toBeGreaterThanOrEqual(MIN_GAP)
    }
  })
  it('toggles 16 step bits', () => {
    let m = 0
    m = toggleStep(m, 0)
    m = toggleStep(m, 15)
    expect(m).toBe(0x8001)
    expect(hasStep(m, 15)).toBe(true)
    expect(toggleStep(m, 15)).toBe(1)
  })
  it('splits pages on runs of whitespace, like Postgres', () => {
    expect(pageWords('  Call me\n Ishmael.  ')).toEqual(['Call', 'me', 'Ishmael.'])
  })
  it('splits a myth line', () => {
    expect(splitMyth('The Kettle\nIt boils.')).toEqual({ name: 'The Kettle', myth: 'It boils.' })
  })
})

import { stepPitch } from './shanty'
describe('shanty pitches', () => {
  it('stay inside D minor pentatonic', () => {
    const pcs = new Set([2, 5, 7, 9, 0]) // D F G A C
    for (let i = 0; i < 5; i++) for (let s = 0; s < 16; s++) expect(pcs.has(((stepPitch(i, s) % 12) + 12) % 12)).toBe(true)
  })
})
