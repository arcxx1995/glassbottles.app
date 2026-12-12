'use client'

import { useEffect, useState } from 'react'
import Link from 'next/link'
import { useRouter } from 'next/navigation'
import { PageTitle } from '@/components/layout/AppShell'
import { Button } from '@/components/ui/Button'
import { Tabs } from '@/components/ui/Tabs'
import Switch from '@/components/ui/Switch'
import KeeperPlans from '@/components/keeper/KeeperPlans'
import { clockTime, mmss, useServerClock } from '@/components/gatherings/useServerClock'
import OnDeck from '@/components/gatherings/OnDeck'
import Noticeboard from '@/components/gatherings/Noticeboard'
import type { RoomKind } from '@/store/api/bottleApi'
import { enablePush, getPushState } from '@/lib/push'
import {
  useGetGatheringsQuery,
  useGetNightWatchQuery,
  useGetQuizQuery,
  useJoinQuizMutation,
  useJoinNightWatchMutation,
  useJoinNextShiftMutation,
  useFindTableMutation,
  useJoinRoomMutation,
  useSetWakeMeMutation,
  useStartShiftNowMutation,
} from '@/store/api/bottleApi'

// Gatherings (v3, migration 068). For now one kind: the Quiet Shift. Shifts
// start every :00 and :30 UTC; a member can also start one now, which wakes
// members who asked to be told.

const KEEPER_ON = process.env.NEXT_PUBLIC_KEEPER === 'on'
const LENGTHS = [
  { value: '25', label: '25 min' },
  { value: '50', label: '50 min' },
] as const

const ERRORS: Record<string, string> = {
  room_full: 'That room just filled up. Try the next one.',
  room_closed: 'That room has already settled in.',
  rate_limited: 'You opened one recently. Join one that’s already waiting, or try again later.',
  account_suspended: 'Your account is suspended for breaking our guidelines.',
}
function errorText(e: unknown) {
  if (!e) return null
  const msg = (e as { error?: string }).error ?? ''
  const key = Object.keys(ERRORS).find((k) => msg.includes(k))
  return key ? ERRORS[key] : 'Something went wrong. Please try again.'
}

