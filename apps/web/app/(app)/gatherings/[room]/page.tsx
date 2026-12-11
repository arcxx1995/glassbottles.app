'use client'

import { useEffect, useRef, useState } from 'react'
import Link from 'next/link'
import { useParams, useRouter } from 'next/navigation'
import { PageTitle } from '@/components/layout/AppShell'
import { Button } from '@/components/ui/Button'
import Desk from '@/components/gatherings/Desk'
import AvatarBadge from '@/components/cabin/AvatarBadge'
import { mmss, useServerClock } from '@/components/gatherings/useServerClock'
import { useRoomChannel } from '@/components/gatherings/useRoomChannel'
import {
  useGetRoomQuery,
  useKeepInTouchMutation,
  useLeaveRoomMutation,
  useSetShiftGoalMutation,
  useTickShiftGoalMutation,
} from '@/store/api/bottleApi'

// A Quiet Shift room (068). Before: a countdown and your goal. During: the
// desks, your lantern, the time left. After: Keep in touch with the people who
// stayed. Realtime hints refresh it; a slow focused poll backs that up.

export default function QuietShiftPage() {
  const { room } = useParams<{ room: string }>()
  const router = useRouter()
  const { data, error, refetch } = useGetRoomQuery(room, {
    // eslint-disable-next-line no-restricted-syntax -- polls a Supabase RPC (queryFn), not a Vercel /api route
    pollingInterval: 30_000,
    skipPollingIfUnfocused: true,
  })
  useRoomChannel(data ? room : undefined)
  const now = useServerClock(data?.server_now)

  const starts = data ? new Date(data.starts_at).getTime() : 0
  const ends = data ? new Date(data.ends_at).getTime() : 0
  const phase: 'before' | 'during' | 'after' = !data ? 'before' : now < starts ? 'before' : now < ends ? 'during' : 'after'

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
  const [keep, keepState] = useKeepInTouchMutation()

  const notMine = ((error as { error?: string } | undefined)?.error ?? '').includes('not_in_room')

  if (notMine) {
    return (
      <div className="mt-14 px-5 pt-6 text-center font-ui text-sm text-sand/60">
        <PageTitle title="Quiet Shift" />
        <p>This room isn&rsquo;t one you joined.</p>
        <Link href="/gatherings" className="mt-3 inline-block text-seafoam underline-offset-4 hover:underline">Back to Gather</Link>
      </div>
    )
  }

  const me = data?.me
  const others = data?.seats.filter((s) => !s.me) ?? []
  const keepable = others.filter((s) => s.can_keep || s.kept || s.crew)

  return (
    <div className="mt-14 flex h-[calc(100%-3.5rem)] flex-col overflow-y-auto px-5 pt-2 pb-28">
      <PageTitle title="Quiet Shift" line={data ? `${data.length} minutes` : null} />
      <div className="mx-auto w-full max-w-md space-y-6">
        {!data && !error && <div className="h-64 rounded-3xl skeleton" />}
        {error && !notMine && (
          <div className="space-y-3" role="alert">
            <p className="font-ui text-sm text-sand/60">Couldn&rsquo;t open the room. Check your connection.</p>
            <Button variant="glass" size="sm" onClick={() => refetch()}>Try again</Button>
          </div>
        )}

        {data && me && (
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
                onClick={() => leave(room).then(() => router.push('/gatherings'))}
              >
                Drift away
              </Button>
            )}

            {phase === 'after' && !me.stayed && (
              <p className="text-center font-ui text-sm text-sand/60">You drifted away from this one. That&rsquo;s fine.</p>
            )}

            {phase === 'after' && me.stayed && keepable.length > 0 && (
              <section className="space-y-3" aria-labelledby="keep-title">
                <h2 id="keep-title" className="font-display text-lg text-sand">Keep in touch?</h2>
                <p className="font-ui text-sm text-sand/55">
                  If they tap you too, you become crew. If not, nobody is told.
                </p>
                <ul className="space-y-2">
                  {keepable.map((s) => (
                    <li key={s.id} className="flex items-center gap-3 rounded-2xl bg-white/[0.04] p-3">
                      <AvatarBadge avatar={s.avatar} size={44} label={`${s.alias}’s avatar`} />
                      <span className="min-w-0 flex-1 truncate font-ui text-sm text-sand/85">{s.alias}</span>
                      {s.crew ? (
                        <span className="font-ui text-xs text-seafoam">Crew</span>
                      ) : s.kept ? (
                        <span className="font-ui text-xs text-sand/50">Waiting quietly</span>
                      ) : (
                        <Button size="sm" disabled={keepState.isLoading} onClick={() => keep({ room, member: s.id })}>
                          Keep in touch
                        </Button>
                      )}
                    </li>
                  ))}
                </ul>
              </section>
            )}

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
