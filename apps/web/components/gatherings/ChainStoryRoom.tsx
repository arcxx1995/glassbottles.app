'use client'

import { useEffect, useRef, useState } from 'react'
import { Button } from '@/components/ui/Button'
import CrisisSupport from '@/components/bottle/CrisisSupport'
import { mmss } from './useServerClock'
import { HELD_COPY, checkMessage, type CheckResult } from '@/lib/messageCheck'
import { usePostStoryLineMutation, type Room } from '@/store/api/bottleApi'

// Chain Story (071): one line each, a minute a turn, six rounds, from an
// opening line. A missed turn passes. Lines are screened before the others
// see them; the finished story goes to every Cabin that stayed.

const MAX = 140
const LINE_HELD: Record<string, string> = {
  ...HELD_COPY,
  contact: 'Stories stay anonymous: no contact details, handles or links.',
  review: 'It couldn’t be checked in time. The turn passed.',
}

export default function ChainStoryRoom({ room, now, live, onTurn }: { room: Room; now: number; live: boolean; onTurn: () => void }) {
  const [post, postState] = usePostStoryLineMutation()
  const [text, setText] = useState('')
  const [check, setCheck] = useState<CheckResult | null>(null)
  const [checking, setChecking] = useState(false)

  const starts = room.starts_at ? new Date(room.starts_at).getTime() : now
  const total = room.turns ?? 0
  const turn = Math.min(Math.floor((now - starts) / 60_000), Math.max(total - 1, 0))
  const turnLeft = starts + (turn + 1) * 60_000 - now

  // A new turn means a new writer: read the room again.
  const lastTurn = useRef(turn)
  useEffect(() => {
    if (lastTurn.current !== turn) {
      lastTurn.current = turn
      setText('')
      setCheck(null)
      onTurn()
    }
  }, [turn, onTurn])

  const mineNow = live && room.writer === room.me.id && room.turn === turn && !room.wrote_this_turn
  const writer = room.seats.find((s) => s.id === room.writer)
  const round = Math.floor(turn / Math.max(room.seats.length, 1)) + 1

  async function send() {
    const body = text.trim()
    if (!body) return
    setChecking(true)
    const r = await checkMessage(body)
    setChecking(false)
    setCheck(r)
    if (r.verdict !== 'ok') return
    const res = await post({ room: room.id, body })
    if (!('error' in res)) setText('')
  }

  return (
    <div className="space-y-5">
      <article className="space-y-3 rounded-3xl bg-[#efe3c8] p-5 text-[#3b3226] shadow-inner" aria-label="The story so far">
        <p className="font-display text-lg italic leading-snug">{room.prompt}</p>
        {(room.lines ?? []).map((l) => (
          <p key={l.turn} className="font-display text-[17px] leading-snug">
            {l.body}{' '}
            <span className="font-ui text-[11px] text-[#3b3226]/55">— {l.mine ? 'you' : l.alias}</span>
            {l.mine && l.state === 'pending' && <span className="block font-ui text-[11px] text-[#3b3226]/55">Being read by the screen</span>}
            {l.mine && l.state === 'held' && (
              l.reason === 'crisis'
                ? <span className="mt-2 block"><CrisisSupport lead="Your line wasn’t added." /></span>
                : <span className="block font-ui text-[11px] text-coral">Not added. {LINE_HELD[l.reason ?? ''] ?? LINE_HELD.review}</span>
            )}
          </p>
        ))}
      </article>

      {live && (
        <p className="text-center font-ui text-sm text-sand/60" role="status">
          Round {Math.min(round, 6)} of 6 · {mineNow ? 'your line' : room.writer === room.me.id ? 'your line is in' : `${writer?.alias ?? 'someone'} is writing`} · {mmss(turnLeft)}
        </p>
      )}

      {mineNow && (
        <section className="space-y-2 rounded-3xl glass-tint p-4" aria-label="Add the next line">
          <label htmlFor="line" className="sr-only">Your line</label>
          <div className="flex gap-2">
            <input
              id="line"
              value={text}
              maxLength={MAX}
              autoFocus
              onChange={(e) => { setText(e.target.value); setCheck(null) }}
              onKeyDown={(e) => e.key === 'Enter' && void send()}
              placeholder="And then…"
              className="h-11 min-w-0 flex-1 rounded-full bg-white/[0.06] px-4 font-ui text-base text-sand placeholder:text-sand/35 outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60"
            />
            <Button className="shrink-0" disabled={!text.trim() || checking || postState.isLoading} onClick={send}>
              {checking ? 'Checking…' : 'Add'}
            </Button>
          </div>
          <p className="text-right font-ui text-[11px] text-sand/40">{text.length}/{MAX}</p>
          {check?.verdict === 'held' && <p role="alert" className="font-ui text-xs text-coral">This can&rsquo;t be added. {LINE_HELD[check.reason ?? ''] ?? LINE_HELD.review}</p>}
          {check?.verdict === 'crisis' && <CrisisSupport lead="This line won’t be added." />}
          {check?.verdict === 'unknown' && <p role="alert" className="font-ui text-xs text-coral">The screen didn&rsquo;t answer. Try again.</p>}
        </section>
      )}
    </div>
  )
}
