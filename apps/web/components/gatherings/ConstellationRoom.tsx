'use client'

import { useMemo, useState } from 'react'
import { Button } from '@/components/ui/Button'
import CrisisSupport from '@/components/bottle/CrisisSupport'
import { cn } from '@/lib/utils'
import { HELD_COPY, checkMessage, type CheckResult } from '@/lib/messageCheck'
import { splitMyth, starField } from '@/lib/wave3'
import { useNameConstellationMutation, useSaveConstellationMutation, type Room } from '@/store/api/bottleApi'

// Constellation Night (076): one shared sky (drawn from the room id, so all
// see the same stars). Join 2–12 stars into a shape, then name it with one
// line of myth, screened before the others read it. Kept in every Cabin.

const HELD: Record<string, string> = { ...HELD_COPY, review: 'It couldn’t be checked. Try other words.' }
type Shape = { alias: string; mine: boolean; stars: number[]; myth?: string | null }

/** The sky with shapes drawn on it; tap a star to add it when picking. */
export function Sky({ seed, shapes, picking, onPick, label }: {
  seed: string
  shapes: Shape[]
  picking?: number[]
  onPick?: (i: number) => void
  label: string
}) {
  const stars = useMemo(() => starField(seed), [seed])
  const path = (ids: number[]) => ids.map((s, i) => `${i ? 'L' : 'M'}${stars[s].x} ${stars[s].y}`).join(' ')
  return (
    <svg viewBox="0 0 100 100" className="w-full rounded-3xl bg-[#060c18]" role="img" aria-label={label}>
      {shapes.map((s) => (
        <path key={s.alias} d={path(s.stars)} fill="none" strokeWidth={0.5}
          className={s.mine ? 'stroke-seafoam' : 'stroke-sand/40'} strokeLinecap="round" strokeLinejoin="round" />
      ))}
      {picking && picking.length > 1 && <path d={path(picking)} fill="none" strokeWidth={0.6} className="stroke-seafoam" strokeDasharray="1.5 1" />}
      {stars.map((st, i) => {
        const on = picking?.includes(i)
        return (
          <g key={i}>
            <circle cx={st.x} cy={st.y} r={on ? st.r + 0.6 : st.r} className={on ? 'fill-seafoam' : 'fill-sand/80'} />
            {onPick && (
              <circle cx={st.x} cy={st.y} r={3.2} fill="transparent" role="button" tabIndex={0}
                aria-label={`Star ${i + 1}${on ? ', chosen' : ''}`}
                onClick={() => onPick(i)}
                onKeyDown={(e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); onPick(i) } }}
                className="cursor-pointer outline-none focus-visible:stroke-seafoam" strokeWidth={0.4} />
            )}
          </g>
        )
      })}
    </svg>
  )
}

/** The names and myths under a sky. */
export function Myths({ shapes }: { shapes: Shape[] }) {
  const [open, setOpen] = useState<string | null>(null)
  const named = shapes.filter((s) => s.myth)
  if (!named.length) return null
  return (
    <ul className="space-y-1.5">
      {named.map((s) => {
        const m = splitMyth(s.myth)!
        return (
          <li key={s.alias}>
            <button type="button" aria-expanded={open === s.alias} onClick={() => setOpen(open === s.alias ? null : s.alias)}
              className={cn('font-display text-base outline-none focus-visible:underline', s.mine ? 'text-seafoam' : 'text-sand/85')}>
              {m.name}
            </button>
            <span className="ml-2 font-ui text-xs text-sand/45">{s.mine ? 'yours' : s.alias}</span>
            {open === s.alias && <p className="font-ui text-sm leading-relaxed text-sand/70">{m.myth}</p>}
          </li>
        )
      })}
    </ul>
  )
}

