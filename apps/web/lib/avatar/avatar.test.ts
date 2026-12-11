import { describe, expect, it } from 'vitest'
import { ACCENTS, EYES, HATS, NECKS, SPECIES, avatarSvg, normalizeAvatar } from './avatar'

describe('avatar', () => {
  it('draws every part on every species without gaps', () => {
    for (const species of SPECIES)
      for (const coat of [0, 1, 2, 3])
        for (const [i, hat] of HATS.entries()) {
          const svg = avatarSvg({
            species, coat, hat,
            eyes: EYES[i % EYES.length], neck: NECKS[i % NECKS.length],
            accent: Object.keys(ACCENTS)[i % 8] as keyof typeof ACCENTS, blush: i % 2 === 0,
          })
          expect(svg).not.toMatch(/undefined|NaN/)
        }
  })

  it('normalises anything to known parts', () => {
    expect(normalizeAvatar({ species: '<script>', coat: 9, eyes: 'x', hat: 1, accent: 'red', blush: 'yes' })).toEqual({
      species: 'otter', coat: 0, eyes: 'dot', hat: 'none', neck: 'none', accent: 'seafoam', blush: false,
    })
    const ok = { species: 'heron', coat: 2, eyes: 'sleepy', hat: 'beret', neck: 'scarf', accent: 'rose', blush: true }
    expect(normalizeAvatar(ok)).toEqual(ok)
    expect(avatarSvg(normalizeAvatar(null))).toContain('otter avatar')
  })
})
