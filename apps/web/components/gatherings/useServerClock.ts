'use client'

import { useEffect, useState } from 'react'

/** Now, on the server's clock: the offset is learned from each read's
 *  server_now, so a phone set a few minutes wrong still counts down right.
 *  Ticks once a second while mounted. */
export function useServerClock(serverNow: string | undefined) {
  const [offset, setOffset] = useState(0)
  const [now, setNow] = useState(() => Date.now())
  useEffect(() => {
    if (serverNow) setOffset(new Date(serverNow).getTime() - Date.now())
  }, [serverNow])
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 1000)
    return () => clearInterval(t)
  }, [])
  return now + offset
}

export function mmss(ms: number) {
  const s = Math.max(0, Math.ceil(ms / 1000))
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`
}

export const clockTime = (iso: string) =>
  new Date(iso).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
