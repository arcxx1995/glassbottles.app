'use client'

import { useState } from 'react'

/** Ticks that show at once while the server catches up. The override stays
 *  (it matches what the server will say) and is dropped only if the write
 *  fails, so the box never flickers back while the refetch is in flight. */
export function useOptimisticTicks() {
  const [over, setOver] = useState<Record<string, boolean>>({})
  const drop = (key: string) => setOver(({ [key]: _, ...rest }) => rest)
  const value = (key: string, server: boolean) => over[key] ?? server
  const set = (key: string, v: boolean, write: () => Promise<unknown>) => {
    setOver((o) => ({ ...o, [key]: v }))
    write().then(
      (r) => r && typeof r === 'object' && 'error' in r && drop(key),
      () => drop(key),
    )
  }
  return { value, set }
}
