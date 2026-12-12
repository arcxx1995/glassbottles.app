'use client'

import { REPORT_REASONS } from '@/lib/reportReasons'

/** Picking a reason IS the confirm step, as on bottles. */
export default function ReportChips({ onPick, disabled }: { onPick: (reason: string) => void; disabled?: boolean }) {
  return (
    <div className="space-y-2">
      <p className="font-ui text-xs text-sand/60">
        Why are you reporting it? It will be hidden, you&rsquo;ll stop being crew, and they won&rsquo;t be told.
      </p>
      <div className="flex flex-wrap gap-1.5" role="group" aria-label="Report reason">
        {REPORT_REASONS.map(([reason, label]) => (
          <button
            key={reason}
            type="button"
            disabled={disabled}
            onClick={() => onPick(reason)}
            className="press rounded-full bg-coral/15 px-3 py-2 font-ui text-xs font-medium text-coral transition-[background-color] hover:bg-coral/25"
          >
            {label}
          </button>
        ))}
      </div>
    </div>
  )
}
