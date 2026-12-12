'use client'

import { useState } from 'react'
import { cn } from '@/lib/utils'
import Switch from '@/components/ui/Switch'
import CareCard from '@/components/shared/CareCard'
import { WEATHERS, type MindWeather } from '@/lib/wave1'
import { useAppSelector } from '@/store'
import { selectUser } from '@/store/authSlice'
import { useGetBarometerQuery, useSetBarometerMutation } from '@/store/api/bottleApi'

// Ship's Barometer (073): today's mind-weather. Private unless you share it
// with crew. Two stormy days running quietly offers support, to you alone.

export function WeatherBadge({ weather }: { weather: string | null | undefined }) {
  const w = weather && weather in WEATHERS ? WEATHERS[weather as MindWeather] : null
  if (!w) return null
  return (
    <span className="inline-flex items-center gap-1 font-ui text-[11px] text-sand/55" title={`Mind weather: ${w.label}`}>
      <w.Icon size={13} strokeWidth={1.6} aria-hidden="true" />
      <span className="sr-only">Mind weather:</span> {w.label}
    </span>
  )
}

export default function Barometer() {
  const { data } = useGetBarometerQuery()
  const [save, saveState] = useSetBarometerMutation()
  const [careOpen, setCareOpen] = useState(true)
  const tz = useAppSelector(selectUser)?.timezone ?? null
  const today = data?.today
  const set = (weather: string, share = today?.shared ?? false) => void save({ weather, share })

  return (
    <section className="space-y-3" aria-labelledby="baro-title">
      <h2 id="baro-title" className="font-ui text-xs font-medium text-sand/60">Mind weather today</h2>
      <div role="radiogroup" aria-label="Mind weather today" className="grid grid-cols-3 gap-2 sm:grid-cols-6">
        {(Object.keys(WEATHERS) as MindWeather[]).map((k) => {
          const { label, Icon } = WEATHERS[k]
          const on = today?.weather === k
          return (
            <button
              key={k}
              type="button"
              role="radio"
              aria-checked={on}
              disabled={saveState.isLoading}
              onClick={() => set(k)}
              className={cn(
                'press flex min-h-[44px] flex-col items-center gap-1 rounded-2xl px-2 py-2.5 outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60',
                on ? 'bg-seafoam/20 text-sand ring-1 ring-seafoam/50' : 'bg-white/[0.04] text-sand/60 hover:bg-white/[0.08]',
              )}
            >
              <Icon size={18} strokeWidth={1.6} aria-hidden="true" />
              <span className="font-ui text-[11px]">{label}</span>
            </button>
          )
        })}
      </div>
      {today && (
        <div className="flex items-center justify-between gap-4">
          <span className="font-ui text-sm text-sand/80">
            Share with crew today
            <span className="block text-xs text-sand/45">Only your crew, only today.</span>
          </span>
          <Switch checked={today.shared} onChange={(v) => set(today.weather, v)} label="Share mind weather with crew today" />
        </div>
      )}
      {!!data?.history.length && (
        <ol className="flex gap-1.5 overflow-x-auto pb-1" aria-label="Your mind weather, last days">
          {data.history.slice(-14).map((h) => {
            const w = WEATHERS[h.weather as MindWeather]
            return (
              <li key={h.day} title={`${h.day}: ${w?.label}`} className="grid h-8 w-8 shrink-0 place-items-center rounded-full bg-white/[0.04] text-sand/60">
                {w && <w.Icon size={14} strokeWidth={1.6} aria-label={`${h.day}: ${w.label}`} />}
              </li>
            )
          })}
        </ol>
      )}
      {data?.care && careOpen && <CareCard timezone={tz} onClose={() => setCareOpen(false)} />}
    </section>
  )
}
