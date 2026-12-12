'use client'

import { useRef, useState, type PointerEvent } from 'react'
import { Undo2 } from 'lucide-react'
import { cn } from '@/lib/utils'
import { SAND_BG, SAND_COLORS, strokePath, type Point } from '@/lib/sand'
import { useAddStrokeMutation, useGetStrokesQuery, useUndoStrokeMutation, type Room } from '@/store/api/bottleApi'

// Sand Drawing (072): one patch of sand, a prompt, ten minutes. One soft pen,
// six colours, undo your own last stroke. Others' strokes arrive through a
// Realtime hint. The finished drawing is checked before it's kept.

const COLOR_NAMES = ['Sea green', 'Coral', 'Sand gold', 'Lilac', 'Sky', 'Driftwood']
const MAX_POINTS = 200

/** Keep at most n points, evenly, always the first and the last. */
function thin(p: Point[], n = MAX_POINTS): Point[] {
  if (p.length <= n) return p
  const step = (p.length - 1) / (n - 1)
  return Array.from({ length: n }, (_, i) => p[Math.round(i * step)])
}

export default function SandDrawingRoom({ room, live }: { room: Room; live: boolean }) {
  const { data: strokes } = useGetStrokesQuery(room.id)
  const [add] = useAddStrokeMutation()
  const [undo, undoState] = useUndoStrokeMutation()
  const [color, setColor] = useState(0)
  const [drawing, setDrawing] = useState<Point[] | null>(null)
  const [sending, setSending] = useState<{ c: number; p: Point[] }[]>([])
  const svg = useRef<SVGSVGElement>(null)

  const toPoint = (e: PointerEvent): Point => {
    const r = svg.current!.getBoundingClientRect()
    const clamp = (v: number) => Math.max(0, Math.min(1000, Math.round(v)))
    return [clamp(((e.clientX - r.left) / r.width) * 1000), clamp(((e.clientY - r.top) / r.height) * 1000)]
  }
  const down = (e: PointerEvent<SVGSVGElement>) => {
    if (!live) return
    e.currentTarget.setPointerCapture(e.pointerId)
    setDrawing([toPoint(e)])
  }
  const move = (e: PointerEvent<SVGSVGElement>) => {
    if (!drawing) return
    const pt = toPoint(e)
    const last = drawing[drawing.length - 1]
    if (Math.hypot(pt[0] - last[0], pt[1] - last[1]) >= 6) setDrawing([...drawing, pt])
  }
  const up = () => {
    if (!drawing) return
    const stroke = { c: color, p: thin(drawing) }
    setDrawing(null)
    setSending((s) => [...s, stroke])
    void add({ room: room.id, ...stroke }).finally(() => setSending((s) => s.filter((x) => x !== stroke)))
  }

  const shown = [...(strokes ?? []), ...sending, ...(drawing ? [{ c: color, p: drawing }] : [])]
  const hasMine = strokes?.some((s) => s.mine)

  return (
    <div className="space-y-4">
      {room.prompt && (
        <p className="text-center font-display text-xl text-sand">
          <span className="block font-ui text-xs text-sand/55">Draw together</span>
          {room.prompt}
        </p>
      )}
      <svg
        ref={svg}
        viewBox="0 0 1000 1000"
        role="img"
        aria-label={`Shared sand drawing, ${strokes?.length ?? 0} strokes`}
        className={cn('aspect-square w-full touch-none select-none rounded-3xl shadow-inner', live && 'cursor-crosshair')}
        onPointerDown={down}
        onPointerMove={move}
        onPointerUp={up}
        onPointerCancel={up}
      >
        <rect width="1000" height="1000" fill={SAND_BG} />
        {shown.map((s, i) => (
          <path
            key={i}
            d={strokePath(s.p)}
            stroke={SAND_COLORS[s.c] ?? SAND_COLORS[5]}
            strokeWidth={14}
            strokeLinecap="round"
            strokeLinejoin="round"
            fill="none"
            opacity={0.9}
          />
        ))}
      </svg>
      {live ? (
        <div className="flex items-center justify-between gap-3">
          <div role="radiogroup" aria-label="Colour" className="flex flex-wrap gap-2">
            {SAND_COLORS.map((c, i) => (
              <button
                key={c}
                type="button"
                role="radio"
                aria-checked={color === i}
                aria-label={COLOR_NAMES[i]}
                onClick={() => setColor(i)}
                className={cn(
                  'press h-11 w-11 rounded-full outline-none focus-visible:ring-2 focus-visible:ring-seafoam/70',
                  color === i && 'ring-2 ring-sand ring-offset-2 ring-offset-ocean-deep',
                )}
                style={{ background: c }}
              />
            ))}
          </div>
          <button
            type="button"
            onClick={() => undo(room.id)}
            disabled={!hasMine || undoState.isLoading}
            className="press inline-flex min-h-[44px] items-center gap-1.5 rounded-full px-3 font-ui text-sm text-sand/70 outline-none hover:text-sand focus-visible:ring-2 focus-visible:ring-seafoam/60 disabled:opacity-40"
          >
            <Undo2 size={16} aria-hidden="true" /> Undo
          </button>
        </div>
      ) : (
        <p className="text-center font-ui text-sm text-sand/55">
          The tide&rsquo;s coming in. Your drawing is checked, then kept in your Cabin.
        </p>
      )}
    </div>
  )
}
