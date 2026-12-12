'use client'

import { useEffect, useRef, useState } from 'react'
import { cn } from '@/lib/utils'
import { pageWords } from '@/lib/wave3'
import { useSaveBlackoutMutation, type Room } from '@/store/api/bottleApi'

// Blackout Tide (076): everyone gets the same old page. Tap the words you
// want to keep; when the tide goes out the rest is blacked out. A poem is
// only word positions, so there is nothing anyone can write. The gallery is
// shown at the end and kept in every Cabin.

const MAX = 60

/** A page with only some words showing: the blackout itself. */
export function BlackoutPage({ body, kept, label }: { body: string; kept: number[]; label: string }) {
  const keep = new Set(kept)
  const words = pageWords(body)
  return (
    <p className="rounded-2xl bg-[#efe3c8] p-4 font-display text-[15px] leading-loose text-[#3b3226]" aria-label={label}>
      <span className="sr-only">{words.filter((_, i) => keep.has(i)).join(' ')}</span>
      <span aria-hidden="true">
        {words.map((w, i) => (
          <span key={i}>
            <span className={keep.has(i) ? 'font-medium' : 'rounded-sm bg-[#1b1712] text-transparent'}>{w}</span>{' '}
          </span>
        ))}
      </span>
    </p>
  )
}

export default function BlackoutRoom({ room, live }: { room: Room; live: boolean }) {
  const [save] = useSaveBlackoutMutation()
  const [kept, setKept] = useState<number[]>(room.my_words ?? [])
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null)
  useEffect(() => () => { if (timer.current) clearTimeout(timer.current) }, [])
  if (!room.page) return null
  const words = pageWords(room.page.body)

  function toggle(i: number) {
    const next = kept.includes(i) ? kept.filter((k) => k !== i) : kept.length < MAX ? [...kept, i].sort((a, b) => a - b) : kept
    setKept(next)
    if (timer.current) clearTimeout(timer.current)
    timer.current = setTimeout(() => void save({ room: room.id, words: next }), 500)
  }

  if (!live) {
    const gallery = room.gallery ?? []
    return (
      <div className="space-y-4">
        <p className="font-ui text-xs text-sand/50">{room.page.source}, {room.page.author}</p>
        {gallery.length === 0 && <p className="font-ui text-sm text-sand/60">The tide went out with no words kept.</p>}
        {gallery.map((g) => (
          <figure key={g.alias} className="space-y-1">
            <BlackoutPage body={room.page!.body} kept={g.words} label={`${g.mine ? 'Your' : `${g.alias}’s`} poem`} />
            <figcaption className="font-ui text-xs text-sand/50">{g.mine ? 'Yours' : g.alias}</figcaption>
          </figure>
        ))}
      </div>
    )
  }

  return (
    <div className="space-y-3">
      <p className="font-ui text-sm text-sand/60">
        Tap the words you want to keep. Everything else goes dark when the tide is out. Up to {MAX} words.
      </p>
      <div className="rounded-2xl bg-[#efe3c8] p-4 font-display text-[15px] leading-loose text-[#3b3226]" role="group" aria-label="The page">
        {words.map((w, i) => {
          const on = kept.includes(i)
          return (
            <span key={i}>
              <button
                type="button"
                aria-pressed={on}
                onClick={() => toggle(i)}
                className={cn('rounded-sm px-0.5 outline-none focus-visible:ring-2 focus-visible:ring-[#3b3226]/50',
                  on ? 'bg-[#3b3226] text-[#efe3c8]' : 'hover:bg-[#3b3226]/10')}
              >
                {w}
              </button>{' '}
            </span>
          )
        })}
      </div>
      <p className="font-ui text-xs text-sand/50">{room.page.source}, {room.page.author} · {kept.length} kept</p>
      {kept.length > 0 && (
        <section aria-label="Your poem so far" className="rounded-2xl bg-white/[0.04] p-4">
          <p className="font-display text-base leading-relaxed text-sand/90">{kept.map((i) => words[i]).join(' ')}</p>
        </section>
      )}
    </div>
  )
}
