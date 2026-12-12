'use client'

import { useEffect, useState } from 'react'
import Link from 'next/link'
import { Flag } from 'lucide-react'
import { PageTitle } from '@/components/layout/AppShell'
import { Button } from '@/components/ui/Button'
import Switch from '@/components/ui/Switch'
import CrisisSupport from '@/components/bottle/CrisisSupport'
import AvatarBadge from '@/components/cabin/AvatarBadge'
import ReportChips from '@/components/cabin/ReportChips'
import ReadAloud from '@/components/shared/ReadAloud'
import { HELD_COPY, checkMessage, type CheckResult } from '@/lib/messageCheck'
import {
  useGetPenPalQuery,
  useKeepPenPalMutation,
  useMarkPenPalReadMutation,
  useReportLetterMutation,
  useSendPenPalLetterMutation,
  useSetPenPalOptInMutation,
} from '@/store/api/bottleApi'

// Strangers at Sea (075): opt in for next week; on Monday you're paired with
// another member, by shared interests where possible. Three letters each over
// two weeks, starting from a prompt. Keep in touch, both of you, and you're crew.

const MAX = 1000
const HELD: Record<string, string> = {
  ...HELD_COPY,
  contact: 'Letters stay anonymous: no contact details, handles or links.',
  review: 'It needs a closer look. Try writing it another way.',
}
const day = (iso: string) => new Date(iso).toLocaleDateString([], { weekday: 'long', month: 'short', day: 'numeric' })

