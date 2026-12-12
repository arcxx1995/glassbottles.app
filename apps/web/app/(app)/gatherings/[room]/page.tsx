'use client'

import { useEffect, useRef, useState } from 'react'
import Link from 'next/link'
import { useParams, useRouter } from 'next/navigation'
import { PageTitle } from '@/components/layout/AppShell'
import { Button } from '@/components/ui/Button'
import Desk from '@/components/gatherings/Desk'
import KeepInTouch from '@/components/gatherings/KeepInTouch'
import WaitingTable from '@/components/gatherings/WaitingTable'
import DeepWaterRoom from '@/components/gatherings/DeepWaterRoom'
import ChainStoryRoom from '@/components/gatherings/ChainStoryRoom'
import SandDrawingRoom from '@/components/gatherings/SandDrawingRoom'
import TidyTideRoom from '@/components/gatherings/TidyTideRoom'
import NightWatchRoom from '@/components/gatherings/NightWatchRoom'
import BlackoutRoom from '@/components/gatherings/BlackoutRoom'
import ShantyRoom from '@/components/gatherings/ShantyRoom'
import ConstellationRoom from '@/components/gatherings/ConstellationRoom'
import QuizRoom from '@/components/gatherings/QuizRoom'
import { mmss, useServerClock } from '@/components/gatherings/useServerClock'
import { useRoomChannel } from '@/components/gatherings/useRoomChannel'
import {
  useFindTableMutation,
  useGetRoomQuery,
  useLeaveRoomMutation,
  useSetShiftGoalMutation,
  useTickShiftGoalMutation,
} from '@/store/api/bottleApi'

// A gathering room. Quiet Shift (068): before, a countdown and your goal;
// during, the desks, your lantern, the time left. Tables (070) first wait for
// company, then run their own activity (Deep Water). After any of them: Keep
// in touch with the people who stayed. Realtime hints refresh it; a slow
// focused poll backs that up.

const TITLE: Record<string, string> = {
  quiet_shift: 'Quiet Shift', deep_water: 'Deep Water', chain_story: 'Chain Story', sand_drawing: 'Sand Drawing',
  tidy_tide: 'Tidy Tide', night_watch: 'Night Watch', blackout_tide: 'Blackout Tide', sea_shanty: 'Sea Shanty',
  constellation: 'Constellations', quiz: 'Quiz',
}

