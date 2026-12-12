'use client'

import { useState } from 'react'
import { Dices, Plus } from 'lucide-react'
import { cn } from '@/lib/utils'
import { Button } from '@/components/ui/Button'
import AvatarBadge from '@/components/cabin/AvatarBadge'
import { TIDY, rollChore, type TidyCategory } from '@/lib/wave1'
import {
  useAddChoreMutation,
  useGetChoresQuery,
  useSetShiftGoalMutation,
  useSetTidyIconMutation,
  useTickShiftGoalMutation,
  type Chore,
  type Room,
} from '@/store/api/bottleApi'

// Tidy Tide (Wave 1, 073): fifteen minutes of small chores, side by side.
// Your chore list is private; the others only see what kind of chore you're
// on (an icon), and a lantern when you finish it.

export default function TidyTideRoom({ room, live }: { room: Room; live: boolean }) {
  const { data: chores } = useGetChoresQuery()
  const [addChore] = useAddChoreMutation()
  const [setGoal] = useSetShiftGoalMutation()
  const [setIcon] = useSetTidyIconMutation()
  const [tick, tickState] = useTickShiftGoalMutation()
  const [label, setLabel] = useState('')
  const [category, setCategory] = useState<TidyCategory>('dishes')
  const [current, setCurrent] = useState<Chore | null>(null)

  async function pick(c: Chore) {
    setCurrent(c)
    await setGoal({ room: room.id, goal: c.label })
    await setIcon({ room: room.id, category: c.category })
  }

  return (
    <div className="space-y-5">
      <ul className="grid grid-cols-3 gap-2 rounded-3xl bg-white/[0.04] p-3" aria-label="Tidying now">
        {room.seats.map((s) => {
          const t = s.icon ? TIDY[s.icon as TidyCategory] : null
          return (
            <li key={s.id} className="flex flex-col items-center gap-1">
              <span className="relative">
                <AvatarBadge avatar={s.avatar} size={56} label={`${s.alias}’s avatar`} />
                {t && (
                  <span className="absolute -bottom-1 -right-1 grid h-7 w-7 place-items-center rounded-full bg-ocean-mid text-sand ring-1 ring-white/10" title={t.label}>
                    <t.Icon size={14} aria-label={t.label} />
                  </span>
                )}
              </span>
              <span className="max-w-[6rem] truncate font-ui text-[11px] text-sand/65">
                {s.me ? 'You' : s.alias}{s.done ? ' ✓' : ''}
              </span>
            </li>
          )
        })}
      </ul>

      {live && (
        <section className="space-y-3 rounded-3xl glass-tint p-4" aria-label="Your chore">
          {current ? (
            <div className="flex items-center justify-between gap-3">
              <p className="font-display text-lg text-sand">{current.label}</p>
              <Button size="sm" disabled={tickState.isLoading} onClick={() => tick({ room: room.id, done: !room.me.done })} aria-pressed={room.me.done}>
                {room.me.done ? 'Done ✓' : 'Done'}
              </Button>
            </div>
          ) : (
            <p className="font-ui text-sm text-sand/70">Pick a chore, or let the dice choose. Only the kind of chore shows to others.</p>
          )}
          <div className="flex flex-wrap gap-2">
            <Button size="sm" variant="glass" disabled={!chores?.length} onClick={() => { const c = rollChore(chores ?? [], current?.id); if (c) void pick(c) }}>
              <Dices size={15} aria-hidden="true" /> Roll the chore dice
            </Button>
            {chores?.map((c) => {
              const t = TIDY[c.category as TidyCategory]
              return (
                <button
                  key={c.id}
                  type="button"
                  onClick={() => void pick(c)}
                  aria-pressed={current?.id === c.id}
                  className={cn(
                    'press inline-flex min-h-[44px] items-center gap-1.5 rounded-full px-3 font-ui text-xs outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60',
                    current?.id === c.id ? 'bg-seafoam/20 text-sand ring-1 ring-seafoam/50' : 'bg-white/[0.05] text-sand/75',
                  )}
                >
                  {t && <t.Icon size={13} aria-hidden="true" />} {c.label}
                </button>
              )
            })}
          </div>
          <form
            className="flex flex-wrap items-center gap-2"
            onSubmit={(e) => {
              e.preventDefault()
              if (label.trim()) void addChore({ label: label.trim(), category }).then(() => setLabel(''))
            }}
          >
            <label htmlFor="chore" className="sr-only">A chore</label>
            <input id="chore" value={label} maxLength={60} onChange={(e) => setLabel(e.target.value)} placeholder="Add a chore"
              className="h-11 min-w-0 flex-1 rounded-full bg-white/[0.06] px-4 font-ui text-base text-sand outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60" />
            <label htmlFor="chore-kind" className="sr-only">Kind of chore</label>
            <select id="chore-kind" value={category} onChange={(e) => setCategory(e.target.value as TidyCategory)}
              className="h-11 rounded-full bg-white/[0.06] px-3 font-ui text-sm text-sand outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60">
              {(Object.keys(TIDY) as TidyCategory[]).map((k) => <option key={k} value={k}>{TIDY[k].label}</option>)}
            </select>
            <Button type="submit" size="sm" variant="ghost" aria-label="Add chore"><Plus size={15} aria-hidden="true" /></Button>
          </form>
        </section>
      )}
    </div>
  )
}
