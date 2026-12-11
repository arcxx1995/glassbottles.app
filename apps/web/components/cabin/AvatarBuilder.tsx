'use client'

import { useState } from 'react'
import { cn } from '@/lib/utils'
import { Button } from '@/components/ui/Button'
import Switch from '@/components/ui/Switch'
import AvatarBadge from './AvatarBadge'
import { ACCENTS, EYES, HATS, NECKS, SPECIES, normalizeAvatar, type Accent, type AvatarSpec } from '@/lib/avatar/avatar'

const LABEL: Record<string, string> = {
  none: 'None', beanie: 'Beanie', souwester: 'Sou’wester', captain: 'Captain’s cap', bucket: 'Bucket hat',
  beret: 'Beret', shells: 'Shell crown', scarf: 'Scarf', bandana: 'Bandana', bowtie: 'Bow tie',
  collar: 'Knit collar', necklace: 'Shell necklace', dot: 'Bright', shine: 'Sparkly', sleepy: 'Sleepy', happy: 'Happy',
}
const cap = (s: string) => LABEL[s] ?? s[0].toUpperCase() + s.slice(1)

/** Pick parts, see the creature change, save. Every option is drawn, so the
 *  choice is made by looking, not by reading names. */
export default function AvatarBuilder({
  initial,
  saving,
  error,
  onSave,
}: {
  initial: unknown
  saving: boolean
  error: string | null
  onSave: (spec: AvatarSpec) => void
}) {
  const [spec, setSpec] = useState<AvatarSpec>(() => normalizeAvatar(initial))
  const set = <K extends keyof AvatarSpec>(k: K, v: AvatarSpec[K]) => setSpec((s) => ({ ...s, [k]: v }))

  const row = <K extends 'species' | 'coat' | 'eyes' | 'hat' | 'neck'>(
    key: K,
    title: string,
    values: readonly AvatarSpec[K][],
  ) => (
    <fieldset className="space-y-2">
      <legend className="font-ui text-xs font-medium text-sand/60">{title}</legend>
      <div className="flex gap-2 overflow-x-auto pb-1 [scrollbar-width:none]">
        {values.map((v) => {
          const on = spec[key] === v
          const label = key === 'coat' ? `Coat ${(v as number) + 1}` : cap(String(v))
          return (
            <button
              key={String(v)}
              type="button"
              onClick={() => set(key, v)}
              aria-pressed={on}
              aria-label={label}
              title={label}
              className={cn(
                'press shrink-0 rounded-full p-0.5 outline-none transition-[box-shadow] focus-visible:ring-2 focus-visible:ring-seafoam/70',
                on ? 'ring-2 ring-seafoam' : 'ring-1 ring-white/10',
              )}
            >
              <AvatarBadge avatar={{ ...spec, [key]: v }} size={48} label={label} />
            </button>
          )
        })}
      </div>
    </fieldset>
  )

  return (
    <div className="space-y-5">
      <div className="flex justify-center">
        <AvatarBadge avatar={spec} size={132} label="Your avatar" />
      </div>
      {row('species', 'Creature', SPECIES)}
      {row('coat', 'Coat', [0, 1, 2, 3])}
      {row('eyes', 'Eyes', EYES)}
      {row('hat', 'Hat', HATS)}
      {row('neck', 'Neck', NECKS)}
      <fieldset className="space-y-2">
        <legend className="font-ui text-xs font-medium text-sand/60">Colour</legend>
        <div className="flex flex-wrap gap-2">
          {(Object.keys(ACCENTS) as Accent[]).map((a) => (
            <button
              key={a}
              type="button"
              onClick={() => set('accent', a)}
              aria-pressed={spec.accent === a}
              aria-label={cap(a)}
              title={cap(a)}
              className={cn(
                'press h-11 w-11 rounded-full outline-none focus-visible:ring-2 focus-visible:ring-seafoam/70',
                spec.accent === a ? 'ring-2 ring-sand ring-offset-2 ring-offset-ocean-mid' : '',
              )}
              style={{ background: ACCENTS[a] }}
            />
          ))}
        </div>
      </fieldset>
      <div className="flex items-center justify-between">
        <span className="font-ui text-sm text-sand/80">Rosy cheeks</span>
        <Switch checked={spec.blush} onChange={(v) => set('blush', v)} label="Rosy cheeks" />
      </div>
      {error && <p role="alert" className="font-ui text-sm text-coral">{error}</p>}
      <Button className="w-full" disabled={saving} onClick={() => onSave(spec)}>
        {saving ? 'Saving…' : 'Save avatar'}
      </Button>
    </div>
  )
}
