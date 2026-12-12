'use client'

import { useEffect, useState } from 'react'
import Link from 'next/link'
import { AnimatePresence } from 'motion/react'
import { Hand, X } from 'lucide-react'
import Toast from '@/components/ui/Toast'
import { feel } from '@/lib/feel'
import { useCheckInMutation, useGetKeeperQuery } from '@/store/api/bottleApi'

// The Deck (075). While the app is open and focused, a member checks in once a
// minute so crew can see them "on deck"; waves and invites from crew arrive as
// a quiet toast (RealtimeBottleListener re-emits them as a window event).

const KEEPER_ON = process.env.NEXT_PUBLIC_KEEPER === 'on'
const ACTIVITY: Record<string, string> = {
  quiet_shift: 'a Quiet Shift', deep_water: 'Deep Water', chain_story: 'a Chain Story',
  sand_drawing: 'a Sand Drawing', tidy_tide: 'a Tidy Tide', blackout_tide: 'a Blackout Tide',
  sea_shanty: 'a Sea Shanty', constellation: 'Constellation Night', quiz: 'the Quiz',
}
export type DeckPing = { event: 'wave' | 'invite'; alias?: string; room?: string; kind?: string }

export default function DeckPings() {
  const { data: keeper } = useGetKeeperQuery(undefined, { skip: !KEEPER_ON })
  const member = KEEPER_ON && !!keeper?.isKeeper
  const [checkIn] = useCheckInMutation()
  const [ping, setPing] = useState<(DeckPing & { at: number }) | null>(null)

  useEffect(() => {
    if (!member) return
    const beat = () => {
      if (document.visibilityState === 'visible' && document.hasFocus()) void checkIn()
    }
    beat()
    const t = setInterval(beat, 60_000)
    window.addEventListener('focus', beat)
    return () => {
      clearInterval(t)
      window.removeEventListener('focus', beat)
    }
  }, [member, checkIn])

  useEffect(() => {
    const on = (e: Event) => {
      setPing({ ...(e as CustomEvent<DeckPing>).detail, at: Date.now() })
      feel('chime')
    }
    window.addEventListener('gb:deck', on)
    return () => window.removeEventListener('gb:deck', on)
  }, [])

  // A wave fades on its own; an invite stays until answered or dismissed.
  useEffect(() => {
    if (ping?.event !== 'wave') return
    const t = setTimeout(() => setPing(null), 8000)
    return () => clearTimeout(t)
  }, [ping])

  const who = ping?.alias ?? 'A crewmate'
  return (
    <AnimatePresence>
      {ping && (
        <Toast
          key={`deck-${ping.at}`}
          onDismiss={() => setPing(null)}
          className="pointer-events-auto w-full flex items-center gap-3 overflow-hidden glass-strong border-seafoam/25 rounded-3xl px-4 py-3.5 shadow-banner text-left"
          role="status"
          aria-live="polite"
        >
          <span className="shrink-0 text-seafoam" aria-hidden><Hand size={20} strokeWidth={1.5} /></span>
          <div className="min-w-0 flex-1">
            <p className="font-ui text-sm font-medium text-sand leading-snug">
              {ping.event === 'wave' ? `${who} waved from the deck` : `${who} would like company`}
            </p>
            {ping.event === 'invite' && ping.room && (
              <Link
                href={`/gatherings/${ping.room}`}
                onClick={() => setPing(null)}
                className="mt-0.5 inline-block font-ui text-xs text-seafoam underline-offset-4 hover:underline"
              >
                Join them for {ACTIVITY[ping.kind ?? ''] ?? 'a gathering'}
              </Link>
            )}
          </div>
          <button
            onClick={() => setPing(null)}
            aria-label="Dismiss"
            className="press shrink-0 -my-2 -mr-3 flex h-11 w-11 items-center justify-center rounded-full text-sand/50 hover:text-sand hover:bg-white/5"
          >
            <X size={16} />
          </button>
        </Toast>
      )}
    </AnimatePresence>
  )
}
