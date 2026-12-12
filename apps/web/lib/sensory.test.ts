import { describe, expect, it } from 'vitest'
import { DEFAULT_SENSORY, applySensory, parseSensory } from './sensory'

describe('sensory prefs', () => {
  it('falls back to defaults for anything odd', () => {
    expect(parseSensory(null)).toEqual(DEFAULT_SENSORY)
    expect(parseSensory('{not json')).toEqual(DEFAULT_SENSORY)
    expect(parseSensory('{"font":"comic","scale":9,"lowStim":"yes","ambient":{"rain":-1,"wind":"x"}}')).toEqual({
      ...DEFAULT_SENSORY, scale: 1.4, ambient: { ...DEFAULT_SENSORY.ambient, rain: 0 },
    })
  })
  it('paints the html element', () => {
    const el = { dataset: {} as Record<string, string>, style: { setProperty(k: string, v: string) { (this as unknown as Record<string, string>)[k] = v } } }
    applySensory({ ...DEFAULT_SENSORY, font: 'lexend', lowStim: true, scale: 1.2 }, el as unknown as HTMLElement)
    expect(el.dataset).toEqual({ readFont: 'lexend', lowstim: '' })
    expect((el.style as unknown as Record<string, string>)['--text-scale']).toBe('1.2')
    applySensory(DEFAULT_SENSORY, el as unknown as HTMLElement)
    expect(el.dataset).toEqual({})
  })
})
