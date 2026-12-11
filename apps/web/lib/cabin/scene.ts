// The Cabin: a member's room below deck, painted straight-on (wall view), in code. The porthole shows the
// member's current sea, so the room changes with their theme.
//
// Pure, with no DOM, so tests and scripts can run it. Seeded: the same options
// paint the same picture. Decor slots (crew wall, shelf, about note) take
// ready-made SVG from the caller; this file never sees user text.

export const WOODS = ['teak', 'driftwood', 'brass'] as const
export type Wood = (typeof WOODS)[number]

export interface Sea { deep: string; mid: string; foam: string }

export interface CabinOptions {
  wood: Wood
  sea: Sea
  /** Up to 8 small SVG snippets (crew avatars), each drawn into a 30 × 30 box. */
  crew?: string[]
  blanket?: string
}

interface Palette {
  wall: string[]; seam: string; beam: string; floor: string[]
  trim: string; trimDark: string; light: string; glow: number; paper: string
}

const PALETTES: Record<Wood, Palette> = {
  teak: {
    wall: ['#5a3a26', '#53351f', '#61402a', '#4d311e'], seam: '#2a1a10', beam: '#2e1d13',
    floor: ['#3f281a', '#45301f', '#3a2517'], trim: '#c9974f', trimDark: '#7d5a2b',
    light: '#ffc46b', glow: 0.3, paper: '#efe3c8',
  },
  driftwood: {
    wall: ['#857e74', '#7b746a', '#8f877c', '#777066'], seam: '#3f3a35', beam: '#47423c',
    floor: ['#5d574f', '#655e55', '#57514a'], trim: '#b9c0c4', trimDark: '#6f777c',
    light: '#ffd9a0', glow: 0.18, paper: '#f2efe6',
  },
  brass: {
    wall: ['#4b2620', '#43221c', '#552c25', '#3f1f19'], seam: '#1d0e0b', beam: '#241310',
    floor: ['#2c1711', '#331b14', '#28140f'], trim: '#d9a74f', trimDark: '#8a6424',
    light: '#ffbf5e', glow: 0.32, paper: '#eadfc4',
  },
}

function rng(seed: number) {
  return () => {
    seed = (seed + 0x6d2b79f5) | 0
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed)
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}

const W = 390
const FLOOR = 560

/** Planks: rows of boards with staggered joints and nail heads. */
function planks(r: () => number, x0: number, x1: number, y0: number, y1: number, h: number, tones: string[], seam: string) {
  let out = ''
  for (let y = y0; y < y1; y += h) {
    let x = x0 - r() * 80
    while (x < x1) {
      const len = 90 + r() * 110
      out += `<rect x="${x}" y="${y}" width="${len}" height="${h}" fill="${tones[Math.floor(r() * tones.length)]}"/>`
      out += `<path d="M${x} ${y} v${h}" stroke="${seam}" stroke-width="1.5"/>`
      out += `<circle cx="${x + 5}" cy="${y + h / 2}" r="1.3" fill="${seam}" opacity=".8"/>`
      // grain
      out += `<path d="M${x + 8} ${y + h * (0.3 + r() * 0.4)} q${len * 0.4} ${(r() - 0.5) * 4} ${len - 16} 0" stroke="${seam}" stroke-width=".7" fill="none" opacity=".35"/>`
      x += len
    }
    out += `<path d="M${x0} ${y + h} H${x1}" stroke="${seam}" stroke-width="2"/>`
  }
  return out
}

