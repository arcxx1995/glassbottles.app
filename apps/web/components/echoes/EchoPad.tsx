'use client'

import { useRef, useState, type PointerEvent } from 'react'
import { Undo2 } from 'lucide-react'
import { Button } from '@/components/ui/Button'
import { cn } from '@/lib/utils'
import { SAND_BG, SAND_COLORS, strokePath, type Point, type Stroke } from '@/lib/sand'

// A private patch of sand for one Echoes turn (077): draw, undo, then send.
// Nothing leaves the device until "Send"; then it's screened before anyone sees it.

const COLOR_NAMES = ['Sea green', 'Coral', 'Sand gold', 'Lilac', 'Sky', 'Driftwood']
const MAX_POINTS = 200
const MAX_STROKES = 60
function thin(p: Point[], n = MAX_POINTS): Point[] {
  if (p.length <= n) return p
  const step = (p.length - 1) / (n - 1)
  return Array.from({ length: n }, (_, i) => p[Math.round(i * step)])
}

export default function EchoPad({ onSend, sending }: { onSend: (strokes: Stroke[]) => void; sending: boolean }) {
  const [strokes, setStrokes] = useState<Stroke[]>([])
  const [drawing, setDrawing] = useState<Point[] | null>(null)
  const [color, setColor] = useState(0)
  const svg = useRef<SVGSVGElement>(null)
  const toPoint = (e: PointerEvent): Point => {
    const r = svg.current!.getBoundingClientRect()
    const clamp = (v: number) => Math.max(0, Math.min(1000, Math.round(v)))
    return [clamp(((e.clientX - r.left) / r.width) * 1000), clamp(((e.clientY - r.top) / r.height) * 1000)]
  }
  const up = () => {
    if (drawing && drawing.length > 1 && strokes.length < MAX_STROKES) setStrokes((s) => [...s, { c: color, p: thin(drawing) }])
    setDrawing(null)
  }
  return (
    <div className="space-y-3">
      <svg
        ref={svg}
        viewBox="0 0 1000 1000"
        role="img"
        aria-label={`Your drawing, ${strokes.length} strokes`}
        className="w-full touch-none rounded-3xl"
        style={{ background: SAND_BG }}
        onPointerDown={(e) => { e.currentTarget.setPointerCapture(e.pointerId); setDrawing([toPoint(e)]) }}
        onPointerMove={(e) => drawing && setDrawing((d) => (d ? [...d, toPoint(e)] : d))}
        onPointerUp={up}
        onPointerCancel={up}
      >
        {strokes.map((s, i) => <path key={i} d={strokePath(s.p)} stroke={SAND_COLORS[s.c]} strokeWidth={10} fill="none" strokeLinecap="round" strokeLinejoin="round" />)}
        {drawing && <path d={strokePath(drawing)} stroke={SAND_COLORS[color]} strokeWidth={10} fill="none" strokeLinecap="round" strokeLinejoin="round" />}
      </svg>
      <div className="flex flex-wrap items-center gap-2">
        <div role="radiogroup" aria-label="Colour" className="flex gap-1.5">
          {SAND_COLORS.map((c, i) => (
            <button key={c} type="button" role="radio" aria-checked={color === i} aria-label={COLOR_NAMES[i]} onClick={() => setColor(i)}
              className={cn('h-9 w-9 rounded-full outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60', color === i && 'ring-2 ring-sand')}
              style={{ background: c }} />
          ))}
        </div>
        <Button size="sm" variant="ghost" disabled={!strokes.length} onClick={() => setStrokes((s) => s.slice(0, -1))}>
          <Undo2 size={14} aria-hidden="true" /> Undo
        </Button>
      </div>
      <Button className="w-full" disabled={!strokes.length || sending} onClick={() => onSend(strokes)}>
        {sending ? 'Sending…' : 'Send my drawing'}
      </Button>
    </div>
  )
}
