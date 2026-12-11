import { describe, expect, it } from 'vitest'
import { WOODS, cabinSvg } from './scene'

const sea = { deep: '#0a1628', mid: '#0d2137', foam: '#4ecdc4' }

describe('cabin scene', () => {
  it('paints every wood, the same way every time', () => {
    for (const wood of WOODS) {
      const a = cabinSvg({ wood, sea })
      expect(a).not.toMatch(/undefined|NaN/)
      expect(cabinSvg({ wood, sea })).toBe(a)
    }
  })
})
