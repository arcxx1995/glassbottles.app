'use client'

import AvatarBadge from '@/components/cabin/AvatarBadge'
import { Button } from '@/components/ui/Button'
import { useBeginTableMutation, type Room } from '@/store/api/bottleApi'

/** A table waiting for company (070): who's here, Begin once there are
 *  enough, and the 15-minute window. Members who asked were woken. */
export default function WaitingTable({ room, onLeave, leaving }: { room: Room; onLeave: () => void; leaving: boolean }) {
  const [begin, beginState] = useBeginTableMutation()
  const here = room.seats.length
  if (room.closed) {
    return (
      <p className="text-center font-ui text-sm text-sand/60">
        Nobody else sat down this time. That&rsquo;s alright; try again later.
      </p>
    )
  }
  return (
    <div className="space-y-5 text-center">
      <p className="font-display text-xl text-sand">
        {room.cap === 2 ? 'Waiting for someone to sit across from you…' : 'Waiting for company…'}
      </p>
      <ul className="flex flex-wrap justify-center gap-3" aria-label="At this table">
        {room.seats.map((s) => (
          <li key={s.id} className="flex flex-col items-center gap-1">
            <AvatarBadge avatar={s.avatar} size={56} label={`${s.alias}’s avatar`} />
            <span className="font-ui text-[11px] text-sand/60">{s.me ? 'You' : s.alias}</span>
          </li>
        ))}
        {Array.from({ length: Math.max(0, room.cap - here) }, (_, i) => (
          <li key={i} className="h-14 w-14 rounded-full border border-dashed border-white/15" aria-hidden="true" />
        ))}
      </ul>
      <p className="font-ui text-xs text-sand/50">
        Members who asked to be woken have been told. The table closes after 15 minutes if nobody comes.
      </p>
      {room.cap > room.min && (
        <Button className="w-full" disabled={here < room.min || beginState.isLoading} onClick={() => begin(room.id)}>
          {here < room.min ? `Begin (needs ${room.min})` : 'Begin'}
        </Button>
      )}
      <Button variant="ghost" className="w-full" disabled={leaving} onClick={onLeave}>
        Drift away
      </Button>
    </div>
  )
}