export default function RoomPage() {
  const { room } = useParams<{ room: string }>()
  const router = useRouter()
  const { data, error, refetch } = useGetRoomQuery(room, {
    // eslint-disable-next-line no-restricted-syntax -- polls a Supabase RPC (queryFn), not a Vercel /api route
    pollingInterval: 30_000,
    skipPollingIfUnfocused: true,
  })
  useRoomChannel(data ? room : undefined)
  const now = useServerClock(data?.server_now)

  const starts = data?.starts_at ? new Date(data.starts_at).getTime() : Infinity
  const ends = data?.ends_at ? new Date(data.ends_at).getTime() : Infinity
  const phase: 'waiting' | 'before' | 'during' | 'after' =
    !data ? 'before' : !data.begun ? (data.closed ? 'after' : 'waiting') : now < starts ? 'before' : now < ends ? 'during' : 'after'

  // Re-read the room as it starts and ends (who's here, who can be kept).
  const seen = useRef(phase)
  useEffect(() => {
    if (seen.current !== phase) {
      seen.current = phase
      void refetch()
    }
  }, [phase, refetch])

  const [goal, setGoal] = useState('')
  useEffect(() => setGoal(data?.me.goal ?? ''), [data?.me.goal])
  const [saveGoal, goalState] = useSetShiftGoalMutation()
  const [tick, tickState] = useTickShiftGoalMutation()
  const [leave, leaveState] = useLeaveRoomMutation()
  const drift = () => leave(room).then(() => router.push('/gatherings'))
  const [findTable] = useFindTableMutation()

  const notMine = ((error as { error?: string } | undefined)?.error ?? '').includes('not_in_room')

  if (notMine) {
    return (
      <div className="mt-14 px-5 pt-6 text-center font-ui text-sm text-sand/60">
        <PageTitle title="Gather" />
        <p>This room isn&rsquo;t one you joined.</p>
        <Link href="/gatherings" className="mt-3 inline-block text-seafoam underline-offset-4 hover:underline">Back to Gather</Link>
      </div>
    )
  }

  const me = data?.me
  const isShift = data?.kind === 'quiet_shift'

  return (
    <div className="mt-14 flex h-[calc(100%-3.5rem)] flex-col overflow-y-auto px-5 pt-2 pb-28">
      <PageTitle title={data ? TITLE[data.kind] : 'Gather'} line={data ? `${data.length} minutes` : null} />
      <div className="mx-auto w-full max-w-md space-y-6">
        {!data && !error && <div className="h-64 rounded-3xl skeleton" />}
        {error && !notMine && (
          <div className="space-y-3" role="alert">
            <p className="font-ui text-sm text-sand/60">Couldn&rsquo;t open the room. Check your connection.</p>
            <Button variant="glass" size="sm" onClick={() => refetch()}>Try again</Button>
          </div>
        )}

        {data && phase === 'waiting' && <WaitingTable room={data} leaving={leaveState.isLoading} onLeave={drift} />}
        {data && !isShift && data.closed && <WaitingTable room={data} leaving={false} onLeave={drift} />}

        {data && me && !isShift && data.begun && (
          <>
            <p className="text-center font-display text-4xl tabular-nums text-sand" role="timer" aria-live="off">
              {phase === 'during' ? mmss(ends - now) : phase === 'before' ? mmss(starts - now) : 'Done'}
            </p>
            {data.kind === 'deep_water' && <DeepWaterRoom room={data} live={phase === 'during' && me.here} />}
            {data.kind === 'sand_drawing' && <SandDrawingRoom room={data} live={phase === 'during' && me.here} />}
            {data.kind === 'tidy_tide' && <TidyTideRoom room={data} live={phase === 'during' && me.here} />}
            {data.kind === 'night_watch' && <NightWatchRoom room={data} live={phase === 'during' && me.here} />}
            {data.kind === 'blackout_tide' && <BlackoutRoom room={data} live={phase === 'during' && me.here} />}
            {data.kind === 'sea_shanty' && <ShantyRoom room={data} live={phase === 'during' && me.here} />}
            {data.kind === 'constellation' && <ConstellationRoom room={data} live={phase === 'during' && me.here} />}
            {data.kind === 'quiz' && <QuizRoom room={data} now={now} live={phase === 'during' && me.here} onTurn={refetch} />}
            {data.kind === 'chain_story' && (
              <ChainStoryRoom room={data} now={now} live={phase === 'during' && me.here} onTurn={refetch} />
            )}
            {phase === 'during' && (
              <Button variant="ghost" className="w-full" disabled={leaveState.isLoading} onClick={drift}>
                Drift away
              </Button>
            )}
            {phase === 'after' && me.stayed && <KeepInTouch room={room} seats={data.seats} />}
            {phase === 'after' && data.kind === 'tidy_tide' && (
              <Button className="w-full" onClick={() => findTable('tidy_tide').then((r) => 'data' in r && r.data && router.push(`/gatherings/${r.data}`))}>
                One more fifteen
              </Button>
            )}
            {phase === 'after' && (
              <Link href="/gatherings" className="block text-center font-ui text-sm text-seafoam underline-offset-4 hover:underline">
                Back to Gather
              </Link>
            )}
          </>
        )}

        {data && me && isShift && (
          <>
            <p className="text-center font-display text-5xl tabular-nums text-sand" role="timer" aria-live="off">
              {phase === 'before' ? mmss(starts - now) : phase === 'during' ? mmss(ends - now) : 'Done'}
            </p>
            <p className="-mt-4 text-center font-ui text-sm text-sand/55">
              {phase === 'before' ? 'until the shift begins' : phase === 'during' ? 'left. No need to talk.' : 'The shift is over. Well kept.'}
            </p>

            {(phase !== 'after' || me.stayed) && (
              <div className="grid grid-cols-3 gap-2 rounded-3xl bg-[#2a1a10]/60 p-3 shadow-inner" aria-label="Desks in this room">
                {data.seats.map((s) => (
                  <Desk key={s.id} alias={s.alias} avatar={s.avatar} done={s.done} me={s.me} />
                ))}
              </div>
            )}

            {phase !== 'after' && me.here && (
              <section className="space-y-2">
                <label htmlFor="goal" className="font-ui text-xs font-medium text-sand/60">
                  Your goal for this shift (only you can see it)
                </label>
                <div className="flex gap-2">
                  <input
                    id="goal"
                    value={goal}
                    maxLength={140}
                    onChange={(e) => setGoal(e.target.value)}
                    onBlur={() => goal !== (me.goal ?? '') && saveGoal({ room, goal })}
                    onKeyDown={(e) => e.key === 'Enter' && (e.target as HTMLInputElement).blur()}
                    placeholder="Reply to two emails"
                    className="h-11 min-w-0 flex-1 rounded-full bg-white/[0.06] px-4 font-ui text-base text-sand placeholder:text-sand/35 outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60"
                  />
                  <Button
                    variant={me.done ? 'glass' : 'primary'}
                    disabled={phase === 'before' || tickState.isLoading}
                    onClick={() => tick({ room, done: !me.done })}
                    aria-pressed={me.done}
                  >
                    {me.done ? 'Lantern lit' : 'I did it'}
                  </Button>
                </div>
                {goalState.isError && <p role="alert" className="font-ui text-xs text-coral">Couldn&rsquo;t save that. Try again.</p>}
              </section>
            )}

            {phase !== 'after' && (
              <Button
                variant="ghost"
                className="w-full"
                disabled={leaveState.isLoading}
                onClick={drift}
              >
                Drift away
              </Button>
            )}

            {phase === 'after' && !me.stayed && (
              <p className="text-center font-ui text-sm text-sand/60">You drifted away from this one. That&rsquo;s fine.</p>
            )}

            {phase === 'after' && me.stayed && <KeepInTouch room={room} seats={data.seats} />}

            {phase === 'after' && (
              <Link href="/gatherings" className="block text-center font-ui text-sm text-seafoam underline-offset-4 hover:underline">
                Back to Gather
              </Link>
            )}
          </>
        )}
      </div>
    </div>
  )
}
