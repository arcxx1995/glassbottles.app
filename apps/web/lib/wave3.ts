// Wave 3a helpers (076). Pure; unit-tested in wave3.test.ts.

/** Night Watch preset lines, by index (post_watch_line takes 0–9). */
export const WATCH_PRESETS = [
  'Still up.',
  'Can’t sleep.',
  'Listening to the rain.',
  'Making tea.',
  'Just keeping watch.',
  'Long day.',
  'Reading under a lamp.',
  'The house is quiet.',
  'Thinking about tomorrow.',
  'Heading to bed soon.',
] as const

/** Sea Shanty rows, by index (set_shanty_row takes 0–4). */
export const INSTRUMENTS = ['Bell buoy', 'Rope drum', 'Wave pad', 'Plucked string', 'Foghorn bass'] as const
export const STEPS = 16

export const hasStep = (mask: number, i: number) => ((mask >> i) & 1) === 1
export const toggleStep = (mask: number, i: number) => (mask ^ (1 << i)) & 0xffff

/** Blackout words: split exactly like page_words() in SQL, on runs of whitespace. */
export const pageWords = (body: string) => body.trim().split(/\s+/)

/** A small seeded PRNG (mulberry32) from a string, so every member of a room
 *  draws the same sky from its id. */
function seeded(seed: string) {
  let h = 1779033703 ^ seed.length
  for (let i = 0; i < seed.length; i++) {
    h = Math.imul(h ^ seed.charCodeAt(i), 3432918353)
    h = (h << 13) | (h >>> 19)
  }
  let a = h >>> 0
  return () => {
    a = (a + 0x6d2b79f5) >>> 0
    let t = a
    t = Math.imul(t ^ (t >>> 15), t | 1)
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61)
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}

export type Star = { x: number; y: number; r: number }
/** 40 stars in a 100×100 box (save_constellation takes indices 0–39). */
export function starField(roomId: string): Star[] {
  const rand = seeded(roomId)
  const stars: Star[] = []
  // Keep stars apart so each one's tap area (radius 3.2) is its own.
  for (let tries = 0; stars.length < 40 && tries < 20_000; tries++) {
    const st = { x: 6 + rand() * 88, y: 6 + rand() * 88, r: 0.6 + rand() * 1.1 }
    if (stars.every((o) => Math.hypot(o.x - st.x, o.y - st.y) >= MIN_GAP)) stars.push(st)
  }
  return stars
}
export const MIN_GAP = 8

/** "name\nmyth" as stored in one screened line. */
export function splitMyth(body: string | null | undefined): { name: string; myth: string } | null {
  if (!body) return null
  const i = body.indexOf('\n')
  return i < 0 ? { name: body, myth: '' } : { name: body.slice(0, i), myth: body.slice(i + 1) }
}
