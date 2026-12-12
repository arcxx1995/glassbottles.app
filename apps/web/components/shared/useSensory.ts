'use client'

import { useEffect, useState } from 'react'
import { DEFAULT_SENSORY, SENSORY_EVENT, loadSensory, type SensoryPrefs } from '@/lib/sensory'

/** The Sensory Kit prefs, live: every component that reads them updates when
 *  they're saved anywhere. Defaults on the server and the first render. */
export function useSensory(): SensoryPrefs {
  const [p, setP] = useState<SensoryPrefs>(DEFAULT_SENSORY)
  useEffect(() => {
    const read = () => setP(loadSensory())
    read()
    window.addEventListener(SENSORY_EVENT, read)
    window.addEventListener('storage', read)
    return () => {
      window.removeEventListener(SENSORY_EVENT, read)
      window.removeEventListener('storage', read)
    }
  }, [])
  return p
}
