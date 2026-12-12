'use client'

import { useState } from 'react'
import { cn } from '@/lib/utils'
import { Button } from '@/components/ui/Button'
import AvatarBadge from './AvatarBadge'
import type { CrewMate } from '@/store/api/bottleApi'

/** Pick up to 8 crew for the board. They aren't told, and the frames shuffle,
 *  so nobody is ranked. */
export default function CrewWallPicker({
  crew,
  saving,
  onSave,
}: {
  crew: CrewMate[]
  saving: boolean
  onSave: (ids: string[]) => void
}) {
  const [picked, setPicked] = useState<string[]>(() => crew.filter((c) => c.on_wall).map((c) => c.id))
  const toggle = (id: string) =>
    setPicked((p) => (p.includes(id) ? p.filter((x) => x !== id) : p.length < 8 ? [...p, id] : p))
  return (
    <div className="space-y-4">
      <p className="font-ui text-sm text-sand/60">
        Up to 8 crew in the frames on your board. They aren&rsquo;t told, and the frames shuffle, so nobody is first.
      </p>
      <p className="font-ui text-xs text-sand/45" aria-live="polite">{picked.length} of 8 chosen</p>
      <ul className="grid grid-cols-3 gap-2">
        {crew.map((c) => {
          const on = picked.includes(c.id)
          return (
            <li key={c.id}>
              <button
                type="button"
                aria-pressed={on}
                disabled={!on && picked.length >= 8}
                onClick={() => toggle(c.id)}
                className={cn(
                  'press flex w-full flex-col items-center gap-1 rounded-2xl p-2 outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60 disabled:opacity-40',
                  on ? 'bg-seafoam/15 ring-1 ring-seafoam/50' : 'bg-white/[0.04]',
                )}
              >
                <AvatarBadge avatar={c.avatar} size={48} label={`${c.alias}’s avatar`} />
                <span className="w-full truncate text-center font-ui text-[11px] text-sand/75">{c.alias}</span>
              </button>
            </li>
          )
        })}
      </ul>
      <Button className="w-full" disabled={saving} onClick={() => onSave(picked)}>
        {saving ? 'Hanging…' : 'Hang them up'}
      </Button>
    </div>
  )
}