export default function ConstellationRoom({ room, live }: { room: Room; live: boolean }) {
  const [saveShape, saveState] = useSaveConstellationMutation()
  const [nameIt, nameState] = useNameConstellationMutation()
  const shapes = room.shapes ?? []
  const mine = shapes.find((s) => s.mine)
  const [pick, setPick] = useState<number[]>([])
  const [name, setName] = useState('')
  const [myth, setMyth] = useState('')
  const [check, setCheck] = useState<CheckResult | null>(null)
  const [checking, setChecking] = useState(false)
  const drawing = live && !mine?.named

  const onPick = (i: number) => setPick((p) => (p[p.length - 1] === i ? p.slice(0, -1) : p.length < 12 ? [...p, i] : p))

  async function submitName(e: React.FormEvent) {
    e.preventDefault()
    setChecking(true)
    const r = await checkMessage(`${name.trim()}\n${myth.trim()}`)
    setChecking(false)
    setCheck(r)
    if (r.verdict === 'ok') await nameIt({ room: room.id, name: name.trim(), myth: myth.trim() })
  }

  const others = shapes.filter((s) => !s.mine || !drawing)
  return (
    <div className="space-y-4">
      <p className="font-ui text-sm text-sand/60">
        {drawing
          ? mine ? 'Happy with your shape? Give it a name and a line of myth.' : 'Tap stars in order to join them into a shape: 2 to 12 stars.'
          : 'Your sky tonight. Tap a name to read its myth.'}
      </p>
      <Sky
        seed={room.id}
        shapes={drawing ? others.filter((s) => !s.mine) : shapes}
        picking={drawing ? (pick.length ? pick : mine?.stars) : undefined}
        onPick={drawing ? onPick : undefined}
        label="The shared star field"
      />
      {drawing && (
        <div className="flex flex-wrap gap-2">
          <Button size="sm" disabled={pick.length < 2 || saveState.isLoading}
            onClick={() => void saveShape({ room: room.id, stars: pick }).then((r) => 'data' in r && setPick([]))}>
            {mine ? 'Save the new shape' : 'Save my shape'}
          </Button>
          <Button size="sm" variant="ghost" disabled={!pick.length} onClick={() => setPick((p) => p.slice(0, -1))}>Undo star</Button>
          <Button size="sm" variant="ghost" disabled={!pick.length} onClick={() => setPick([])}>Clear</Button>
        </div>
      )}
      {drawing && mine && (
        <form onSubmit={submitName} className="space-y-2 rounded-2xl bg-white/[0.04] p-4">
          <label htmlFor="cn-name" className="block font-ui text-xs text-sand/60">Its name</label>
          <input id="cn-name" value={name} maxLength={40} onChange={(e) => { setName(e.target.value); setCheck(null) }}
            placeholder="The Kettle" className="h-11 w-full rounded-full bg-white/[0.06] px-4 font-ui text-base text-sand outline-none placeholder:text-sand/35 focus-visible:ring-2 focus-visible:ring-seafoam/60" />
          <label htmlFor="cn-myth" className="block font-ui text-xs text-sand/60">Its myth, in one line</label>
          <input id="cn-myth" value={myth} maxLength={140} onChange={(e) => { setMyth(e.target.value); setCheck(null) }}
            placeholder="It boils once a year, when the sea is cold." className="h-11 w-full rounded-full bg-white/[0.06] px-4 font-ui text-base text-sand outline-none placeholder:text-sand/35 focus-visible:ring-2 focus-visible:ring-seafoam/60" />
          <Button type="submit" size="sm" disabled={!name.trim() || !myth.trim() || checking || nameState.isLoading}>
            {checking ? 'Checking…' : 'Name it'}
          </Button>
          {check?.verdict === 'held' && <p role="alert" className="font-ui text-xs text-coral">That can&rsquo;t be used. {HELD[check.reason ?? ''] ?? HELD.review}</p>}
          {check?.verdict === 'crisis' && <CrisisSupport lead="That line won’t be shown to the others." />}
          {check?.verdict === 'unknown' && <p role="alert" className="font-ui text-xs text-coral">The screen didn&rsquo;t answer. Try again in a moment.</p>}
        </form>
      )}
      {mine?.named && mine.state === 'pending' && <p className="font-ui text-xs text-sand/45">Your name and myth are being read by the screen.</p>}
      {mine?.state === 'held' && <p className="font-ui text-xs text-coral">Your myth wasn&rsquo;t shown to the others. {HELD[mine.reason ?? ''] ?? HELD.review}</p>}
      <Myths shapes={shapes} />
    </div>
  )
}
