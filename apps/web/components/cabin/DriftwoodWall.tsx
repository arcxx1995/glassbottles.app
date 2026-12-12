'use client'

import { useState } from 'react'
import { Flag, EyeOff } from 'lucide-react'
import { Button } from '@/components/ui/Button'
import CrisisSupport from '@/components/bottle/CrisisSupport'
import AvatarBadge from './AvatarBadge'
import ReportChips from './ReportChips'
import { HELD_COPY, checkMessage, type CheckResult } from '@/lib/messageCheck'
import type { DriftNote, VisitCabin } from '@/store/api/bottleApi'

const MAX = 140

// The Driftwood wall (069): crew carve one short line a week into a Cabin.
// The owner can hide or report any of them; nobody is told.

export function DriftwoodList({
  notes,
  owner,
  onHide,
  onReport,
}: {
  notes: DriftNote[]
  owner?: boolean
  onHide?: (id: string) => void
  onReport?: (id: string, reason: string) => void
}) {
  const [reporting, setReporting] = useState<string | null>(null)
  if (notes.length === 0) {
    return <p className="font-ui text-sm text-sand/50">No lines carved yet.</p>
  }
  return (
    <ul className="space-y-2">
      {notes.map((n) => (
        <li key={n.id} className="rounded-2xl bg-[#5a3a26]/40 p-3">
          <div className="flex items-start gap-3">
            <AvatarBadge avatar={n.avatar} size={36} label={`${n.alias}’s avatar`} />
            <div className="min-w-0 flex-1">
              <p className="font-ui text-xs text-sand/55">
                {n.mine ? 'You' : n.alias} · {new Date(n.at).toLocaleDateString([], { month: 'short', day: 'numeric' })}
              </p>
              <p className="whitespace-pre-wrap break-words font-display text-[15px] leading-snug text-sand/90">{n.body}</p>
            </div>
            {owner && (
              <div className="flex shrink-0 gap-1">
                <button
                  type="button"
                  onClick={() => onHide?.(n.id)}
                  aria-label={`Hide ${n.alias}’s note`}
                  className="press grid h-11 w-11 place-items-center rounded-full text-sand/45 hover:text-sand focus-visible:ring-2 focus-visible:ring-seafoam/60 outline-none"
                >
                  <EyeOff size={16} aria-hidden="true" />
                </button>
                <button
                  type="button"
                  onClick={() => setReporting(reporting === n.id ? null : n.id)}
                  aria-label={`Report ${n.alias}’s note`}
                  aria-expanded={reporting === n.id}
                  className="press grid h-11 w-11 place-items-center rounded-full text-sand/45 hover:text-coral focus-visible:ring-2 focus-visible:ring-seafoam/60 outline-none"
                >
                  <Flag size={16} aria-hidden="true" />
                </button>
              </div>
            )}
          </div>
          {owner && reporting === n.id && (
            <div className="mt-3">
              <ReportChips onPick={(r) => { setReporting(null); onReport?.(n.id, r) }} />
            </div>
          )}
        </li>
      ))}
    </ul>
  )
}

/** A visitor's carving knife: one line a week, live-checked before it's sent. */
export function DriftwoodForm({
  visit,
  saving,
  error,
  onSave,
}: {
  visit: VisitCabin
  saving: boolean
  error: string | null
  onSave: (body: string) => void
}) {
  const [text, setText] = useState('')
  const [check, setCheck] = useState<CheckResult | null>(null)
  const [checking, setChecking] = useState(false)
  const mine = visit.my_note

  async function save() {
    const body = text.trim()
    if (!body) return
    setChecking(true)
    const r = await checkMessage(body)
    setChecking(false)
    setCheck(r)
    if (r.verdict === 'ok') {
      onSave(body)
      setText('')
    }
  }

  const status = mine?.state === 'pending'
    ? 'Your line is being read by the screen.'
    : !visit.can_write
      ? 'You can carve one line a week here.'
      : null

  return (
    <div className="space-y-2">
      {status && <p className="font-ui text-xs text-sand/50" role="status">{status}</p>}
      {mine?.state === 'held' && visit.can_write && (
        mine.reason === 'crisis'
          ? <CrisisSupport lead="Your last line wasn’t carved." />
          : <p className="font-ui text-xs text-coral" role="alert">Your last line wasn&rsquo;t carved. {HELD_COPY[mine.reason ?? ''] ?? HELD_COPY.review}</p>
      )}
      {visit.can_write && (
        <>
          <label htmlFor="driftwood" className="sr-only">A line for {visit.alias}&rsquo;s Driftwood wall</label>
          <div className="flex gap-2">
            <input
              id="driftwood"
              value={text}
              maxLength={MAX}
              onChange={(e) => { setText(e.target.value); setCheck(null) }}
              placeholder="Carve a line…"
              className="h-11 min-w-0 flex-1 rounded-full bg-white/[0.06] px-4 font-ui text-base text-sand placeholder:text-sand/35 outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60"
            />
            <Button disabled={!text.trim() || saving || checking} onClick={save}>
              {checking ? 'Checking…' : 'Carve'}
            </Button>
          </div>
          <p className="text-right font-ui text-[11px] text-sand/40">{text.length}/{MAX}</p>
        </>
      )}
      {check?.verdict === 'held' && (
        <p role="alert" className="font-ui text-xs text-coral">
          This can&rsquo;t be carved. {check.reason === 'contact' ? 'Cabins stay anonymous: no contact details, handles or links.' : HELD_COPY[check.reason ?? ''] ?? HELD_COPY.review}
        </p>
      )}
      {check?.verdict === 'crisis' && <CrisisSupport lead="This line won’t be carved where others can see it." />}
      {check?.verdict === 'unknown' && <p role="alert" className="font-ui text-xs text-coral">The screen didn&rsquo;t answer. Try again in a moment.</p>}
      {error && <p role="alert" className="font-ui text-xs text-coral">{error}</p>}
    </div>
  )
}
