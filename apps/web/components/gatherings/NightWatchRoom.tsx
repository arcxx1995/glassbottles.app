'use client'

import { useState } from 'react'
import { Lamp } from 'lucide-react'
import { Button } from '@/components/ui/Button'
import CrisisSupport, { HelplineStrip } from '@/components/bottle/CrisisSupport'
import AvatarBadge from '@/components/cabin/AvatarBadge'
import { HELD_COPY, checkMessage, type CheckResult } from '@/lib/messageCheck'
import { WATCH_PRESETS } from '@/lib/wave3'
import { usePostWatchLineMutation, type Room, type WatchLine } from '@/store/api/bottleApi'

// Night Watch (076): 23:00–04:00 your time. Sit by the lantern with others who
// are up. Say a preset line whenever you like, or one short line of your own,
// screened before anyone sees it. Helplines are always on screen.

const MAX = 80
const HELD: Record<string, string> = { ...HELD_COPY, review: 'It couldn’t be checked. Try a preset instead.' }

export default function NightWatchRoom({ room, live }: { room: Room; live: boolean }) {
  const [post, postState] = usePostWatchLineMutation()
  const [text, setText] = useState('')
  const [check, setCheck] = useState<CheckResult | null>(null)
  const [checking, setChecking] = useState(false)
  const lines = (room.lines ?? []) as unknown as WatchLine[]
  const paced = ((postState.error as { error?: string } | undefined)?.error ?? '').includes('rate_limited')

  async function say() {
    const body = text.trim()
    if (!body) return
    setChecking(true)
    const r = await checkMessage(body)
    setChecking(false)
    setCheck(r)
    if (r.verdict !== 'ok') return
    const res = await post({ room: room.id, preset: null, body })
    if (!('error' in res)) setText('')
  }

  return (
    <div className="space-y-5">
      <HelplineStrip />
      <div className="flex flex-wrap justify-center gap-3 rounded-3xl bg-[#0d1726] p-5" aria-label="Who is keeping watch">
        <Lamp size={28} strokeWidth={1.5} className="w-full text-amber-200/80" aria-hidden="true" />
        {room.seats.map((s) => (
          <span key={s.id} className="flex w-16 flex-col items-center gap-1 text-center">
            <AvatarBadge avatar={s.avatar} size={40} label={`${s.alias}’s avatar`} />
            <span className="w-full truncate font-ui text-[11px] text-sand/60">{s.me ? 'You' : s.alias}</span>
          </span>
        ))}
      </div>

      <ol className="space-y-2" aria-label="Said by the lantern" aria-live="polite">
        {lines.length === 0 && <li className="font-ui text-sm text-sand/50">Nobody has said anything yet. That&rsquo;s fine too.</li>}
        {lines.map((l) => (
          <li key={l.id} className="font-ui text-sm text-sand/80">
            <span className="text-sand/45">{l.mine ? 'You' : l.alias}: </span>
            {l.preset !== null ? WATCH_PRESETS[l.preset] : l.body}
            {l.mine && l.state === 'pending' && <span className="ml-2 text-xs text-sand/40">being read by the screen</span>}
            {l.mine && l.state === 'held' && l.reason !== 'crisis' && <span className="ml-2 text-xs text-coral">not shown. {HELD[l.reason ?? ''] ?? HELD.review}</span>}
            {l.mine && l.state === 'held' && l.reason === 'crisis' && <div className="mt-2"><CrisisSupport lead="Your line wasn’t shown to the others." /></div>}
          </li>
        ))}
      </ol>

      {live && (
        <>
          <div className="flex flex-wrap gap-2" aria-label="Say a preset line">
            {WATCH_PRESETS.map((p, i) => (
              <button
                key={p}
                type="button"
                disabled={postState.isLoading}
                onClick={() => void post({ room: room.id, preset: i, body: null })}
                className="press h-9 rounded-full bg-white/[0.06] px-3 font-ui text-xs text-sand/80 outline-none hover:bg-white/[0.1] focus-visible:ring-2 focus-visible:ring-seafoam/60 disabled:opacity-50"
              >
                {p}
              </button>
            ))}
          </div>
          {paced && <p role="status" className="font-ui text-xs text-sand/50">A moment between lines.</p>}
          {room.wrote_free_line ? (
            <p className="font-ui text-xs text-sand/45">You&rsquo;ve said your own line this visit.</p>
          ) : (
            <form className="flex gap-2" onSubmit={(e) => { e.preventDefault(); void say() }}>
              <label htmlFor="watch-line" className="sr-only">One line of your own</label>
              <input
                id="watch-line"
                value={text}
                maxLength={MAX}
                onChange={(e) => { setText(e.target.value); setCheck(null) }}
                placeholder="One line of your own"
                className="h-11 min-w-0 flex-1 rounded-full bg-white/[0.06] px-4 font-ui text-base text-sand outline-none placeholder:text-sand/35 focus-visible:ring-2 focus-visible:ring-seafoam/60"
              />
              <Button type="submit" size="sm" disabled={!text.trim() || checking || postState.isLoading}>{checking ? 'Checking…' : 'Say'}</Button>
            </form>
          )}
          {check?.verdict === 'held' && <p role="alert" className="font-ui text-xs text-coral">That line can&rsquo;t be shown. {HELD[check.reason ?? ''] ?? HELD.review}</p>}
          {check?.verdict === 'crisis' && <CrisisSupport lead="That line won’t be shown to the others." />}
          {check?.verdict === 'unknown' && <p role="alert" className="font-ui text-xs text-coral">The screen didn&rsquo;t answer. Try a preset, or again in a moment.</p>}
        </>
      )}
    </div>
  )
}
