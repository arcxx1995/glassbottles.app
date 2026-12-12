'use client'

import { useState } from 'react'
import { cn } from '@/lib/utils'
import { Button } from '@/components/ui/Button'
import CrisisSupport from '@/components/bottle/CrisisSupport'
import AvatarBadge from '@/components/cabin/AvatarBadge'
import ReadAloud from '@/components/shared/ReadAloud'
import { HELD_COPY, checkMessage, type CheckResult } from '@/lib/messageCheck'
import { useAnswerCardMutation, useDrawCardMutation, type DeepWaterCard, type Room } from '@/store/api/bottleApi'

// Deep Water (070): two people, one card at a time. On your turn you pick how
// deep to go; you both answer in a few lines or pass. Answers are screened
// before the other person sees them.

const LEVELS: { value: DeepWaterCard['level']; label: string; line: string }[] = [
  { value: 'shallows', label: 'Shallows', line: 'Light and easy' },
  { value: 'open', label: 'Open water', line: 'A little more' },
  { value: 'deep', label: 'Deep', line: 'Reflective' },
]
const LEVEL_LABEL = Object.fromEntries(LEVELS.map((l) => [l.value, l.label]))
const MAX = 500
const ANSWER_HELD: Record<string, string> = {
  ...HELD_COPY,
  contact: 'Answers stay anonymous: no contact details, handles or links.',
  review: 'It couldn’t be checked in time. Try saying it another way.',
}

export default function DeepWaterRoom({ room, live }: { room: Room; live: boolean }) {
  const [draw, drawState] = useDrawCardMutation()
  const [answer, answerState] = useAnswerCardMutation()
  const [text, setText] = useState('')
  const [check, setCheck] = useState<CheckResult | null>(null)
  const [checking, setChecking] = useState(false)

  const partner = room.seats.find((s) => !s.me)
  const cards = room.cards ?? []
  const current = cards.at(-1)
  const mine = current?.answers.find((a) => a.mine)
  const canAnswer = live && !!current && (!mine || mine.state === 'held')

  async function share() {
    const body = text.trim()
    if (!body || !current) return
    setChecking(true)
    const r = await checkMessage(body)
    setChecking(false)
    setCheck(r)
    if (r.verdict !== 'ok') return
    const res = await answer({ room: room.id, body })
    if (!('error' in res)) setText('')
  }

  return (
    <div className="space-y-5">
      <div className="flex items-center gap-3 rounded-2xl bg-white/[0.04] p-3">
        {partner ? (
          <>
            <AvatarBadge avatar={partner.avatar} size={44} label={`${partner.alias}’s avatar`} />
            <span className="font-ui text-sm text-sand/85">Across from you: {partner.alias}</span>
          </>
        ) : (
          <span className="font-ui text-sm text-sand/60">Your partner drifted away. You can stay with the cards a while.</span>
        )}
      </div>

      <ol className="space-y-4" aria-label="Cards">
        {cards.map((c) => (
          <li key={c.seq} className="rounded-3xl bg-[#efe3c8] p-5 text-[#3b3226] shadow-inner">
            <p className="font-ui text-xs text-[#3b3226]/60">
              {LEVEL_LABEL[c.level]} · {c.mine ? 'you drew' : 'they drew'}
            </p>
            <p className="mt-1 font-display text-lg leading-snug">{c.body}</p>
            <ReadAloud text={c.body} className="-ml-3" />
            <ul className="mt-3 space-y-2">
              {c.answers.map((a, i) => (
                <li key={i} className={cn('rounded-2xl p-3 font-ui text-sm', a.mine ? 'bg-[#3b3226]/10' : 'bg-white/60')}>
                  <span className="block text-[11px] text-[#3b3226]/55">{a.mine ? 'You' : partner?.alias ?? 'They'}</span>
                  {a.pass ? (
                    <em className="text-[#3b3226]/60">passed</em>
                  ) : (
                    <span className="whitespace-pre-wrap break-words">{a.body}</span>
                  )}
                  {a.mine && a.state === 'pending' && <span className="block text-[11px] text-[#3b3226]/55">Being read by the screen</span>}
                  {a.mine && a.state === 'held' && (
                    a.reason === 'crisis'
                      ? <span className="mt-2 block"><CrisisSupport lead="This answer wasn’t shared." /></span>
                      : <span className="block text-[11px] text-coral">Not shared. {ANSWER_HELD[a.reason ?? ''] ?? ANSWER_HELD.review}</span>
                  )}
                </li>
              ))}
            </ul>
          </li>
        ))}
      </ol>

      {live && canAnswer && (
        <section className="space-y-2 rounded-3xl glass-tint p-4" aria-label="Answer this card">
          <label htmlFor="answer" className="sr-only">Your answer</label>
          <textarea
            id="answer"
            value={text}
            onChange={(e) => { setText(e.target.value.slice(0, MAX)); setCheck(null) }}
            rows={3}
            maxLength={MAX}
            placeholder="A few lines, or pass"
            className="w-full resize-none rounded-2xl bg-white/[0.06] p-3 font-ui text-base text-sand placeholder:text-sand/35 outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60"
          />
          <div className="flex items-center justify-between gap-2">
            <span className="font-ui text-[11px] text-sand/40">{text.length}/{MAX}</span>
            <div className="flex gap-2">
              <Button variant="ghost" size="sm" disabled={answerState.isLoading} onClick={() => answer({ room: room.id, body: null })}>
                Pass
              </Button>
              <Button size="sm" className="whitespace-nowrap" disabled={!text.trim() || checking || answerState.isLoading} onClick={share}>
                {checking ? 'Checking…' : 'Share'}
              </Button>
            </div>
          </div>
          {check?.verdict === 'held' && <p role="alert" className="font-ui text-xs text-coral">This can&rsquo;t be shared. {ANSWER_HELD[check.reason ?? ''] ?? ANSWER_HELD.review}</p>}
          {check?.verdict === 'crisis' && <CrisisSupport lead="This answer won’t be shared." />}
          {check?.verdict === 'unknown' && <p role="alert" className="font-ui text-xs text-coral">The screen didn&rsquo;t answer. Try again in a moment.</p>}
        </section>
      )}

      {live && room.my_turn_to_draw && (
        <section className="space-y-2" aria-labelledby="draw-title">
          <h2 id="draw-title" className="font-ui text-xs font-medium text-sand/60">Your turn: how deep?</h2>
          <div className="grid grid-cols-3 gap-2">
            {LEVELS.map((l) => (
              <button
                key={l.value}
                type="button"
                disabled={drawState.isLoading}
                onClick={() => draw({ room: room.id, level: l.value })}
                className="press flex min-h-[44px] flex-col items-center gap-0.5 rounded-2xl bg-white/[0.05] px-2 py-3 outline-none hover:bg-white/[0.09] focus-visible:ring-2 focus-visible:ring-seafoam/60"
              >
                <span className="font-ui text-sm font-medium text-sand">{l.label}</span>
                <span className="font-ui text-[10px] text-sand/45">{l.line}</span>
              </button>
            ))}
          </div>
        </section>
      )}
      {live && !room.my_turn_to_draw && !canAnswer && partner && (
        <p className="text-center font-ui text-sm text-sand/55" role="status">
          {cards.length === 0 || (current && current.answers.length >= 2) ? `${partner.alias} is choosing a card.` : `Waiting for ${partner.alias} to answer.`}
        </p>
      )}
    </div>
  )
}