function porthole(id: string, cx: number, cy: number, R: number, p: Palette, sea: Sea, r: () => number) {
  const stars = Array.from({ length: 14 }, () => {
    const a = r() * Math.PI * 2, d = r() * R * 0.9
    const x = cx + Math.cos(a) * d, y = cy - Math.abs(Math.sin(a) * d) - 4
    return `<circle cx="${x.toFixed(1)}" cy="${y.toFixed(1)}" r="${(0.5 + r() * 0.8).toFixed(2)}" fill="#fff" opacity="${(0.4 + r() * 0.5).toFixed(2)}"/>`
  }).join('')
  const hz = cy + R * 0.22
  const waves = Array.from({ length: 9 }, (_, i) => {
    const y = hz + 6 + i * 5.5, x = cx - R + r() * R * 1.6
    return `<path d="M${x} ${y} q6 -3 12 0" stroke="${sea.foam}" stroke-width="1.2" fill="none" opacity="${(0.25 + r() * 0.35).toFixed(2)}"/>`
  }).join('')
  const bolts = Array.from({ length: 10 }, (_, i) => {
    const a = (i / 10) * Math.PI * 2
    return `<circle cx="${cx + Math.cos(a) * (R + 8)}" cy="${cy + Math.sin(a) * (R + 8)}" r="2.6" fill="${p.trimDark}"/>`
  }).join('')
  return `
    <defs>
      <clipPath id="${id}-ph"><circle cx="${cx}" cy="${cy}" r="${R}"/></clipPath>
      <linearGradient id="${id}-sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${sea.deep}"/><stop offset="1" stop-color="${sea.mid}"/></linearGradient>
    </defs>
    <circle cx="${cx}" cy="${cy}" r="${R + 22}" fill="#000" opacity=".25"/>
    <circle cx="${cx}" cy="${cy}" r="${R + 15}" fill="${p.trim}"/>
    <circle cx="${cx}" cy="${cy}" r="${R + 15}" fill="none" stroke="${p.trimDark}" stroke-width="2"/>
    ${bolts}
    <g clip-path="url(#${id}-ph)">
      <rect x="${cx - R}" y="${cy - R}" width="${R * 2}" height="${R * 2}" fill="url(#${id}-sky)"/>
      ${stars}
      <circle cx="${cx + R * 0.35}" cy="${cy - R * 0.35}" r="${R * 0.16}" fill="#f6efd9"/>
      <circle cx="${cx + R * 0.35}" cy="${cy - R * 0.35}" r="${R * 0.3}" fill="#f6efd9" opacity=".08"/>
      <rect x="${cx - R}" y="${hz}" width="${R * 2}" height="${R}" fill="${sea.deep}"/>
      <path d="M${cx + R * 0.35 - 4} ${hz + 2} h8 l2 30 h-12z" fill="#f6efd9" opacity=".12"/>
      ${waves}
      <path d="M${cx - R * 0.7} ${cy - R * 0.4} A${R * 0.85} ${R * 0.85} 0 0 1 ${cx - R * 0.1} ${cy - R * 0.8}" stroke="#fff" stroke-width="3" fill="none" opacity=".12" stroke-linecap="round"/>
    </g>
    <circle cx="${cx}" cy="${cy}" r="${R}" fill="none" stroke="${p.trimDark}" stroke-width="3"/>`
}

function lantern(id: string, x: number, top: number, y: number, p: Palette) {
  return `
    <defs><radialGradient id="${id}-glow"><stop offset="0" stop-color="${p.light}" stop-opacity="${p.glow}"/><stop offset="1" stop-color="${p.light}" stop-opacity="0"/></radialGradient></defs>
    <circle cx="${x}" cy="${y + 14}" r="190" fill="url(#${id}-glow)"/>
    <path d="M${x} ${top} V${y - 16}" stroke="${p.trimDark}" stroke-width="2" stroke-dasharray="3 2"/>
    <path d="M${x - 10} ${y - 6} Q${x} ${y - 20} ${x + 10} ${y - 6}Z" fill="${p.trim}"/>
    <rect x="${x - 11}" y="${y - 6}" width="22" height="30" rx="4" fill="${p.light}"/>
    <rect x="${x - 11}" y="${y - 6}" width="22" height="30" rx="4" fill="none" stroke="${p.trimDark}" stroke-width="2.5"/>
    <path d="M${x} ${y - 6} v30" stroke="${p.trimDark}" stroke-width="2"/>
    <ellipse cx="${x}" cy="${y + 10}" rx="3" ry="6" fill="#fff" opacity=".8"/>
    <rect x="${x - 13}" y="${y + 23}" width="26" height="5" rx="2" fill="${p.trim}"/>`
}

