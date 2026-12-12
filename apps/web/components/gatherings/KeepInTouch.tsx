'use client'

import AvatarBadge from '@/components/cabin/AvatarBadge'
import { Button } from '@/components/ui/Button'
import { useKeepInTouchMutation, type RoomSeat } from '@/store/api/bottleApi'

/** After a gathering: tap the people you'd like to see again. Mutual taps
 *  make crew; a one-sided tap is never shown to anyone (068). */
export default function KeepInTouch({ room, seats }: { room: string; seats: RoomSeat[] }) {
  const [keep, keepState] = useKeepInTouchMutation()
  const keepable = seats.filter((s) => !s.me && (s.can_keep || s.kept || s.crew))
  if (keepable.length === 0) return null
  return (
    <section className="space-y-3" aria-labelledby="keep-title">
      <h2 id="keep-title" className="font-display text-lg text-sand">Keep in touch?</h2>
      <p className="font-ui text-sm text-sand/55">If they tap you too, you become crew. If not, nobody is told.</p>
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
  )
}
