// Wave 2 helpers (075). Pure, unit-tested in wave2.test.ts.

/** Start times a "later today" notice can pick: every :00 and :30 from 10
 *  minutes from now up to 12 hours ahead (post_notice checks the same). */
export function noticeSlots(now: Date): Date[] {
  const first = new Date(now.getTime() + 10 * 60_000)
  first.setUTCSeconds(0, 0)
  const m = first.getUTCMinutes()
  if (m !== 0 && m !== 30) first.setUTCMinutes(m < 30 ? 30 : 60)
  const out: Date[] = []
  for (let t = first.getTime(); t <= now.getTime() + 12 * 3600_000; t += 30 * 60_000) out.push(new Date(t))
  return out
}

export const PEBBLE_KINDS = ['shell', 'star', 'wave', 'feather', 'lantern'] as const
export const PEBBLE_LABEL: Record<(typeof PEBBLE_KINDS)[number], string> = {
  shell: 'A shell', star: 'A star', wave: 'A wave', feather: 'A feather', lantern: 'A lantern',
}

export const DIGEST_TYPES = [
  { value: 'letters', label: 'Letters from crew' },
  { value: 'penpals', label: 'Pen-pal letters' },
  { value: 'pebbles', label: 'Pebbles at your Cabin' },
  { value: 'notices', label: 'Crew notices for later' },
] as const
