'use client'

import { Provider } from 'react-redux'
import { MotionConfig } from 'motion/react'
import { store } from '@/store'
import { useSensory } from '@/components/shared/useSensory'

export function ReduxProvider({ children }: { children: React.ReactNode }) {
  // Sensory Kit low-stim: every motion component behaves as if the device
  // asked for reduced motion.
  const { lowStim } = useSensory()
  return (
    <Provider store={store}>
      {/* reducedMotion="user" makes EVERY motion component honor
          prefers-reduced-motion (transforms snap, opacity still fades) —
          components no longer need individual useReducedMotion guards for
          entrances. Infinite decorative loops still check useReducedMotion
          themselves to stop entirely. */}
      <MotionConfig reducedMotion={lowStim ? 'always' : 'user'}>{children}</MotionConfig>
    </Provider>
  )
}