export default function GatheringsPage() {
  const router = useRouter()
  useEffect(() => {
    if (!KEEPER_ON) router.replace('/sea')
  }, [router])

  const { data, error, isLoading, refetch } = useGetGatheringsQuery(undefined, {
    skip: !KEEPER_ON,
    // Rooms open and fill over the hour; a slow look keeps the list honest.
    // eslint-disable-next-line no-restricted-syntax -- polls a Supabase RPC (queryFn), not a Vercel /api route
    pollingInterval: 60_000,
    skipPollingIfUnfocused: true,
  })
  const now = useServerClock(data?.server_now)
  const [length, setLength] = useState<'25' | '50'>('25')
  const [joinNext, joinNextState] = useJoinNextShiftMutation()
  const [joinRoom, joinRoomState] = useJoinRoomMutation()
  const [startNow, startNowState] = useStartShiftNowMutation()
  const [findTable, findState] = useFindTableMutation()
  const [setWake] = useSetWakeMeMutation()
  const { data: watch } = useGetNightWatchQuery(undefined, {
    skip: !KEEPER_ON || !data,
    // The card appears at 23:00 your time and goes at 04:00.
    // eslint-disable-next-line no-restricted-syntax -- polls a Supabase RPC (queryFn), not a Vercel /api route
    pollingInterval: 300_000,
    skipPollingIfUnfocused: true,
  })
  const [joinWatch, joinWatchState] = useJoinNightWatchMutation()
  const { data: quiz } = useGetQuizQuery(undefined, {
    skip: !KEEPER_ON || !data,
    // Doors open ten minutes before 20:00 and 21:00 your time.
    // eslint-disable-next-line no-restricted-syntax -- polls a Supabase RPC (queryFn), not a Vercel /api route
    pollingInterval: 60_000,
    skipPollingIfUnfocused: true,
  })
  const [joinQuiz, joinQuizState] = useJoinQuizMutation()
  const [wakeNote, setWakeNote] = useState<string | null>(null)

  const locked = !!error && ((error as { error?: string }).error ?? '').includes('members_only')
  const busy = joinNextState.isLoading || joinRoomState.isLoading || startNowState.isLoading || findState.isLoading
  const actionError = errorText(joinNextState.error ?? joinRoomState.error ?? startNowState.error)
  const tableError = errorText(findState.error)
  const go = (p: Promise<{ data?: string; error?: unknown }>) =>
    p.then((r) => r.data && router.push(`/gatherings/${r.data}`))

  async function toggleWake(on: boolean) {
    setWakeNote(null)
    if (on) {
      const state = (await getPushState()) === 'on' ? 'on' : await enablePush()
      if (state !== 'on') {
        setWakeNote(
          state === 'install'
            ? 'On iPhone, add glassbottles to your Home Screen first, then turn this on.'
            : 'Notifications are off for this site in your browser, so we can’t wake you.',
        )
        return
      }
    }
    await setWake(on)
  }

  const nextStart = data ? new Date(data.next_shift).getTime() : 0
  const nextLabel = data
    ? nextStart <= now
      ? `Started ${mmss(now - nextStart)} ago — you can still join`
      : `Starts at ${clockTime(data.next_shift)}, in ${mmss(nextStart - now)}`
    : ''

  return (
    <div className="mt-14 flex h-[calc(100%-3.5rem)] flex-col overflow-y-auto px-5 pt-2 pb-28">
      <PageTitle title="Gather" />
      <div className="mx-auto w-full max-w-md space-y-5">
        {isLoading && <div className="h-56 rounded-3xl skeleton" />}

        {error && !locked && (
          <div className="space-y-3" role="alert">
            <p className="font-ui text-sm text-sand/60">Couldn&rsquo;t reach the gatherings. Check your connection.</p>
            <Button variant="glass" size="sm" onClick={() => refetch()}>Try again</Button>
          </div>
        )}

        {locked && (
          <div className="rounded-3xl glass-tint p-5 space-y-3">
            <p className="font-display text-lg text-sand">Company, without the small talk</p>
            <p className="font-ui text-sm leading-relaxed text-sand/60">
              Members gather in small, quiet rooms: work side by side in a Quiet Shift, leave whenever you
              like, and keep in touch with the people you&rsquo;d like to see again.
            </p>
            <KeeperPlans />
          </div>
        )}

        {data?.current && (
          <Link
            href={`/gatherings/${data.current}`}
            className="press block rounded-3xl bg-seafoam/15 p-4 font-ui text-sm text-sand outline-none ring-1 ring-seafoam/40 focus-visible:ring-2"
          >
            {data.current_kind === 'deep_water' ? 'You have a seat at a Deep Water table.'
              : data.current_kind === 'chain_story' ? 'You have a seat at a Chain Story table.'
              : data.current_kind === 'sand_drawing' ? 'You have a spot at a Sand Drawing table.'
              : data.current_kind === 'tidy_tide' ? 'You’re in a Tidy Tide.'
              : data.current_kind === 'night_watch' ? 'You’re keeping Night Watch.'
              : data.current_kind === 'blackout_tide' ? 'You have a seat at a Blackout Tide.'
              : data.current_kind === 'sea_shanty' ? 'You have an instrument at a Sea Shanty.'
              : data.current_kind === 'constellation' ? 'You have a place at Constellation Night.'
              : data.current_kind === 'quiz' ? 'You have a seat at Quiz Against the Sea.'
              : 'You have a desk in a Quiet Shift.'}{' '}
            <span className="text-seafoam">Go back to it</span>
          </Link>
        )}

        {data && watch?.open && (
          <section className="rounded-3xl bg-[#0d1726] p-5 space-y-3 ring-1 ring-amber-200/15" aria-labelledby="nw-title">
            <div className="space-y-1">
              <h2 id="nw-title" className="font-display text-xl text-sand">Night Watch</h2>
              <p className="font-ui text-sm leading-relaxed text-sand/60">
                Up late? Sit by the lantern with others who are awake. Say as little as you like. Open until 4 am your time.
              </p>
            </div>
            {watch.here > 0 && <p className="font-ui text-sm text-amber-200/80" aria-live="polite">{watch.here === 1 ? 'One person is keeping watch.' : `${watch.here} people are keeping watch.`}</p>}
            <Button className="w-full" variant="glass" disabled={busy || joinWatchState.isLoading} onClick={() => go(joinWatch())}>
              Sit by the lantern
            </Button>
          </section>
        )}
        {data && <OnDeck myRoom={data.current ?? null} />}
        {data && (
          <Noticeboard
            now={now}
            current={data.current ? { id: data.current, kind: (data.current_kind ?? 'quiet_shift') as RoomKind } : null}
          />
        )}

        {data && (
          <section className="rounded-3xl glass-tint p-5 space-y-4" aria-labelledby="qs-title">
            <div className="space-y-1">
              <h2 id="qs-title" className="font-display text-xl text-sand">Quiet Shift</h2>
              <p className="font-ui text-sm leading-relaxed text-sand/60">
                Work side by side, no talking. Set a goal only you can see; your lantern lights when you finish it.
              </p>
            </div>
            <Tabs id="qs-length" tabs={LENGTHS} value={length} onChange={setLength} />
            <p className="font-ui text-sm text-sand/80" aria-live="polite">{nextLabel}</p>
            <div className="flex flex-col gap-2 sm:flex-row">
              <Button className="flex-1" disabled={busy} onClick={() => go(joinNext(Number(length) as 25 | 50))}>
                Take a desk
              </Button>
              <Button variant="glass" className="flex-1" disabled={busy} onClick={() => go(startNow(Number(length) as 25 | 50))}>
                Start one now
              </Button>
            </div>
            {actionError && <p role="alert" className="font-ui text-sm text-coral">{actionError}</p>}
          </section>
        )}

        {data && (
          <section className="space-y-3" aria-labelledby="gtd-title">
            <h2 id="gtd-title" className="font-ui text-xs font-medium text-sand/60">Get things done</h2>
            <div className="rounded-3xl bg-white/[0.04] p-5 space-y-3">
              <div className="space-y-1">
                <h3 className="font-display text-xl text-sand">Tidy Tide</h3>
                <p className="font-ui text-sm leading-relaxed text-sand/60">
                  Fifteen minutes of small chores, side by side. Your list stays private; others only see the kind of chore.
                </p>
              </div>
              {!!data.waiting.tidy_tide && <p className="font-ui text-sm text-seafoam" aria-live="polite">Someone is tidying and would like company.</p>}
              <Button className="w-full" variant="glass" disabled={busy} onClick={() => go(findTable('tidy_tide'))}>
                Start or join a Tidy Tide
              </Button>
            </div>
            <div className="grid grid-cols-2 gap-2">
              <Link href="/untangle" className="press rounded-2xl bg-white/[0.04] p-4 font-ui text-sm text-sand outline-none hover:bg-white/[0.07] focus-visible:ring-2 focus-visible:ring-seafoam/60">
                Untangle a task
                <span className="mt-1 block text-xs text-sand/50">Big task, tiny steps</span>
              </Link>
              <Link href="/routines" className="press rounded-2xl bg-white/[0.04] p-4 font-ui text-sm text-sand outline-none hover:bg-white/[0.07] focus-visible:ring-2 focus-visible:ring-seafoam/60">
                Routines
                <span className="mt-1 block text-xs text-sand/50">Small anchors for the day</span>
              </Link>
            </div>
          </section>
        )}

        {data && (
          <section className="rounded-3xl bg-white/[0.04] p-5 space-y-3" aria-labelledby="dw-title">
            <div className="space-y-1">
              <h2 id="dw-title" className="font-display text-xl text-sand">Deep Water</h2>
              <p className="font-ui text-sm leading-relaxed text-sand/60">
                One other person, fifteen minutes, one card at a time. Choose how deep to go; answer in a few lines or pass.
              </p>
            </div>
            {!!data.waiting.deep_water && (
              <p className="font-ui text-sm text-seafoam" aria-live="polite">Someone is waiting for a partner.</p>
            )}
            <Button className="w-full" variant="glass" disabled={busy} onClick={() => go(findTable('deep_water'))}>
              Find a partner
            </Button>
            {tableError && <p role="alert" className="font-ui text-sm text-coral">{tableError}</p>}
          </section>
        )}

        {data && (
          <section className="rounded-3xl bg-white/[0.04] p-5 space-y-3" aria-labelledby="cs-title">
            <div className="space-y-1">
              <h2 id="cs-title" className="font-display text-xl text-sand">Chain Story</h2>
              <p className="font-ui text-sm leading-relaxed text-sand/60">
                Three to five people, one line each, a minute a turn, six rounds. The story ends up in everyone&rsquo;s Cabin.
              </p>
            </div>
            {!!data.waiting.chain_story && (
              <p className="font-ui text-sm text-seafoam" aria-live="polite">A table is waiting for writers.</p>
            )}
            <Button className="w-full" variant="glass" disabled={busy} onClick={() => go(findTable('chain_story'))}>
              Join a story table
            </Button>
          </section>
        )}

        {data && (
          <section className="rounded-3xl bg-white/[0.04] p-5 space-y-3" aria-labelledby="sd-title">
            <div className="space-y-1">
              <h2 id="sd-title" className="font-display text-xl text-sand">Sand Drawing</h2>
              <p className="font-ui text-sm leading-relaxed text-sand/60">
                Two to four people, one patch of sand, ten minutes. No words needed. The drawing is kept in everyone&rsquo;s Cabin.
              </p>
            </div>
            {!!data.waiting.sand_drawing && (
              <p className="font-ui text-sm text-seafoam" aria-live="polite">Someone is waiting with a stick in the sand.</p>
            )}
            <Button className="w-full" variant="glass" disabled={busy} onClick={() => go(findTable('sand_drawing'))}>
              Join a drawing table
            </Button>
          </section>
        )}

        {data && (
          <section className="space-y-3" aria-labelledby="play-title">
            <h2 id="play-title" className="font-ui text-xs font-medium text-sand/60">Play together</h2>
            {quiz && (
              <div className="rounded-3xl bg-white/[0.04] p-5 space-y-3">
                <div className="space-y-1">
                  <h3 className="font-display text-xl text-sand">Quiz Against the Sea</h3>
                  <p className="font-ui text-sm leading-relaxed text-sand/60">
                    Every evening at 8 and 9, your time. Up to six of you, ten questions, thirty seconds each. The sea scores seven; beat it together.
                  </p>
                </div>
                <p className="font-ui text-sm text-sand/80" aria-live="polite">
                  {quiz.open
                    ? `Doors are open for ${clockTime(quiz.next_slot)}${quiz.here ? ` · ${quiz.here === 1 ? 'one person' : `${quiz.here} people`} here` : ''}`
                    : `Next quiz at ${clockTime(quiz.next_slot)}. Doors open ten minutes before.`}
                </p>
                <Button className="w-full" variant="glass" disabled={!quiz.open || busy || joinQuizState.isLoading} onClick={() => go(joinQuiz())}>
                  Take a seat
                </Button>
              </div>
            )}
            <Link href="/echoes" className="press block rounded-3xl bg-white/[0.04] p-5 outline-none hover:bg-white/[0.07] focus-visible:ring-2 focus-visible:ring-seafoam/60">
              <span className="block font-display text-xl text-sand">Echoes</span>
              <span className="mt-1 block font-ui text-sm leading-relaxed text-sand/60">
                A slow game of telephone in pictures: draw what you&rsquo;re handed, or describe a drawing in one line. A day for each turn.
              </span>
            </Link>
            {([
              ['blackout_tide', 'Blackout Tide', 'Two to six people, one old page, ten minutes. Keep the words you like; the rest goes dark.', 'Join a Blackout Tide', 'Someone has a page open.'],
              ['sea_shanty', 'Sea Shanty', 'Up to four people, five sea instruments, one loop. Every note is in the same key, so nothing clashes.', 'Join a Sea Shanty', 'Someone is tapping out a rhythm.'],
              ['constellation', 'Constellation Night', 'Three to five people, one sky. Join stars into a shape and name it with a line of myth.', 'Join Constellation Night', 'Someone is looking at the stars.'],
            ] as const).map(([kind, title, blurb, cta, waiting]) => (
              <div key={kind} className="rounded-3xl bg-white/[0.04] p-5 space-y-3">
                <div className="space-y-1">
                  <h3 className="font-display text-xl text-sand">{title}</h3>
                  <p className="font-ui text-sm leading-relaxed text-sand/60">{blurb}</p>
                </div>
                {!!data.waiting[kind] && <p className="font-ui text-sm text-seafoam" aria-live="polite">{waiting}</p>}
                <Button className="w-full" variant="glass" disabled={busy} onClick={() => go(findTable(kind))}>{cta}</Button>
              </div>
            ))}
          </section>
        )}

        {data && (
          <section className="space-y-3" aria-labelledby="meet-title">
            <h2 id="meet-title" className="font-ui text-xs font-medium text-sand/60">Meet someone new</h2>
            <div className="grid grid-cols-2 gap-2">
              <Link href="/cabin/wander" className="press rounded-2xl bg-white/[0.04] p-4 font-ui text-sm text-sand outline-none hover:bg-white/[0.07] focus-visible:ring-2 focus-visible:ring-seafoam/60">
                Wander the Cabins
                <span className="mt-1 block text-xs text-sand/50">Look around an open Cabin, leave a pebble</span>
              </Link>
              <Link href="/letters/strangers" className="press rounded-2xl bg-white/[0.04] p-4 font-ui text-sm text-sand outline-none hover:bg-white/[0.07] focus-visible:ring-2 focus-visible:ring-seafoam/60">
                Strangers at Sea
                <span className="mt-1 block text-xs text-sand/50">A pen pal for two weeks</span>
              </Link>
            </div>
          </section>
        )}

        {data && data.rooms.length > 0 && (
          <section className="space-y-2" aria-labelledby="open-title">
            <h2 id="open-title" className="font-ui text-xs font-medium text-sand/60">Rooms you can walk into</h2>
            <ul className="space-y-2">
              {data.rooms.map((r) => {
                const starts = new Date(r.starts_at).getTime()
                return (
                  <li key={r.id} data-room={r.id} className="flex items-center gap-3 rounded-2xl bg-white/[0.04] p-3">
                    <div className="min-w-0 flex-1 font-ui text-sm text-sand/80">
                      Quiet Shift · {r.length} min{r.started_by_member ? ' · just started by a member' : ''}
                      <span className="block text-xs text-sand/50">
                        {starts > now ? `starts in ${mmss(starts - now)}` : `started ${mmss(now - starts)} ago`} ·{' '}
                        {r.here === 1 ? 'one person here' : `${r.here} people here`}
                      </span>
                    </div>
                    <Button size="sm" variant="glass" disabled={busy || data.current === r.id} onClick={() => go(joinRoom(r.id))}>
                      {data.current === r.id ? 'Yours' : 'Join'}
                    </Button>
                  </li>
                )
              })}
            </ul>
          </section>
        )}

        {data && (
          <div className="space-y-1">
            <div className="flex items-center justify-between gap-4">
              <span className="font-ui text-sm text-sand/80">Wake me when someone starts one</span>
              <Switch checked={data.wake_me} onChange={(v) => void toggleWake(v)} label="Wake me when someone starts one" />
            </div>
            <p className="font-ui text-xs text-sand/45">At most one nudge every three hours.</p>
            {wakeNote && <p role="alert" className="font-ui text-xs text-coral">{wakeNote}</p>}
          </div>
        )}
      </div>
    </div>
  )
}
