'use client'

import { useEffect, useState } from 'react'
import { Square, Volume2 } from 'lucide-react'
import { cn } from '@/lib/utils'
import { useSensory } from './useSensory'

/** Reads a text aloud with the device's own voice (Sensory Kit). Shown only
 *  when the member turned read-aloud on, and only where speech exists. */
export default function ReadAloud({ text, className }: { text: string; className?: string }) {
  const { readAloud } = useSensory()
  const [speaking, setSpeaking] = useState(false)
  const [can, setCan] = useState(false)
  useEffect(() => setCan('speechSynthesis' in window), [])
  useEffect(() => () => { if (speaking) window.speechSynthesis.cancel() }, [speaking])
  if (!readAloud || !can) return null

  function toggle() {
    const s = window.speechSynthesis
    if (speaking) {
      s.cancel()
      setSpeaking(false)
      return
    }
    s.cancel()
    const u = new SpeechSynthesisUtterance(text)
    u.rate = 0.95
    u.onend = () => setSpeaking(false)
    u.onerror = () => setSpeaking(false)
    s.speak(u)
    setSpeaking(true)
  }

  return (
    <button
      type="button"
      onClick={toggle}
      aria-label={speaking ? 'Stop reading aloud' : 'Read aloud'}
      aria-pressed={speaking}
      className={cn(
        'press inline-grid h-11 w-11 place-items-center rounded-full outline-none hover:bg-black/5 focus-visible:ring-2 focus-visible:ring-seafoam/60',
        className,
      )}
    >
      {speaking ? <Square size={15} aria-hidden="true" /> : <Volume2 size={16} aria-hidden="true" />}
    </button>
  )
}
