import { cn } from '@/lib/utils'
import AvatarBadge from '@/components/cabin/AvatarBadge'

/** One desk in a Quiet Shift: the member's creature behind a small desk and a
 *  lantern that lights when they tick their (private) goal. */
export default function Desk({ alias, avatar, done, me }: { alias: string; avatar: unknown; done: boolean; me?: boolean }) {
  return (
    <figure className={cn('flex flex-col items-center gap-1 rounded-2xl p-2', me && 'bg-white/[0.05]')}>
      <div className="relative">
        <AvatarBadge avatar={avatar} size={64} label={`${alias}’s avatar`} />
        <svg viewBox="0 0 24 34" className="absolute -right-3 bottom-0 h-8 w-6" aria-hidden="true">
          {done && <circle cx="12" cy="18" r="11" fill="#ffc46b" opacity=".28" />}
          <path d="M12 1 V6" stroke="#7d5a2b" strokeWidth="1.5" />
          <path d="M6 9 Q12 3 18 9Z" fill="#c9974f" />
          <rect x="6" y="9" width="12" height="16" rx="3" fill={done ? '#ffc46b' : '#2b2620'} stroke="#7d5a2b" strokeWidth="1.5" />
          {done && <ellipse cx="12" cy="17" rx="2" ry="3.5" fill="#fff" opacity=".85" />}
          <rect x="5" y="25" width="14" height="3" rx="1.5" fill="#c9974f" />
        </svg>
      </div>
      <div className="h-2 w-20 rounded-full bg-[#3f281a]" aria-hidden="true" />
      <figcaption className="max-w-[6.5rem] truncate text-center font-ui text-[11px] text-sand/70">
        {me ? 'You' : alias}
        <span className="sr-only">{done ? ', lantern lit' : ''}</span>
      </figcaption>
    </figure>
  )
}
