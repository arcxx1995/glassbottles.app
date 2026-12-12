'use client'

import { useMemo, useState } from 'react'
import { useRouter } from 'next/navigation'
import AvatarBadge from '@/components/cabin/AvatarBadge'
import { Button } from '@/components/ui/Button'
import { Tabs } from '@/components/ui/Tabs'
import { clockTime } from '@/components/gatherings/useServerClock'
import { ACTIVITY_NAME } from '@/components/gatherings/OnDeck'
import { noticeSlots } from '@/lib/wave2'
import {
  useDropNoticeMutation,
  useGetNoticesQuery,
  useJoinRoomMutation,
  usePostNoticeMutation,
  useTakeNoticeMutation,
  type Notice,
  type RoomKind,
} from '@/store/api/bottleApi'

// Noticeboard (075): structured invitations, no free text. "Now" opens the
// room you're in to others; "later today" sets aside a Quiet Shift. Crew see
// a notice first, everyone else (not on Low) a little later.

const WHEN = [
  { value: 'now', label: 'Now' },
  { value: 'later', label: 'Later today' },
] as const
const ERRORS: Record<string, string> = {
  not_in_a_room: 'Join a room first, then put up a notice for it.',
  rate_limited: 'You put one up recently. Give it a little while.',
  too_many: 'You have three notices up already.',
  full: 'Those seats were just taken.',
  closed: 'That notice has come down.',
  bad_notice: 'Pick a time between 10 minutes and 12 hours from now.',
}
const errorText = (e: unknown) => {
  const msg = (e as { error?: string } | undefined)?.error ?? ''
  const k = Object.keys(ERRORS).find((key) => msg.includes(key))
  return e ? (k ? ERRORS[k] : 'Something went wrong. Please try again.') : null
}
const selectCls = 'h-11 rounded-full bg-white/[0.06] px-3 font-ui text-sm text-sand outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60'