/** Everything on the back wall, in a 390 × 560 box (floor below it). */
function interior(id: string, o: CabinOptions, p: Palette, r: () => number) {
  const blanket = o.blanket ?? '#7fd6cc'
  const crew = (o.crew ?? []).slice(0, 8)
  const board = `
    <rect x="26" y="286" width="136" height="86" rx="4" fill="${p.trimDark}"/>
    <rect x="30" y="290" width="128" height="78" rx="3" fill="#2a2620" opacity=".85"/>
    ${Array.from({ length: 8 }, (_, i) => {
      const x = 36 + (i % 4) * 30.5, y = 297 + Math.floor(i / 4) * 34
      return crew[i]
        ? `<g transform="translate(${x} ${y})">${crew[i]}</g>`
        : `<circle cx="${x + 13}" cy="${y + 13}" r="12" fill="none" stroke="${p.trim}" stroke-opacity=".25" stroke-dasharray="2 3"/>`
    }).join('')}
    <circle cx="94" cy="288" r="2.5" fill="${p.trim}"/>`
  const shelf = `
    <rect x="246" y="330" width="132" height="8" rx="2" fill="${p.beam}"/>
    <path d="M256 338 l10 14 M368 338 l-10 14" stroke="${p.beam}" stroke-width="4"/>
    <path d="M258 330 v-26 q0 -6 6 -6 h12 q6 0 6 6 v26z" fill="#9fd3c7" opacity=".55"/>
    <circle cx="266" cy="318" r="3" fill="#cfeee6"/><circle cx="274" cy="322" r="2.4" fill="#e6c48a"/><circle cx="270" cy="310" r="2" fill="#b9a6e0"/>
    <path d="M296 330 L304 312 L312 330Z" fill="#e8d6b4"/><path d="M304 330 L304 314" stroke="#b49a72"/>
    <path d="M326 330 v-14 q0 -4 3 -6 v-8 h6 v8 q3 2 3 6 v14z" fill="${blanket}" opacity=".7"/>
    <ellipse cx="358" cy="324" rx="10" ry="6" fill="#d7a3b8"/><path d="M352 322 q6 -6 12 0" stroke="#fff" opacity=".4" fill="none"/>`
  const note = `
    <g transform="translate(0 -18) rotate(3 310 420)">
      <rect x="262" y="384" width="96" height="70" fill="${p.paper}"/>
      ${[398, 408, 418, 428, 438].map((y, i) => `<path d="M270 ${y} h${i === 4 ? 44 : 78}" stroke="#8c7d64" stroke-width="1.2" opacity=".55"/>`).join('')}
      <circle cx="310" cy="388" r="3" fill="#c0504d"/>
    </g>`
  const bunk = `
    <rect x="10" y="430" width="186" height="130" fill="#000" opacity=".2"/>
    <rect x="12" y="420" width="12" height="140" fill="${p.beam}"/>
    <rect x="182" y="440" width="12" height="120" fill="${p.beam}"/>
    <rect x="22" y="470" width="164" height="24" rx="6" fill="#d9cfbb"/>
    <ellipse cx="50" cy="466" rx="24" ry="11" fill="#eee6d4"/>
    <path d="M72 462 Q130 452 186 470 L186 496 L68 496Z" fill="${blanket}"/>
    ${[90, 112, 134, 156].map((x) => `<path d="M${x} ${458 + (x - 72) * 0.05} V496" stroke="${'#000'}" stroke-opacity=".12" stroke-width="5"/>`).join('')}
    <rect x="12" y="494" width="182" height="26" fill="${p.wall[2]}"/>
    <path d="M12 494 h182" stroke="${p.trim}" stroke-width="3"/>
    <rect x="24" y="524" width="76" height="30" rx="2" fill="${p.wall[0]}" stroke="${p.seam}"/>
    <rect x="106" y="524" width="76" height="30" rx="2" fill="${p.wall[0]}" stroke="${p.seam}"/>
    <circle cx="62" cy="539" r="3" fill="${p.trim}"/><circle cx="144" cy="539" r="3" fill="${p.trim}"/>`
  const desk = `
    <rect x="222" y="470" width="160" height="12" rx="2" fill="${p.beam}"/>
    <rect x="230" y="482" width="10" height="78" fill="${p.beam}"/><rect x="364" y="482" width="10" height="78" fill="${p.beam}"/>
    <rect x="244" y="482" width="110" height="26" fill="${p.wall[3]}" stroke="${p.seam}"/>
    <circle cx="299" cy="495" r="2.5" fill="${p.trim}"/>
    <path d="M246 470 l6 -14 h34 l-4 14z" fill="${p.paper}"/><path d="M286 470 l4 -14 h34 l6 14z" fill="${shade(p.paper)}"/>
    <path d="M254 462 h26 M292 462 h26" stroke="#8c7d64" stroke-width="1" opacity=".5"/>
    <rect x="336" y="446" width="10" height="24" rx="2" fill="#f2ead8"/>
    <path d="M341 446 q-3 -7 0 -12 q3 5 0 12" fill="${p.light}"/>
    <circle cx="341" cy="440" r="16" fill="${p.light}" opacity=".18"/>
    <rect x="356" y="460" width="14" height="10" rx="3" fill="#24303d"/>
    <rect x="230" y="456" width="12" height="14" rx="2" fill="#2b3a4a"/>`
  return `
    ${planks(r, 0, W, 34, FLOOR, 30, p.wall, p.seam)}
    <defs><linearGradient id="${id}-curve" x1="0" x2="1"><stop offset="0" stop-color="#000" stop-opacity=".45"/><stop offset=".18" stop-color="#000" stop-opacity="0"/><stop offset=".82" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity=".45"/></linearGradient></defs>
    <rect x="0" y="0" width="${W}" height="${FLOOR}" fill="url(#${id}-curve)"/>
    <path d="M6 34 Q46 300 20 ${FLOOR}" stroke="${p.beam}" stroke-width="16" fill="none"/>
    <path d="M384 34 Q344 300 370 ${FLOOR}" stroke="${p.beam}" stroke-width="16" fill="none"/>
    <rect x="0" y="0" width="${W}" height="36" fill="${p.beam}"/>
    ${[30, 110, 190, 270, 350].map((x) => `<rect x="${x}" y="30" width="18" height="16" fill="${p.beam}"/><rect x="${x}" y="44" width="18" height="2" fill="#000" opacity=".3"/>`).join('')}
    ${board}
    ${shelf}
    ${note}
    ${porthole(id, 210, 190, 62, p, o.sea, r)}
    ${lantern(id, 96, 36, 140, p)}
    ${bunk}
    ${desk}`
}

