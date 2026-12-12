'use client'

import { useEffect, useState } from 'react'
import { Pause, Play } from 'lucide-react'
import { cn } from '@/lib/utils'
import Switch from '@/components/ui/Switch'
import { saveSensory, type ReadFont, type SensoryPrefs } from '@/lib/sensory'
import { isPlaying, onPlayingChange, pause, play, setVolume } from '@/lib/ambient'
import { useSensory } from './useSensory'

// The Sensory Kit (Wave 1), free for everyone: how the app reads, moves and
// sounds on this device.

const FONTS: { value: ReadFont; label: string; family: string }[] = [
  { value: 'default', label: 'As designed', family: 'var(--font-ui)' },
  { value: 'atkinson', label: 'Atkinson Hyperlegible', family: 'var(--font-atkinson)' },
  { value: 'lexend', label: 'Lexend', family: 'var(--font-lexend)' },
]
const SOUNDS = [
  { key: 'waves', label: 'Waves' },
  { key: 'rain', label: 'Rain' },
  { key: 'wind', label: 'Wind' },
  { key: 'creak', label: 'Hull creak' },
] as const

export function usePlaying() {
  const [on, setOn] = useState(false)
  useEffect(() => {
    setOn(isPlaying())
    return onPlayingChange(setOn)
  }, [])
  return on
}

export default function SensoryKit() {
  const p = useSensory()
  const playing = usePlaying()
  const set = (patch: Partial<SensoryPrefs>) => saveSensory({ ...p, ...patch })

  return (
    <div className="space-y-5 p-4">
      <fieldset className="space-y-2">
        <legend className="font-ui text-sm text-sand/85">Reading font</legend>
        <div role="radiogroup" aria-label="Reading font" className="grid gap-2 sm:grid-cols-3">
          {FONTS.map((f) => (
            <button
              key={f.value}
              type="button"
              role="radio"
              aria-checked={p.font === f.value}
              onClick={() => set({ font: f.value })}
              className={cn(
                'press min-h-[44px] rounded-2xl px-3 py-2 text-left outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60',
                p.font === f.value ? 'bg-seafoam/20 ring-1 ring-seafoam/50' : 'bg-white/[0.04] hover:bg-white/[0.08]',
              )}
              style={{ fontFamily: f.family }}
            >
              <span className="block text-sm text-sand">{f.label}</span>
              <span className="block text-xs text-sand/55">A bottle washed ashore.</span>
            </button>
          ))}
        </div>
      </fieldset>

      <div className="space-y-1.5">
        <label htmlFor="text-scale" className="flex justify-between font-ui text-sm text-sand/85">
          <span>Text size</span>
          <span className="text-sand/50">{Math.round(p.scale * 100)}%</span>
        </label>
        <input
          id="text-scale"
          type="range"
          min={0.9}
          max={1.4}
          step={0.05}
          value={p.scale}
          onChange={(e) => set({ scale: Number(e.target.value) })}
          className="w-full accent-seafoam"
        />
      </div>

      <div className="flex items-center justify-between gap-4">
        <span className="font-ui text-sm text-sand/85">
          Low stimulus
          <span className="block text-xs text-sand/50">Nothing moves; stars and waves step back.</span>
        </span>
        <Switch checked={p.lowStim} onChange={(v) => set({ lowStim: v })} label="Low stimulus" />
      </div>

      <div className="flex items-center justify-between gap-4">
        <span className="font-ui text-sm text-sand/85">
          Read-aloud buttons
          <span className="block text-xs text-sand/50">On bottles, letters and cards, in your device&rsquo;s voice.</span>
        </span>
        <Switch checked={p.readAloud} onChange={(v) => set({ readAloud: v })} label="Read-aloud buttons" />
      </div>

      <fieldset className="space-y-3">
        <legend className="flex w-full items-center justify-between font-ui text-sm text-sand/85">
          Sea sounds
          <button
            type="button"
            onClick={() => void (playing ? pause() : play(p.ambient))}
            className="press inline-flex min-h-[44px] items-center gap-1.5 rounded-full bg-white/[0.06] px-4 text-sm text-sand outline-none hover:bg-white/[0.1] focus-visible:ring-2 focus-visible:ring-seafoam/60"
          >
            {playing ? <Pause size={15} aria-hidden="true" /> : <Play size={15} aria-hidden="true" />}
            {playing ? 'Pause' : 'Play'}
          </button>
        </legend>
        {SOUNDS.map((s) => (
          <div key={s.key} className="grid grid-cols-[6rem_1fr] items-center gap-3">
            <label htmlFor={`sound-${s.key}`} className="font-ui text-xs text-sand/65">{s.label}</label>
            <input
              id={`sound-${s.key}`}
              type="range"
              min={0}
              max={1}
              step={0.05}
              value={p.ambient[s.key]}
              onChange={(e) => {
                const v = Number(e.target.value)
                setVolume(s.key, v)
                set({ ambient: { ...p.ambient, [s.key]: v } })
              }}
              className="w-full accent-seafoam"
            />
          </div>
        ))}
        <p className="font-ui text-[11px] text-sand/40">Made on your device. Keeps playing as you move around the app.</p>
      </fieldset>
    </div>
  )
}

/** While sea sounds play, a small way to stop them from anywhere. */
export function AmbientPill() {
  const playing = usePlaying()
  if (!playing) return null
  return (
    <button
      type="button"
      onClick={() => void pause()}
      className="press fixed bottom-24 right-4 z-50 inline-flex min-h-[44px] items-center gap-2 rounded-full glass-strong px-4 font-ui text-xs text-sand outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60 print:hidden"
    >
      <Pause size={14} aria-hidden="true" /> Sea sounds on
    </button>
  )
}
