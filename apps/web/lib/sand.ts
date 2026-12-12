// Sand drawings as SVG (migration 072). Points are on a 1000 × 1000 grid.
// Pure: the same strokes always draw the same picture.
// DUPLICATED on purpose in apps/web/lib/sand.ts and
// supabase/functions/_shared/sand.ts (the browser and the edge function cannot
// share a file); apps/web/lib/sand.test.ts fails if the two ever differ.

/** The six colours of the sand pen, by index (0–5). */
export const SAND_COLORS = ["#2f7d77", "#c8644f", "#c79a32", "#7b68b3", "#4f86b5", "#4a3a2c"]
export const SAND_BG = "#ead9b5"

export type Point = [number, number]
export interface Stroke { c: number; p: Point[] }

export function strokePath(p: Point[]): string {
  if (p.length === 0) return ""
  const [x0, y0] = p[0]
  if (p.length === 1) return `M${x0} ${y0} l0.1 0`
  return `M${x0} ${y0}` + p.slice(1).map(([x, y]) => ` L${x} ${y}`).join("")
}

export function sandSvg(strokes: Stroke[], size = 512): string {
  const paths = strokes
    .map((s) => `<path d="${strokePath(s.p)}" stroke="${SAND_COLORS[s.c] ?? SAND_COLORS[5]}" stroke-width="14" stroke-linecap="round" stroke-linejoin="round" fill="none" opacity="0.9"/>`)
    .join("")
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 1000" width="${size}" height="${size}"><rect width="1000" height="1000" fill="${SAND_BG}"/>${paths}</svg>`
}
