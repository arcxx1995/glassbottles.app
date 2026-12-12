import { describe, expect, it } from 'vitest'
import * as web from './sand'
import * as edge from '../../../supabase/functions/_shared/sand'
import { DRAWING_SCHEMA, parseDrawingVerdict } from '../../../supabase/functions/screen-drawing/drawing'

const strokes: web.Stroke[] = [
  { c: 0, p: [[10, 20], [30, 40], [50, 60]] },
  { c: 4, p: [[500, 500]] },
  { c: 9, p: [[0, 0], [1000, 1000]] },
]

describe('sand drawings', () => {
  it('draws the same picture in the browser and the edge function', () => {
    expect(edge.sandSvg(strokes)).toBe(web.sandSvg(strokes))
    expect(edge.SAND_COLORS).toEqual(web.SAND_COLORS)
  })
  it('draws dots and lines, and unknown colours as the last one', () => {
    expect(web.strokePath([[1, 2]])).toBe('M1 2 l0.1 0')
    expect(web.strokePath([[1, 2], [3, 4]])).toBe('M1 2 L3 4')
    expect(web.sandSvg(strokes)).toContain(`stroke="${web.SAND_COLORS[5]}"`)
  })
})

describe('drawing screen', () => {
  it('is fail-closed', () => {
    expect(parseDrawingVerdict({ verdict: 'ok', reason: 'none' })).toEqual({ verdict: 'ok' })
    expect(parseDrawingVerdict({ verdict: 'held', reason: 'contact' })).toEqual({ verdict: 'held', reason: 'contact' })
    expect(parseDrawingVerdict({ verdict: 'held', reason: 'weird' })).toEqual({ verdict: 'held', reason: 'review' })
    expect(parseDrawingVerdict({ verdict: 'maybe' })).toBeNull()
    expect(parseDrawingVerdict(null)).toBeNull()
    expect(DRAWING_SCHEMA.required).toEqual(['verdict', 'reason'])
  })
})