export default function Noticeboard({ now, current }: { now: number; current: { id: string; kind: RoomKind } | null }) {
  const router = useRouter()
  const { data } = useGetNoticesQuery(undefined, {
    // eslint-disable-next-line no-restricted-syntax -- polls a Supabase RPC (queryFn), not a Vercel /api route
    pollingInterval: 60_000,
    skipPollingIfUnfocused: true,
  })
  const [post, postState] = usePostNoticeMutation()
  const [take, takeState] = useTakeNoticeMutation()
  const [drop] = useDropNoticeMutation()
  const [joinRoom] = useJoinRoomMutation()
  const [open, setOpen] = useState(false)
  const [when, setWhen] = useState<'now' | 'later'>('now')
  const slots = useMemo(() => noticeSlots(new Date(now)), [Math.floor(now / 60_000)]) // eslint-disable-line react-hooks/exhaustive-deps
  const [slot, setSlot] = useState('')
  const [length, setLength] = useState(25)
  const [seats, setSeats] = useState(2)

  async function submit(e: React.FormEvent) {
    e.preventDefault()
    const r = when === 'now'
      ? await post({ kind: current?.kind ?? 'quiet_shift', at: null, length: 25, seats })
      : await post({ kind: 'quiet_shift', at: slot || slots[0]?.toISOString(), length, seats })
    if ('data' in r) setOpen(false)
  }
  async function yes(n: Notice) {
    const r = await take(n.id)
    if ('data' in r && r.data && n.now) router.push(`/gatherings/${r.data}`)
  }

  return (
    <section className="rounded-3xl bg-white/[0.04] p-5 space-y-3" aria-labelledby="nb-title">
      <div className="flex items-baseline justify-between gap-3">
        <h2 id="nb-title" className="font-display text-xl text-sand">Noticeboard</h2>
        {!open && <Button size="sm" variant="glass" onClick={() => setOpen(true)}>Put up a notice</Button>}
      </div>

      {open && (
        <form onSubmit={submit} className="space-y-3 rounded-2xl bg-white/[0.04] p-4">
          <Tabs id="nb-when" tabs={WHEN} value={when} onChange={setWhen} />
          {when === 'now' ? (
            <p className="font-ui text-sm text-sand/70">
              {current?.kind === 'night_watch' || current?.kind === 'quiz'
                ? 'This one needs no notice: anyone can join it from Gather.'
                : current
                ? `Invite others into your ${ACTIVITY_NAME[current.kind]}. Your crew hear about it straight away.`
                : 'Join a room first; then you can invite others into it.'}
            </p>
          ) : (
            <div className="flex flex-wrap items-center gap-2">
              <label htmlFor="nb-slot" className="font-ui text-sm text-sand/70">Quiet Shift at</label>
              <select id="nb-slot" value={slot || slots[0]?.toISOString()} onChange={(e) => setSlot(e.target.value)} className={selectCls}>
                {slots.map((d) => <option key={d.toISOString()} value={d.toISOString()}>{clockTime(d.toISOString())}</option>)}
              </select>
              <label htmlFor="nb-length" className="sr-only">Length</label>
              <select id="nb-length" value={length} onChange={(e) => setLength(Number(e.target.value))} className={selectCls}>
                <option value={25}>25 min</option>
                <option value={50}>50 min</option>
              </select>
            </div>
          )}
          <div className="flex items-center gap-2">
            <label htmlFor="nb-seats" className="font-ui text-sm text-sand/70">Seats for others</label>
            <select id="nb-seats" value={seats} onChange={(e) => setSeats(Number(e.target.value))} className={selectCls}>
              {[1, 2, 3, 4, 5].map((n) => <option key={n} value={n}>{n}</option>)}
            </select>
          </div>
          {postState.error ? <p role="alert" className="font-ui text-sm text-coral">{errorText(postState.error)}</p> : null}
          <div className="flex gap-2">
            <Button type="submit" size="sm" disabled={postState.isLoading || (when === 'now' && (!current || current.kind === 'night_watch' || current.kind === 'quiz'))}>Put it up</Button>
            <Button type="button" size="sm" variant="ghost" onClick={() => setOpen(false)}>Not now</Button>
          </div>
        </form>
      )}

      {data && data.length === 0 && !open && (
        <p className="font-ui text-sm leading-relaxed text-sand/60">Nothing pinned up right now.</p>
      )}
      {data && data.length > 0 && (
        <ul className="space-y-2">
          {data.map((n) => {
            const starts = new Date(n.starts_at).getTime()
            const soon = starts - now <= 15 * 60_000
            return (
              <li key={n.id} data-notice={n.id} className="flex items-center gap-3 rounded-2xl bg-white/[0.04] p-3">
                <AvatarBadge avatar={n.avatar} size={36} label={`${n.alias}’s avatar`} />
                <div className="min-w-0 flex-1 font-ui text-sm text-sand/85">
                  <span className="flex min-w-0 items-baseline gap-1.5">
                    <span className="truncate">{n.mine ? 'Your notice' : n.alias}</span>
                    {n.crew && !n.mine && <span className="shrink-0 text-xs text-seafoam">crew</span>}
                  </span>
                  <span className="block text-xs text-sand/50">
                    {ACTIVITY_NAME[n.kind]}{n.length ? ` · ${n.length} min` : ''} · {n.now ? 'now' : starts > now ? clockTime(n.starts_at) : 'starting'}
                  </span>
                  <span className="block text-xs text-sand/50">{n.seats_left === 1 ? 'One seat left' : `${n.seats_left} seats left`}</span>
                </div>
                {n.mine ? (
                  <div className="flex flex-col gap-1.5">
                    {!n.now && n.room && soon && <Button size="sm" onClick={() => void joinRoom(n.room!).then(() => router.push(`/gatherings/${n.room}`))}>Take your desk</Button>}
                    <Button size="sm" variant="ghost" onClick={() => void drop(n.id)}>Take down</Button>
                  </div>
                ) : n.taken ? (
                  <div className="flex flex-col gap-1.5">
                    {n.room && (n.now || soon)
                      ? <Button size="sm" onClick={() => void (n.now ? Promise.resolve() : joinRoom(n.room!)).then(() => router.push(`/gatherings/${n.room}`))}>Take your desk</Button>
                      : <span className="font-ui text-xs text-seafoam">Seat kept</span>}
                    <Button size="sm" variant="ghost" onClick={() => void drop(n.id)}>Give it back</Button>
                  </div>
                ) : (
                  <Button size="sm" variant="glass" disabled={takeState.isLoading || n.seats_left <= 0} onClick={() => void yes(n)}>
                    {n.now ? 'Join' : 'Save a seat'}
                  </Button>
                )}
              </li>
            )
          })}
        </ul>
      )}
      {takeState.error ? <p role="alert" className="font-ui text-sm text-coral">{errorText(takeState.error)}</p> : null}
    </section>
  )
}
