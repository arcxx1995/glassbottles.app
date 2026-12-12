'use client'

import { useEffect, useMemo, useState } from 'react'
import { cabinSvg, WOODS, type Sea, type Wood } from '@/lib/cabin/scene'
import { ACCENTS, avatarSvg, normalizeAvatar, type Accent } from '@/lib/avatar/avatar'

// The Cabin room, drawn from lib/cabin/scene. The porthole shows the viewer's
// current sea: the colours come from the theme tokens on <html>, so it follows
// a current change without a reload.

const rgbHex = (v: string, fallback: string) => {
  const n = v.trim().split(/\s+/).map(Number)
  return n.length === 3 && n.every((x) => Number.isFinite(x))
    ? '#' + n.map((x) => x.toString(16).padStart(2, '0')).join('')
    : fallback
}

function readSea(): Sea {
  const s = getComputedStyle(document.documentElement)
  return {
    deep: rgbHex(s.getPropertyValue('--c-ocean-deep'), '#0a1628'),
    mid: rgbHex(s.getPropertyValue('--c-ocean-mid'), '#0d2137'),
    foam: rgbHex(s.getPropertyValue('--c-seafoam'), '#4ecdc4'),
  }
}

function useSea() {
  const [sea, setSea] = useState<Sea | null>(null)
  useEffect(() => {
    setSea(readSea())
    const mo = new MutationObserver(() => setSea(readSea()))
    mo.observe(document.documentElement, { attributes: true, attributeFilter: ['data-current'] })
    return () => mo.disconnect()
  }, [])
  return sea
}

export default function CabinRoom({
  wood,
  blanket,
  onNote,
  noteLabel,
  crew,
}: {
  wood?: string
  blanket?: string
  /** Avatars for the 8 frames on the board (the Crew wall). */
  crew?: unknown[]
  /** Tapping the pinned paper. */
  onNote?: () => void
  noteLabel: string
}) {
  const sea = useSea()
  const w: Wood = WOODS.includes(wood as Wood) ? (wood as Wood) : 'teak'
  const b = ACCENTS[(blanket as Accent) in ACCENTS ? (blanket as Accent) : 'seafoam']
  const html = useMemo(() => {
    if (!sea) return ''
    const frames = (crew ?? []).slice(0, 8).map((a, i) => avatarSvg(normalizeAvatar(a), { id: `cw${i}`, size: 26 }))
    return cabinSvg({ wood: w, sea, blanket: b, crew: frames }, { id: 'cabin-room' })
      .replace('width="390" height="700"', 'width="100%" height="100%"')
  }, [sea, w, b, crew])
  return (
    <div className="relative mx-auto aspect-[390/700] w-full max-w-sm overflow-hidden rounded-3xl shadow-[0_20px_60px_rgba(0,0,0,0.45)]">
      <div className="absolute inset-0" aria-hidden="true" dangerouslySetInnerHTML={{ __html: html }} />
      {onNote && (
        // Over the pinned paper (scene.ts: x 262–358, y 366–436 of 390 × 700).
        <button
          type="button"
          onClick={onNote}
          aria-label={noteLabel}
          className="absolute rounded-md outline-none transition-[background-color] hover:bg-white/10 focus-visible:ring-2 focus-visible:ring-seafoam/70"
          style={{ left: '66%', top: '51.5%', width: '26%', height: '11.5%' }}
        />
      )}
    </div>
  )
}
