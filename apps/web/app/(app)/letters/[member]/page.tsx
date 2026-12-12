'use client'

import { useEffect, useState } from 'react'
import Link from 'next/link'
import { useParams } from 'next/navigation'
import { Flag } from 'lucide-react'
import { PageTitle } from '@/components/layout/AppShell'
import { Button } from '@/components/ui/Button'
import Switch from '@/components/ui/Switch'
import CrisisSupport from '@/components/bottle/CrisisSupport'
import AvatarBadge from '@/components/cabin/AvatarBadge'
import { BatteryBadge } from '@/components/cabin/Battery'
import ReportChips from '@/components/cabin/ReportChips'
import ReadAloud from '@/components/shared/ReadAloud'
import { HELD_COPY, checkMessage, type CheckResult } from '@/lib/messageCheck'
import {
  useGetLetterThreadQuery,
  useMarkLettersReadMutation,
  useReportLetterMutation,
  useSendLetterMutation,
} from '@/store/api/bottleApi'

// One letter thread (069). Letters float at least an hour (or until morning,
// their time, when sent slow). The writer only ever sees "on its way".

const MAX = 1000
const LETTER_HELD: Record<string, string> = {
  ...HELD_COPY,
  contact: 'Letters stay anonymous: no contact details, handles or links.',
  review: 'It needs a closer look. Try writing it another way.',
}