function shade(hex: string) {
  const n = parseInt(hex.slice(1), 16)
  const ch = (v: number) => Math.round(v * 0.9).toString(16).padStart(2, '0')
  return `#${ch((n >> 16) & 255)}${ch((n >> 8) & 255)}${ch(n & 255)}`
}

function floor(r: () => number, p: Palette, blanket: string) {
  return `
    ${planks(r, 0, W, FLOOR, 700, 26, p.floor, p.seam)}
    <ellipse cx="200" cy="628" rx="128" ry="30" fill="${blanket}" opacity=".55"/>
    <ellipse cx="200" cy="628" rx="112" ry="23" fill="none" stroke="${p.paper}" stroke-opacity=".35" stroke-width="3" stroke-dasharray="6 5"/>`
}

/** The Cabin as an SVG string, 390 × 700. `id` must be unique on the page. */
export function cabinSvg(o: CabinOptions, { id = 'cabin', seed = 7 } = {}): string {
  const p = PALETTES[o.wood]
  const r = rng(seed)
  const blanket = o.blanket ?? '#7fd6cc'
  const vignette = `<defs><radialGradient id="${id}-vig" cx="50%" cy="45%" r="75%"><stop offset=".55" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity=".55"/></radialGradient></defs>
    <rect width="${W}" height="700" fill="url(#${id}-vig)"/>`
  const body = `${interior(id, o, p, r)}${floor(r, p, blanket)}`
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} 700" width="${W}" height="700" role="img" aria-label="Cabin">${body}${vignette}</svg>`
}