export default function StrangersPage() {
  const { data, error, refetch } = useGetPenPalQuery()
  const [optIn] = useSetPenPalOptInMutation()
  const [send, sendState] = useSendPenPalLetterMutation()
  const [markRead] = useMarkPenPalReadMutation()
  const [keep, keepState] = useKeepPenPalMutation()
  const [report] = useReportLetterMutation()
  const [text, setText] = useState('')
  const [slow, setSlow] = useState(false)
  const [check, setCheck] = useState<CheckResult | null>(null)
  const [checking, setChecking] = useState(false)
  const [reporting, setReporting] = useState<string | null>(null)
  const [reported, setReported] = useState(false)
  const pair = data?.pair ?? null

  const unread = pair?.letters.some((l) => !l.mine && l.unread)
  useEffect(() => {
    if (unread) void markRead()
  }, [unread, markRead])

  async function seal() {
    const body = text.trim()
    if (!body) return
    setChecking(true)
    const r = await checkMessage(body)
    setChecking(false)
    setCheck(r)
    if (r.verdict !== 'ok') return
    const res = await send({ body, slow })
    if (!('error' in res)) {
      setText('')
      setSlow(false)
    }
  }
  const locked = ((error as { error?: string } | undefined)?.error ?? '').includes('members_only')

  return (
    <div className="mt-14 flex h-[calc(100%-3.5rem)] flex-col overflow-y-auto px-5 pt-2 pb-28">
      <PageTitle title="Strangers at Sea" />
      <div className="mx-auto w-full max-w-md space-y-5">
        {!data && !error && <div className="h-48 rounded-3xl skeleton" />}
        {error && (
          <div className="space-y-3" role="alert">
            <p className="font-ui text-sm text-sand/60">{locked ? 'Pen pals are for members.' : 'Couldn’t open this. Check your connection.'}</p>
            {!locked && <Button variant="glass" size="sm" onClick={() => refetch()}>Try again</Button>}
          </div>
        )}

        {data && (
          <section className="rounded-3xl glass-tint p-5 space-y-3" aria-labelledby="pp-title">
            <h2 id="pp-title" className="font-display text-xl text-sand">A pen pal for two weeks</h2>
            <p className="font-ui text-sm leading-relaxed text-sand/60">
              Each Monday, members who asked are paired, by shared interests where we can. You get a prompt and
              three letters each. No one sees anything else about you, and nothing happens if you stop writing.
            </p>
            <div className="flex items-center justify-between gap-4">
              <span className="font-ui text-sm text-sand/85">Pair me on {day(data.week)}</span>
              <Switch checked={data.opted_in} onChange={(v) => void optIn(v)} label="Pair me with a pen pal next Monday" />
            </div>
            <Link href="/settings" className="inline-block font-ui text-xs text-seafoam underline-offset-4 hover:underline">
              Choose your interests
            </Link>
          </section>
        )}

        {reported && (
          <p className="font-ui text-sm text-sand/60">Reported. The letter is hidden and the pairing has ended. They aren&rsquo;t told.</p>
        )}

        {pair && !reported && (
          <section className="space-y-4" aria-label="Your pen pal">
            <div className="flex items-center gap-3">
              <AvatarBadge avatar={pair.avatar} size={52} label={`${pair.alias}’s avatar`} />
              <div className="min-w-0 flex-1">
                <h2 className="truncate font-display text-lg text-sand">{pair.alias}</h2>
                <p className="font-ui text-xs text-sand/45">
                  {pair.crew ? 'Crew now.' : pair.open ? `Paired ${day(pair.since)}` : 'This pairing has ended. The letters are yours to keep.'}
                </p>
              </div>
            </div>
            <figure className="rounded-2xl bg-white/[0.04] p-4">
              <figcaption className="font-ui text-xs text-sand/45">Your prompt</figcaption>
              <blockquote className="mt-1 font-display text-base leading-relaxed text-sand/90">{pair.prompt}</blockquote>
            </figure>

            <ol className="space-y-3">
              {pair.letters.map((l) => (
                <li key={l.id} className={l.mine ? 'ml-8 rounded-2xl bg-white/[0.05] p-4' : 'mr-8 rounded-2xl bg-[#efe3c8] p-4 text-[#3b3226]'}>
                  <p className="whitespace-pre-wrap break-words font-display text-[15px] leading-relaxed">{l.body}</p>
                  {!l.mine && <ReadAloud text={l.body} className="-ml-3" />}
                  <div className={`mt-2 flex items-center justify-between gap-2 font-ui text-[11px] ${l.mine ? 'text-sand/45' : 'text-[#3b3226]/60'}`}>
                    <span>
                      {l.mine
                        ? l.state === 'pending' ? 'Being read by the screen' : l.state === 'held' ? 'Not sent' : l.slow ? 'On its way, arriving in their morning' : 'On its way'
                        : new Date(l.at).toLocaleString([], { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' })}
                    </span>
                    {!l.mine && (
                      <button type="button" onClick={() => setReporting(reporting === l.id ? null : l.id)} aria-label="Report this letter" aria-expanded={reporting === l.id}
                        className="press grid h-9 w-9 place-items-center rounded-full outline-none hover:text-coral focus-visible:ring-2 focus-visible:ring-seafoam/60">
                        <Flag size={14} aria-hidden="true" />
                      </button>
                    )}
                  </div>
                  {l.mine && l.state === 'held' && (
                    l.reason === 'crisis'
                      ? <div className="mt-2"><CrisisSupport lead="This letter wasn’t sent." /></div>
                      : <p className="mt-1 font-ui text-xs text-coral">{HELD[l.reason ?? ''] ?? HELD.review}</p>
                  )}
                  {reporting === l.id && (
                    <div className="mt-3 rounded-xl bg-ocean-deep/90 p-3">
                      <ReportChips onPick={(reason) => report({ letter: l.id, member: pair.id, reason }).unwrap().then((ok) => ok && setReported(true), () => {})} />
                    </div>
                  )}
                </li>
              ))}
            </ol>

            {pair.open && (
              <section className="space-y-3 rounded-3xl glass-tint p-4" aria-label="Write to your pen pal">
                {pair.can_write ? (
                  <>
                    <label htmlFor="penpal-letter" className="sr-only">Your letter to {pair.alias}</label>
                    <textarea id="penpal-letter" value={text} rows={6} maxLength={MAX} placeholder={`Dear ${pair.alias},`}
                      onChange={(e) => { setText(e.target.value.slice(0, MAX)); setCheck(null) }}
                      className="w-full resize-none rounded-2xl bg-[#efe3c8] p-4 font-display text-base leading-relaxed text-[#3b3226] placeholder:text-[#3b3226]/40 outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60" />
                    <div className="flex items-center justify-between gap-3">
                      <span className="font-ui text-xs text-sand/70">Send slow: arrives in their morning</span>
                      <Switch checked={slow} onChange={setSlow} label="Send slow" />
                    </div>
                    <div className="flex items-center justify-between gap-3">
                      <span className="min-w-0 font-ui text-[11px] text-sand/40">{pair.sent}/3 sent · one a day</span>
                      <Button className="shrink-0 whitespace-nowrap" disabled={!text.trim() || checking || sendState.isLoading} onClick={seal}>
                        {checking ? 'Checking…' : sendState.isLoading ? 'Sealing…' : 'Seal & send'}
                      </Button>
                    </div>
                    {check?.verdict === 'held' && <p role="alert" className="font-ui text-xs text-coral">This can&rsquo;t be sent. {HELD[check.reason ?? ''] ?? HELD.review}</p>}
                    {check?.verdict === 'crisis' && <CrisisSupport lead="This letter won’t be sent." />}
                    {check?.verdict === 'unknown' && <p role="alert" className="font-ui text-xs text-coral">The screen didn&rsquo;t answer. Try again in a moment.</p>}
                    {sendState.error ? <p role="alert" className="font-ui text-xs text-coral">Couldn&rsquo;t send that. Try again.</p> : null}
                  </>
                ) : (
                  <p className="font-ui text-sm text-sand/60">
                    {pair.sent >= 3 ? 'You’ve sent all three letters.' : 'You’ve written today. The next one can go tomorrow.'}
                  </p>
                )}
              </section>
            )}

            {!pair.crew && (
              <div className="space-y-2 rounded-2xl bg-white/[0.04] p-4">
                {pair.kept ? (
                  <p className="font-ui text-sm text-sand/70">
                    You&rsquo;d like to keep in touch. If {pair.alias} would too, you&rsquo;ll be crew. You won&rsquo;t be told otherwise.
                  </p>
                ) : (
                  <>
                    <p className="font-ui text-sm text-sand/70">Enjoying the letters? Ask to keep in touch. They only find out if they ask too.</p>
                    <Button size="sm" variant="glass" disabled={keepState.isLoading} onClick={() => void keep()}>Keep in touch</Button>
                  </>
                )}
              </div>
            )}
          </section>
        )}
      </div>
    </div>
  )
}
