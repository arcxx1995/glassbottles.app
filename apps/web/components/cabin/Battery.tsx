'use client'

import { BatteryFull, BatteryLow, BatteryMedium } from 'lucide-react'
import { cn } from '@/lib/utils'
import type { Battery } from '@/store/api/bottleApi'

// Social battery (069): how much people you have in you today. Low keeps you
// out of wake-ups and invites. It eases back to Half at 6 am your time.

export const BATTERY: Record<Battery, { label: string; line: string; Icon: typeof BatteryFull }> = {
  full: { label: 'Full', line: 'Happy to gather', Icon: BatteryFull },
  half: { label: 'Half', line: 'Some company is fine', Icon: BatteryMedium },
  low: { label: 'Low', line: 'Resting. No wake-ups or invites', Icon: BatteryLow },
}

export function BatteryBadge({ level }: { level: Battery | null | undefined }) {
  if (!level) return null
  const { label, Icon } = BATTERY[level]
  return (
    <span className="inline-flex items-center gap-1 font-ui text-[11px] text-sand/55" title={`Social battery: ${label}`}>
      <Icon size={14} strokeWidth={1.6} aria-hidden="true" />
      <span className="sr-only">Social battery:</span> {label}
    </span>
  )
}

export default function BatteryPicker({
  value,
  onChange,
  disabled,
}: {
  value: Battery
  onChange: (b: Battery) => void
  disabled?: boolean
}) {
  return (
    <fieldset className="space-y-2">
      <legend className="font-ui text-xs font-medium text-sand/60">Social battery</legend>
      <div role="radiogroup" aria-label="Social battery" className="grid grid-cols-3 gap-2">
        {(Object.keys(BATTERY) as Battery[]).map((b) => {
          const { label, line, Icon } = BATTERY[b]
          const on = value === b
          return (
            <button
              key={b}
              type="button"
              role="radio"
              aria-checked={on}
              disabled={disabled}
              onClick={() => onChange(b)}
              className={cn(
                'press flex min-h-[44px] flex-col items-center gap-1 rounded-2xl px-2 py-2.5 text-center outline-none transition-[background-color] focus-visible:ring-2 focus-visible:ring-seafoam/60',
                on ? 'bg-seafoam/20 text-sand ring-1 ring-seafoam/50' : 'bg-white/[0.04] text-sand/60 hover:bg-white/[0.08]',
              )}
            >
              <Icon size={18} strokeWidth={1.6} aria-hidden="true" />
              <span className="font-ui text-xs font-medium">{label}</span>
              <span className="font-ui text-[10px] leading-tight text-sand/45">{line}</span>
            </button>
          )
        })}
      </div>
      <p className="font-ui text-[11px] text-sand/40">Eases back to Half at 6 am your time.</p>
    </fieldset>
  )
}
