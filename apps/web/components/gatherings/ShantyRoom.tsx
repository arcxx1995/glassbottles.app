'use client'

import { useEffect, useState } from 'react'
import { Pause, Play } from 'lucide-react'
import { Button } from '@/components/ui/Button'
import { cn } from '@/lib/utils'
import { INSTRUMENTS, STEPS, hasStep, toggleStep } from '@/lib/wave3'
import { play, setPattern, stop } from '@/lib/shanty'
import { useSetShantyRowMutation, type Room, type ShantyRow } from '@/store/api/bottleApi'

// Sea Shanty (076): a 16-step loop, five instruments, one each. Every note is
// in one pentatonic key, so nothing clashes. Sound is off until you press
// Play; only patterns are saved, kept in every Cabin at the end.

function usePlayer(rows: ShantyRow[]) {
  const [at, setAt] = useState(-1)
  const playing = at >= 0
  useEffect(() => { if (playing) setPattern(rows) }, [rows, playing])
  useEffect(() => () => stop(), [])
  const toggle = () => (playing ? stop() : play(rows, setAt))
  return { at, playing, toggle }
}

function Grid({ rows, at, mine, onToggle, onClaim }: {
  rows: ShantyRow[]
  at: number
  mine?: number
  onToggle?: (step: number) => void
  onClaim?: (instrument: number, step: number) => void
}) {
  return (
    <div className="space-y-2 overflow-x-auto" role="group" aria-label="The loop">
      {INSTRUMENTS.map((name, inst) => {
        const row = rows.find((r) => r.instrument === inst)
        const ownedByMe = inst === mine
        const free = !row && mine === undefined && !!onClaim
        return (
          <div key={name} role="group" aria-label={name} className="flex items-center gap-2">
            <span className="w-[4.5rem] shrink-0 font-ui text-[11px] leading-tight text-sand/60">
              {name}
              <span className="block text-sand/40">{row ? (row.mine ? 'you' : row.alias) : free ? 'free: tap a beat' : ''}</span>
            </span>
            <div className="grid min-w-0 flex-1 gap-[3px]" style={{ gridTemplateColumns: `repeat(${STEPS}, minmax(0, 1fr))` }}>
              {Array.from({ length: STEPS }, (_, i) => {
                const on = !!row && hasStep(row.steps, i)
                const can = ownedByMe || free
                return (
                  <button
                    key={i}
                    type="button"
                    aria-label={`${name}, beat ${i + 1}${on ? ', on' : ''}`}
                    aria-pressed={on}
                    disabled={!can}
                    onClick={() => (ownedByMe ? onToggle?.(i) : onClaim?.(inst, i))}
                    className={cn('aspect-square min-w-0 rounded-[3px] outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60',
                      on ? 'bg-seafoam' : i % 4 === 0 ? 'bg-white/[0.12]' : 'bg-white/[0.06]',
                      at === i && 'ring-1 ring-sand/70',
                      can ? 'cursor-pointer hover:brightness-125' : 'cursor-default')}
                  />
                )
              })}
            </div>
          </div>
        )
      })}
    </div>
  )
}

/** A saved loop, playable (Cabin keepsakes). */
export function LoopPlayer({ rows, label }: { rows: ShantyRow[]; label: string }) {
  const { at, playing, toggle } = usePlayer(rows)
  return (
    <div className="space-y-2">
      <Grid rows={rows} at={at} />
      <Button size="sm" variant="glass" onClick={toggle} aria-label={`${playing ? 'Stop' : 'Play'} ${label}`}>
        {playing ? <Pause size={14} aria-hidden="true" /> : <Play size={14} aria-hidden="true" />} {playing ? 'Stop' : 'Play'}
      </Button>
    </div>
  )
}

export default function ShantyRoom({ room, live }: { room: Room; live: boolean }) {
  const [setRow, rowState] = useSetShantyRowMutation()
  const server = room.rows ?? []
  const mineServer = server.find((r) => r.mine)
  // My row is local first, so taps answer at once; the room catches up.
  const [local, setLocal] = useState<ShantyRow | null>(null)
  useEffect(() => { if (mineServer && !local) setLocal(mineServer) }, [mineServer, local])
  const rows = local ? [...server.filter((r) => !r.mine), { ...local, mine: true }] : server
  const { at, playing, toggle } = usePlayer(rows)
  const taken = ((rowState.error as { error?: string } | undefined)?.error ?? '').includes('taken')

  function push(next: ShantyRow) {
    setLocal(next)
    void setRow({ room: room.id, instrument: next.instrument, steps: next.steps }).then((r) => {
      if ('error' in r) setLocal(mineServer ?? null)
    })
  }

  return (
    <div className="space-y-4">
      <p className="font-ui text-sm text-sand/60">
        {live
          ? local ? 'Tap beats on your row. Press Play to hear it; everyone hears their own copy.' : 'Pick a free instrument by tapping one of its beats.'
          : 'The loop you made together. It’s kept in your Cabin.'}
      </p>
      <Grid
        rows={rows}
        at={at}
        mine={local?.instrument}
        onToggle={live && local ? (i) => push({ ...local, steps: toggleStep(local.steps, i) }) : undefined}
        onClaim={live && !local ? (inst, i) => push({ instrument: inst, steps: toggleStep(0, i), mine: true }) : undefined}
      />
      {taken && <p role="alert" className="font-ui text-xs text-coral">Someone just took that one. Pick another.</p>}
      <Button variant="glass" className="w-full" onClick={toggle}>
        {playing ? <Pause size={16} aria-hidden="true" /> : <Play size={16} aria-hidden="true" />} {playing ? 'Stop' : 'Play'}
      </Button>
    </div>
  )
}