export default function LetterThreadPage() {
  const { member } = useParams<{ member: string }>()
  const { data, error, refetch } = useGetLetterThreadQuery(member)
  const [markRead] = useMarkLettersReadMutation()
  const [send, sendState] = useSendLetterMutation()
  const [report] = useReportLetterMutation()
  const [text, setText] = useState('')
  const [slow, setSlow] = useState(false)
  const [check, setCheck] = useState<CheckResult | null>(null)
  const [checking, setChecking] = useState(false)
  const [reporting, setReporting] = useState<string | null>(null)
  const [reported, setReported] = useState(false)

  const unread = data?.letters.some((l) => !l.mine && l.unread)
  useEffect(() => {
    if (unread) void markRead(member)
  }, [unread, member, markRead])

  async function seal() {
    const body = text.trim()
    if (!body) return
    setChecking(true)
    const r = await checkMessage(body)
    setChecking(false)
    setCheck(r)
    if (r.verdict !== 'ok') return
    const res = await send({ to: member, body, slow })
    if (!('error' in res)) {
      setText('')
      setSlow(false)
    }
  }

  const sendError = ((sendState.error as { error?: string } | undefined)?.error ?? '')
  const notFound = ((error as { error?: string } | undefined)?.error ?? '').includes('not_found')

  return (
    <div className="mt-14 flex h-[calc(100%-3.5rem)] flex-col overflow-y-auto px-5 pt-2 pb-28">
      <PageTitle title="Letters" line={data?.member.alias ?? null} />
      <div className="mx-auto w-full max-w-md space-y-5">
        {!data && !error && <div className="h-48 rounded-3xl skeleton" />}
        {(notFound || reported) && (
          <div className="space-y-2 text-center font-ui text-sm text-sand/60">
            <p>{reported ? 'Reported. It’s hidden, and you’re no longer crew. They aren’t told.' : 'There are no letters here.'}</p>
            <Link href="/letters" className="text-seafoam underline-offset-4 hover:underline">All letters</Link>
          </div>
        )}
        {error && !notFound && (
          <div className="space-y-3" role="alert">
            <p className="font-ui text-sm text-sand/60">Couldn&rsquo;t open these letters. Check your connection.</p>
            <Button variant="glass" size="sm" onClick={() => refetch()}>Try again</Button>
          </div>
        )}

        {data && !reported && (
          <>
            <div className="flex items-center gap-3">
              <AvatarBadge avatar={data.member.avatar} size={52} label={`${data.member.alias}’s avatar`} />
              <div className="min-w-0 flex-1">
                <h2 className="truncate font-display text-lg text-sand">{data.member.alias}</h2>
                {data.member.crew ? <BatteryBadge level={data.member.battery} /> : <p className="font-ui text-xs text-sand/45">No longer crew. These are yours to keep.</p>}
              </div>
              {data.member.crew && (
                <Link href={`/cabin/${data.member.id}`} className="font-ui text-xs text-seafoam underline-offset-4 hover:underline">
                  Visit their Cabin
                </Link>
              )}
            </div>

            {data.letters.length === 0 && (
              <p className="font-ui text-sm text-sand/50">No letters yet. Yours would be the first.</p>
            )}
            <ol className="space-y-3">
              {data.letters.map((l) => (
                <li
                  key={l.id}
                  className={l.mine ? 'ml-8 rounded-2xl bg-white/[0.05] p-4' : 'mr-8 rounded-2xl bg-[#efe3c8] p-4 text-[#3b3226]'}
                >
                  <p className="whitespace-pre-wrap break-words font-display text-[15px] leading-relaxed">{l.body}</p>
                  {!l.mine && <ReadAloud text={l.body} className="-ml-3" />}
                  <div className={`mt-2 flex items-center justify-between gap-2 font-ui text-[11px] ${l.mine ? 'text-sand/45' : 'text-[#3b3226]/60'}`}>
                    <span>
                      {l.mine
                        ? l.state === 'pending'
                          ? 'Being read by the screen'
                          : l.state === 'held'
                            ? 'Not sent'
                            : l.slow ? 'On its way, arriving in their morning' : 'On its way'
                        : new Date(l.at).toLocaleString([], { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' })}
                    </span>
                    {!l.mine && (
                      <button
                        type="button"
                        onClick={() => setReporting(reporting === l.id ? null : l.id)}
                        aria-label="Report this letter"
                        aria-expanded={reporting === l.id}
                        className="press grid h-9 w-9 place-items-center rounded-full outline-none hover:text-coral focus-visible:ring-2 focus-visible:ring-seafoam/60"
                      >
                        <Flag size={14} aria-hidden="true" />
                      </button>
                    )}
                  </div>
                  {l.mine && l.state === 'held' && (
                    l.reason === 'crisis'
                      ? <div className="mt-2"><CrisisSupport lead="This letter wasn’t sent." /></div>
                      : <p className="mt-1 font-ui text-xs text-coral">{LETTER_HELD[l.reason ?? ''] ?? LETTER_HELD.review}</p>
                  )}
                  {reporting === l.id && (
                    <div className="mt-3 rounded-xl bg-ocean-deep/90 p-3">
                      <ReportChips
                        onPick={(reason) =>
                          report({ letter: l.id, member, reason }).unwrap().then((ok) => ok && setReported(true), () => {})
                        }
                      />
                    </div>
                  )}
                </li>
              ))}
            </ol>

            {data.member.crew && (
              <section className="space-y-3 rounded-3xl glass-tint p-4" aria-label="Write a letter">
                {data.can_write ? (
                  <>
                    <label htmlFor="letter" className="sr-only">Your letter to {data.member.alias}</label>
                    <textarea
                      id="letter"
                      value={text}
                      onChange={(e) => { setText(e.target.value.slice(0, MAX)); setCheck(null) }}
                      rows={6}
                      maxLength={MAX}
                      placeholder={`Dear ${data.member.alias},`}
                      className="w-full resize-none rounded-2xl bg-[#efe3c8] p-4 font-display text-base leading-relaxed text-[#3b3226] placeholder:text-[#3b3226]/40 outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60"
                    />
                    <div className="flex items-center justify-between gap-3">
                      <span className="font-ui text-xs text-sand/70">Send slow: arrives in their morning</span>
                      <Switch checked={slow} onChange={setSlow} label="Send slow" />
                    </div>
                    <div className="flex items-center justify-between gap-3">
                      <span className="min-w-0 font-ui text-[11px] text-sand/40">{text.length}/{MAX} · one a day to each crewmate</span>
                      <Button className="shrink-0 whitespace-nowrap" disabled={!text.trim() || checking || sendState.isLoading} onClick={seal}>
                        {checking ? 'Checking…' : sendState.isLoading ? 'Sealing…' : 'Seal & send'}
                      </Button>
                    </div>
                    {check?.verdict === 'held' && (
                      <p role="alert" className="font-ui text-xs text-coral">This can&rsquo;t be sent. {LETTER_HELD[check.reason ?? ''] ?? LETTER_HELD.review}</p>
                    )}
                    {check?.verdict === 'crisis' && <CrisisSupport lead="This letter won’t be sent." />}
                    {check?.verdict === 'unknown' && <p role="alert" className="font-ui text-xs text-coral">The screen didn&rsquo;t answer. Try again in a moment.</p>}
                    {sendError && (
                      <p role="alert" className="font-ui text-xs text-coral">
                        {sendError.includes('one_a_day') ? 'You’ve written to them today. Tomorrow, then.' : 'Couldn’t send that. Try again.'}
                      </p>
                    )}
                  </>
                ) : (
                  <p className="font-ui text-sm text-sand/60">You&rsquo;ve written to {data.member.alias} today. The next letter can go tomorrow.</p>
                )}
              </section>
            )}
          </>
        )}
      </div>
    </div>
  )
}
