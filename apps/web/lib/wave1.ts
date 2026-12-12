import {
  BedSingle, Brush, CloudDrizzle, CloudFog, CloudLightning, Monitor, Moon, Shirt, Sparkles, Sprout, Sun, Trash2,
  Utensils, Wind,
} from 'lucide-react'

// Wave 1 vocabularies, mirrored in migration 073's CHECKs.

export const WEATHERS = {
  clear: { label: 'Clear', Icon: Sun },
  breezy: { label: 'Breezy', Icon: Wind },
  fog: { label: 'Foggy', Icon: CloudFog },
  drizzle: { label: 'Drizzly', Icon: CloudDrizzle },
  storm: { label: 'Stormy', Icon: CloudLightning },
  calm: { label: 'Calm night', Icon: Moon },
} as const
export type MindWeather = keyof typeof WEATHERS

export const TIDY = {
  dishes: { label: 'Dishes', Icon: Utensils },
  laundry: { label: 'Laundry', Icon: Shirt },
  desk: { label: 'Desk', Icon: Monitor },
  floor: { label: 'Floor', Icon: Brush },
  bins: { label: 'Bins', Icon: Trash2 },
  bed: { label: 'Bed', Icon: BedSingle },
  plants: { label: 'Plants', Icon: Sprout },
  other: { label: 'Something else', Icon: Sparkles },
} as const
export type TidyCategory = keyof typeof TIDY

/** The chore dice: one of yours, at random, never the same twice running. */
export function rollChore<T extends { id: string }>(chores: T[], last?: string | null, rand = Math.random): T | null {
  const pool = chores.length > 1 ? chores.filter((c) => c.id !== last) : chores
  return pool.length ? pool[Math.floor(rand() * pool.length)] : null
}
