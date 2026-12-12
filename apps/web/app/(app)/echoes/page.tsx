'use client'

import { useState } from 'react'
import { PageTitle } from '@/components/layout/AppShell'
import { Button } from '@/components/ui/Button'
import CrisisSupport from '@/components/bottle/CrisisSupport'
import EchoPad from '@/components/echoes/EchoPad'
import Reel, { EchoDrawing } from '@/components/echoes/Reel'
import { HELD_COPY, checkMessage, type CheckResult } from '@/lib/messageCheck'
import {
  useGetEchoesQuery,
  useJoinEchoesMutation,
  useLeaveEchoesMutation,
  useSubmitEchoDrawingMutation,
  useSubmitEchoLineMutation,
  type EchoChain,
} from '@/store/api/bottleApi'

// Echoes (077): a slow chain of 4–6 people. Draw what you're given, or
// describe the drawing in one line; a day for each turn. You only ever see
// the one thing handed to you, until the end, when everyone gets the reel.

const HELD: Record<string, string> = { ...HELD_COPY, review: 'It couldn’t be checked. Try again.' }
const hours = (iso: string) => Math.max(1, Math.round((new Date(iso).getTime() - Date.now()) / 3_600_000))

function Turn({ chain }: { chain: EchoChain }) {
  const t = chain.my_turn!
  const [draw, drawState] = useSubmitEchoDrawingMutation()
  const [line, lineState] = useSubmitEchoLineMutation()
  const [text, setText] = useState('')
  const [check, setCheck] = useState<CheckResult | null>(null)
  const [checking, setChecking] = useState(false)
  const r = t.respond_to

  async function sendLine(e: React.FormEvent) {
    e.preventDefault()
    setChecking(true)
    const c = await checkMessage(text.trim())
    setChecking(false)
    setCheck(c)
    if (c.verdict === 'ok') await line({ chain: chain.id, body: text.trim() })
  }

  return (
    <section className="space-y-4 rounded-3xl glass-tint p-5" aria-label="Your turn">
      <p className="font-ui text-sm text-seafoam">Your turn · about {hours(t.due_at)} hours left</p>
      {r.kind === 'draw'
        ? <EchoDrawing strokes={r.strokes} label="The drawing handed to you" />
        : <p className="rounded-2xl bg-[#efe3c8] p-4 font-display text-lg text-[#3b3226]">{r.body}</p>}
      <p className="font-ui text-sm text-sand/70">
        {t.kind === 'draw' ? 'Draw this. No words, just sand.' : 'Describe this drawing in one line. The next person will draw your words.'}
      </p>
      {t.state === 'pending' && <p className="font-ui text-sm text-sand/60">Sent. Being read by the screen, then it goes on.</p>}
      {t.state === 'held' && (t.reason === 'crisis'
        ? <CrisisSupport lead="That wasn’t passed on." />
        : <p role="alert" className="font-ui text-sm text-coral">That wasn&rsquo;t passed on. {HELD[t.reason ?? ''] ?? HELD.review} You can try again.</p>)}
      {(t.state === 'open' || t.state === 'held') && (t.kind === 'draw'
        ? <EchoPad sending={drawState.isLoading} onSend={(strokes) => void draw({ chain: chain.id, strokes })} />
        : (
          <form onSubmit={sendLine} className="space-y-2">
            <label htmlFor="echo-line" className="sr-only">Your line</label>
            <input id="echo-line" value={text} maxLength={140} onChange={(e) => { setText(e.target.value); setCheck(null) }}
              placeholder="A gull asleep on a wave"
              className="h-11 w-full rounded-full bg-white/[0.06] px-4 font-ui text-base text-sand outline-none placeholder:text-sand/35 focus-visible:ring-2 focus-visible:ring-seafoam/60" />
            <Button type="submit" className="w-full" disabled={!text.trim() || checking || lineState.isLoading}>{checking ? 'Checking…' : 'Send my line'}</Button>
            {check?.verdict === 'held' && <p role="alert" className="font-ui text-xs text-coral">That can&rsquo;t be passed on. {HELD[check.reason ?? ''] ?? HELD.review}</p>}
            {check?.verdict === 'crisis' && <CrisisSupport lead="That line won’t be passed on." />}
            {check?.verdict === 'unknown' && <p role="alert" className="font-ui text-xs text-coral">The screen didn&rsquo;t answer. Try again in a moment.</p>}
          </form>
        ))}
    </section>
  )
}

export default function EchoesPage() {
  const { data, error, refetch } = useGetEchoesQuery(undefined, {
    // Turns move on over hours; a slow look while the page is in front.
    // eslint-disable-next-line no-restricted-syntax -- polls a Supabase RPC (queryFn), not a Vercel /api route
    pollingInterval: 60_000,
    skipPollingIfUnfocused: true,
  })
  const [join, joinState] = useJoinEchoesMutation()
  const [leave] = useLeaveEchoesMutation()
  const open = data?.filter((c) => !c.finished) ?? []
  const done = data?.filter((c) => c.finished && c.reel && c.reel.items.length) ?? []
  const locked = ((error as { error?: string } | undefined)?.error ?? '').includes('members_only')

  return (
    <div className="mt-14 flex h-[calc(100%-3.5rem)] flex-col overflow-y-auto px-5 pt-2 pb-28">
      <PageTitle title="Echoes" />
      <div className="mx-auto w-full max-w-md space-y-5">
        {!data && !error && <div className="h-48 rounded-3xl skeleton" />}
        {error && (
          <div className="space-y-3" role="alert">
            <p className="font-ui text-sm text-sand/60">{locked ? 'Echoes are for members.' : 'Couldn’t open Echoes. Check your connection.'}</p>
            {!locked && <Button variant="glass" size="sm" onClick={() => refetch()}>Try again</Button>}
          </div>
        )}
        {data && (
          <p className="font-ui text-sm leading-relaxed text-sand/60">
            A slow game of telephone in pictures. Four to six people take turns: draw what you&rsquo;re handed, or
            describe a drawing in one line. A day for each turn; you see only your part until the end.
          </p>
        )}
        {data && open.length === 0 && (
          <Button className="w-full" disabled={joinState.isLoading} onClick={() => void join()}>Join a chain</Button>
        )}
        {open.map((c) => (
          <div key={c.id} className="space-y-3">
            {c.my_turn ? <Turn chain={c} /> : (
              <section className="rounded-3xl bg-white/[0.04] p-5 font-ui text-sm text-sand/70" aria-label="Your chain">
                {!c.begun
                  ? `Waiting for players: ${c.players} of at least 4 here. It starts by itself.`
                  : c.my_turn_done
                    ? `Your part is done. ${c.turns_done} turns so far; the reel comes when the last player has gone.`
                    : `${c.turns_done} turns so far. We’ll let you know when it’s yours.`}
              </section>
            )}
            {!c.my_turn_done && (
              <Button size="sm" variant="ghost" onClick={() => void leave(c.id)}>Step away from this chain</Button>
            )}
          </div>
        ))}
        {done.length > 0 && (
          <section className="space-y-4" aria-labelledby="reels-title">
            <h2 id="reels-title" className="font-ui text-xs font-medium text-sand/60">Finished reels</h2>
            {done.map((c) => <Reel key={c.id} prompt={c.reel!.prompt} items={c.reel!.items} />)}
          </section>
        )}
      </div>
    </div>
  )
}
