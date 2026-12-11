'use client'

import { useState } from 'react'
import { Button } from '@/components/ui/Button'
import CrisisSupport from '@/components/bottle/CrisisSupport'
import { HELD_COPY, checkMessage, type CheckResult } from '@/lib/messageCheck'
import type { CabinState } from '@/store/api/bottleApi'

const MAX = 280

const NOTE_HELD: Record<string, string> = {
  ...HELD_COPY,
  contact: 'Cabins stay anonymous: no contact details, handles or links.',
  review: 'It needs a closer look. Try writing it another way.',
}

/** The pinned "about me" note. Checked live before saving (fail-closed, like a
 *  bottle), then screened again on the server before anyone else sees it. */
export default function NoteEditor({
  note,
  saving,
  error,
  onSave,
}: {
  note: CabinState['note']
  saving: boolean
  error: string | null
  onSave: (body: string) => void
}) {
  const [text, setText] = useState(note?.body ?? '')
  const [check, setCheck] = useState<CheckResult | null>(null)
  const [checking, setChecking] = useState(false)
  const trimmed = text.trim()
  const unchanged = trimmed === (note?.body ?? '')

  async function save() {
    if (!trimmed) return onSave('')
    setChecking(true)
    const r = await checkMessage(trimmed)
    setChecking(false)
    setCheck(r)
    if (r.verdict === 'ok') onSave(trimmed)
  }

  const held = check?.verdict === 'held' ? check.reason : note?.state === 'held' && unchanged ? note.reason : null
  const crisis = check?.verdict === 'crisis' || (held === 'crisis')

  return (
    <div className="space-y-4">
      <p className="font-ui text-sm text-sand/60">
        A few lines about you, pinned to your wall. No names, places or contact details.
      </p>
      <div className="rounded-2xl bg-[#efe3c8] p-4 shadow-inner">
        <label htmlFor="cabin-note" className="sr-only">Your note</label>
        <textarea
          id="cabin-note"
          value={text}
          onChange={(e) => {
            setText(e.target.value.slice(0, MAX))
            setCheck(null)
          }}
          rows={5}
          maxLength={MAX}
          placeholder="I like rain on the hull and long walks after dark."
          className="w-full resize-none bg-transparent font-display text-lg leading-7 text-[#3b3226] placeholder:text-[#3b3226]/40 outline-none"
        />
        <p className="text-right font-ui text-[11px] text-[#3b3226]/60" aria-live="polite">
          {text.length}/{MAX}
        </p>
      </div>

      {note?.state === 'pending' && unchanged && (
        <p className="font-ui text-sm text-sand/60" role="status">Being read by the screen. It goes up in a moment.</p>
      )}
      {crisis ? (
        <CrisisSupport lead="This note won’t be pinned where others can see it." />
      ) : held ? (
        <p role="alert" className="font-ui text-sm text-coral">
          This can&rsquo;t be pinned. {NOTE_HELD[held] ?? NOTE_HELD.review}
        </p>
      ) : null}
      {check?.verdict === 'unknown' && (
        <p role="alert" className="font-ui text-sm text-coral">The screen didn&rsquo;t answer. Please try again in a moment.</p>
      )}
      {error && <p role="alert" className="font-ui text-sm text-coral">{error}</p>}

      <div className="flex gap-2">
        {note && (
          <Button variant="glass" className="flex-1" disabled={saving || checking} onClick={() => onSave('')}>
            Take it down
          </Button>
        )}
        <Button className="flex-1" disabled={saving || checking || !trimmed || (unchanged && note?.state !== 'held')} onClick={save}>
          {checking ? 'Checking…' : saving ? 'Pinning…' : 'Pin it up'}
        </Button>
      </div>
    </div>
  )
}
