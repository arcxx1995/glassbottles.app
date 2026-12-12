'use client'

import { useEffect, useRef } from 'react'
import { Check } from 'lucide-react'
import { cn } from '@/lib/utils'
import { mmss } from './useServerClock'
import { usePickQuizMutation, useReactQuizMutation, type Room } from '@/store/api/bottleApi'

// Quiz Against the Sea (077): ten questions, thirty seconds each. Everyone
// picks; the team's answer is the most-picked option (a tie goes to the first
// pick). No chat: a few preset reactions. The sea scores 7; reach it together.

export const REACTIONS = ['I know this one', 'Not sure', 'Guessing', 'Ooh, hard'] as const
const LETTER = ['A', 'B', 'C', 'D']
const TOPIC: Record<string, string> = {
  sea_nature: 'Sea and nature', words_books: 'Words and books', world_history: 'World and history', food_music_art: 'Food, music and art',
}

export default function QuizRoom({ room, now, live, onTurn }: { room: Room; now: number; live: boolean; onTurn: () => void }) {
  const [pick] = usePickQuizMutation()
  const [react, reactState] = useReactQuizMutation()
  const starts = room.starts_at ? new Date(room.starts_at).getTime() : now
  const seq = Math.floor((now - starts) / 30_000)
  const left = starts + (seq + 1) * 30_000 - now

  // A new question every 30 seconds: read the room again.
  const last = useRef(seq)
  useEffect(() => {
    if (last.current !== seq) {
      last.current = seq
      onTurn()
    }
  }, [seq, onTurn])

  const qs = room.questions ?? []
  const current = qs.find((q) => q.seq === seq && seq <= 9)
  const done = qs.filter((q) => q.answer !== null)
  const score = room.score ?? 0
  const target = room.target ?? 7

  return (
    <div className="space-y-5">
      <div className="flex items-center justify-between rounded-2xl bg-white/[0.04] px-4 py-3 font-ui text-sm" aria-live="polite">
        <span className="text-sand/85">You <b className="text-seafoam">{score}</b></span>
        <span className="text-sand/50">{seq >= 10 ? 'Final' : seq >= 0 ? `Question ${seq + 1} of 10` : 'About to begin'}</span>
        <span className="text-sand/85">The sea <b>{target}</b></span>
      </div>

      {current && (
        <section className="space-y-3" aria-labelledby="quiz-q">
          <p className="font-ui text-xs text-sand/50">{TOPIC[current.topic]} · {mmss(left)} left</p>
          <h2 id="quiz-q" className="font-display text-xl leading-snug text-sand">{current.body}</h2>
          <div className="grid gap-2" role="radiogroup" aria-label="Your answer">
            {current.options.map((o, i) => {
              const mine = current.mine === i
              const others = (current.picks ?? []).filter((p) => p.choice === i)
              return (
                <button
                  key={i}
                  type="button"
                  role="radio"
                  aria-checked={mine}
                  disabled={!live}
                  onClick={() => void pick({ room: room.id, seq, choice: i })}
                  className={cn('press flex min-h-12 items-center gap-3 rounded-2xl px-4 py-2 text-left font-ui text-sm outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60',
                    mine ? 'bg-seafoam text-ocean-deep' : 'bg-white/[0.06] text-sand/90 hover:bg-white/[0.1]')}
                >
                  <span className="font-semibold">{LETTER[i]}</span>
                  <span className="flex-1">{o}</span>
                  {others.length > 0 && <span className={cn('text-xs', mine ? 'text-ocean-deep/70' : 'text-sand/50')}>{others.map((p) => p.alias).join(', ')}</span>}
                </button>
              )
            })}
          </div>
          {live && (
            <div className="flex flex-wrap gap-2" aria-label="React">
              {REACTIONS.map((r, i) => (
                <button key={r} type="button" disabled={reactState.isLoading} onClick={() => void react({ room: room.id, reaction: i })}
                  className="press h-9 rounded-full bg-white/[0.04] px-3 font-ui text-xs text-sand/70 outline-none hover:bg-white/[0.08] focus-visible:ring-2 focus-visible:ring-seafoam/60">
                  {r}
                </button>
              ))}
            </div>
          )}
          {!!current.reactions?.length && (
            <p className="font-ui text-xs text-sand/55">
              {current.reactions.slice(-4).map((r) => `${r.mine ? 'You' : r.alias}: ${REACTIONS[r.reaction]}`).join(' · ')}
            </p>
          )}
        </section>
      )}

      {seq >= 10 && (
        <p className="rounded-2xl bg-seafoam/15 p-4 text-center font-display text-lg text-sand ring-1 ring-seafoam/30">
          {score >= target ? `${score} of 10. You outsailed the sea together.` : `${score} of 10. The sea keeps this one; it'll be there tomorrow.`}
        </p>
      )}

      {done.length > 0 && (
        <ol className="space-y-2" aria-label="Answers so far">
          {[...done].reverse().map((q) => {
            const right = q.team === q.answer
            return (
              <li key={q.seq} className="rounded-2xl bg-white/[0.04] p-3 font-ui text-sm">
                <p className="text-sand/80">{q.seq + 1}. {q.body}</p>
                <p className="mt-1 flex items-center gap-1.5 text-xs">
                  {right && <Check size={14} className="text-seafoam" aria-hidden="true" />}
                  <span className={right ? 'text-seafoam' : 'text-sand/55'}>
                    {q.answer !== null && q.options[q.answer]}
                    {q.team === null ? ' · nobody picked' : right ? ' · the team got it' : ` · the team said ${q.options[q.team]}`}
                  </span>
                </p>
              </li>
            )
          })}
        </ol>
      )}
    </div>
  )
}
