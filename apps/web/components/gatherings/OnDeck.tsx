'use client'

import { useState } from 'react'
import { useRouter } from 'next/navigation'
import AvatarBadge from '@/components/cabin/AvatarBadge'
import { BatteryBadge } from '@/components/cabin/Battery'
import { WeatherBadge } from '@/components/cabin/Barometer'
import { Button } from '@/components/ui/Button'
import {
  useGetDeckQuery,
  useInviteCrewMutation,
  useJoinRoomMutation,
  useJoinTableMutation,
  useWaveToMutation,
  type DeckMate,
} from '@/store/api/bottleApi'

// The Deck (075): crew seen in the last two minutes, their weather and what
// they're doing. Wave, walk into their room, or ask them into yours.

export const ACTIVITY_NAME: Record<string, string> = {
  quiet_shift: 'Quiet Shift', deep_water: 'Deep Water', chain_story: 'Chain Story',
  sand_drawing: 'Sand Drawing', tidy_tide: 'Tidy Tide', night_watch: 'Night Watch', blackout_tide: 'Blackout Tide',
  sea_shanty: 'Sea Shanty', constellation: 'Constellation Night', quiz: 'Quiz',
}

export default function OnDeck({ myRoom }: { myRoom: string | null }) {
  const router = useRouter()
  const { data } = useGetDeckQuery(undefined, {
    // Crew come and go; a slow look while the tab is in front.
    // eslint-disable-next-line no-restricted-syntax -- polls a Supabase RPC (queryFn), not a Vercel /api route
    pollingInterval: 60_000,
    skipPollingIfUnfocused: true,
  })
  const [wave] = useWaveToMutation()
  const [invite] = useInviteCrewMutation()
  const [joinRoom] = useJoinRoomMutation()
  const [joinTable] = useJoinTableMutation()
  const [said, setSaid] = useState<Record<string, string>>({})
  const note = (id: string, text: string) => setSaid((s) => ({ ...s, [id]: text }))

  if (!data) return null
  const online = data.crew.filter((m) => m.online)

  async function walkIn(m: DeckMate) {
    if (!m.activity) return
    const r = m.activity.kind === 'quiet_shift' ? await joinRoom(m.activity.room) : await joinTable(m.activity.room)
    if ('data' in r && r.data) router.push(`/gatherings/${r.data}`)
    else note(m.id, 'That room has filled or settled in.')
  }

  return (
    <section className="rounded-3xl bg-white/[0.04] p-5 space-y-3" aria-labelledby="deck-title">
      <div className="flex items-baseline justify-between gap-3">
        <h2 id="deck-title" className="font-display text-xl text-sand">On deck</h2>
        {!data.visible && <span className="font-ui text-xs text-sand/45">You&rsquo;re below deck</span>}
      </div>
      {data.crew.length === 0 ? (
        <p className="font-ui text-sm leading-relaxed text-sand/60">
          Your crew will show here when they&rsquo;re around. Crew come from gatherings: keep in touch with someone after one.
        </p>
      ) : online.length === 0 ? (
        <p className="font-ui text-sm leading-relaxed text-sand/60">No one from your crew is on deck right now.</p>
      ) : (
        <ul className="space-y-2">
          {online.map((m) => (
            <li key={m.id} className="flex items-center gap-3 rounded-2xl bg-white/[0.04] p-3" data-deck={m.alias}>
              <AvatarBadge avatar={m.avatar} size={40} label={`${m.alias}’s avatar`} />
              <div className="min-w-0 flex-1">
                <p className="truncate font-ui text-sm text-sand/90">{m.alias}</p>
                <div className="flex flex-wrap items-center gap-x-2 font-ui text-xs text-sand/50">
                  <BatteryBadge level={m.battery} />
                  <WeatherBadge weather={m.weather} />
                  {m.activity && <span>In a {ACTIVITY_NAME[m.activity.kind]}</span>}
                </div>
                {said[m.id] && <p className="font-ui text-xs text-seafoam" aria-live="polite">{said[m.id]}</p>}
              </div>
              <div className="flex shrink-0 flex-col gap-1.5">
                {m.activity?.joinable && m.activity.room !== myRoom ? (
                  <Button size="sm" onClick={() => void walkIn(m)}>Join</Button>
                ) : myRoom && !m.activity && m.battery !== 'low' ? (
                  <Button size="sm" variant="glass" onClick={() => void invite(m.id).then((r) =>
                    note(m.id, 'data' in r && r.data ? 'Asked them to join you.' : 'They were asked a moment ago.'))}>
                    Ask to join
                  </Button>
                ) : null}
                {m.battery !== 'low' && (
                  <Button size="sm" variant="ghost" onClick={() => void wave(m.id).then((r) =>
                    note(m.id, 'data' in r && r.data ? 'You waved.' : 'You waved a moment ago.'))}>
                    Wave
                  </Button>
                )}
              </div>
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}
