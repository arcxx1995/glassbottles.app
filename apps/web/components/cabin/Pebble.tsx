import { Feather, Lamp, Shell, Star, Waves } from 'lucide-react'
import type { PebbleKind } from '@/store/api/bottleApi'

const ICON = { shell: Shell, star: Star, wave: Waves, feather: Feather, lantern: Lamp } as const

export default function Pebble({ kind, size = 18 }: { kind: PebbleKind; size?: number }) {
  const Icon = ICON[kind]
  return <Icon size={size} strokeWidth={1.5} aria-hidden="true" />
}
