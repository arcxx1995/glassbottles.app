// Member avatars: a sea creature built from drawn parts. No uploads, ever, so an
// avatar can never be a photo, a face, or a link to who someone is.
//
// Pure, with no DOM, so tests and scripts can run it. Output is built only from
// the spec's enum values and the constants below, never user text.
//
// Every species draws into a 120 × 120 box and names where a hat sits and where
// a scarf ties, so any part fits any creature.

export const SPECIES = ['otter', 'seal', 'heron', 'puffin', 'crab', 'octopus', 'turtle', 'walrus'] as const
export const EYES = ['dot', 'shine', 'sleepy', 'happy'] as const
export const HATS = ['none', 'beanie', 'souwester', 'captain', 'bucket', 'beret', 'shells'] as const
export const NECKS = ['none', 'scarf', 'bandana', 'bowtie', 'collar', 'necklace'] as const
export const ACCENTS = {
  seafoam: '#7fd6cc', coral: '#f0a08a', butter: '#f2d27c', lilac: '#b9a6e0',
  sky: '#8fc1e8', rose: '#eea3bf', sage: '#a9c79a', rust: '#d08a5a',
} as const

export type Species = (typeof SPECIES)[number]
export type Eyes = (typeof EYES)[number]
export type Hat = (typeof HATS)[number]
export type Neck = (typeof NECKS)[number]
export type Accent = keyof typeof ACCENTS

export interface AvatarSpec {
  species: Species
  coat: number // index into the species' COATS, 0–3
  eyes: Eyes
  hat: Hat
  neck: Neck
  accent: Accent
  blush: boolean
}

interface Coat { base: string; dark: string; light: string; extra?: string }

/** Four coats per species. extra = a second colour some species use (beak, shell). */
export const COATS: Record<Species, Coat[]> = {
  otter: [
    { base: '#8a6a4f', dark: '#5e4532', light: '#dcc6a6' },
    { base: '#6b4a38', dark: '#45301f', light: '#c9a98a' },
    { base: '#b8956c', dark: '#7e6347', light: '#efe0c6' },
    { base: '#8a8580', dark: '#5c5853', light: '#d8d3cb' },
  ],
  seal: [
    { base: '#8e9aa3', dark: '#5d6973', light: '#c9d1d6' },
    { base: '#5a6470', dark: '#3a414b', light: '#9aa4ae' },
    { base: '#c4c0b4', dark: '#8d897e', light: '#ebe8df' },
    { base: '#7d6a5a', dark: '#53463b', light: '#b9a796' },
  ],
  heron: [
    { base: '#9aa8b3', dark: '#5e6c78', light: '#eef1f3', extra: '#e0b85a' },
    { base: '#e9e8e2', dark: '#a9a89f', light: '#ffffff', extra: '#2b2b2b' },
    { base: '#6f7d8a', dark: '#454f59', light: '#d3d9de', extra: '#d9a64a' },
    { base: '#a59bb0', dark: '#6c6378', light: '#ece6f1', extra: '#e3b866' },
  ],
  puffin: [
    { base: '#26282e', dark: '#141519', light: '#f2efe8', extra: '#e8743b' },
    { base: '#3b3550', dark: '#25213a', light: '#f1ecf4', extra: '#ee8a52' },
    { base: '#3b4652', dark: '#252d36', light: '#eef2f4', extra: '#e9703f' },
    { base: '#4a3a32', dark: '#2e241f', light: '#f4ede4', extra: '#e57d3a' },
  ],
  crab: [
    { base: '#d0674e', dark: '#94402f', light: '#f0a38c' },
    { base: '#e78a6b', dark: '#a85a41', light: '#f8c0a8' },
    { base: '#5f8fb0', dark: '#3b6481', light: '#a9cbe0' },
    { base: '#c9a46e', dark: '#8f7246', light: '#ead3ad' },
  ],
  octopus: [
    { base: '#a58fc4', dark: '#6f5a92', light: '#d8cbe8' },
    { base: '#e5907d', dark: '#a85d4c', light: '#f6c6ba' },
    { base: '#6fb3b0', dark: '#45807d', light: '#b4dcd9' },
    { base: '#d98aa6', dark: '#9c5672', light: '#f1c3d3' },
  ],
  turtle: [
    { base: '#8bb07a', dark: '#56794b', light: '#cfe0b8', extra: '#7a5a3a' },
    { base: '#a0a36a', dark: '#6b6d41', light: '#d8d9ae', extra: '#5f4a32' },
    { base: '#6fa59a', dark: '#467166', light: '#bcdcd4', extra: '#6c5338' },
    { base: '#b8a679', dark: '#7f704c', light: '#e5dabb', extra: '#8a6640' },
  ],
  walrus: [
    { base: '#9c7a62', dark: '#6a5040', light: '#dcc3a9' },
    { base: '#b88b7a', dark: '#7f5b4e', light: '#ecc9bb' },
    { base: '#8f8680', dark: '#605954', light: '#d3cbc5' },
    { base: '#6e5646', dark: '#47372c', light: '#b9a08d' },
  ],
}

const INK = '#1c1a1f'

/** Mix a #rrggbb colour toward black (t < 0) or white (t > 0). */
export function shade(hex: string, t: number): string {
  const n = parseInt(hex.slice(1), 16)
  const to = t < 0 ? 0 : 255
  const k = Math.abs(t)
  const ch = (v: number) => Math.round(v + (to - v) * k).toString(16).padStart(2, '0')
  return `#${ch((n >> 16) & 255)}${ch((n >> 8) & 255)}${ch(n & 255)}`
}

interface Anchor { x: number; y: number; w: number }
interface Drawn {
  back: string // behind everything (shell, tentacles)
  body: string
  face: string // drawn after eyes would hide it, before hat
  eyes: [number, number, number] // left x, right x, y
  eyeSize: number
  sclera?: boolean
  hat: Anchor
  neck: Anchor
}

function species(s: Species, c: Coat): Drawn {
  switch (s) {
    case 'otter':
      return {
        back: '',
        body: `<path d="M20 120 Q22 92 60 89 Q98 92 100 120Z" fill="${c.base}"/>
          <path d="M44 120 Q46 98 60 96 Q74 98 76 120Z" fill="${c.light}" opacity=".7"/>
          <circle cx="37" cy="38" r="7.5" fill="${c.base}"/><circle cx="37" cy="38" r="3.8" fill="${c.dark}"/>
          <circle cx="83" cy="38" r="7.5" fill="${c.base}"/><circle cx="83" cy="38" r="3.8" fill="${c.dark}"/>
          <ellipse cx="60" cy="58" rx="27" ry="25" fill="${c.base}"/>`,
        face: `<ellipse cx="60" cy="69" rx="14.5" ry="10.5" fill="${c.light}"/>
          <ellipse cx="60" cy="63.5" rx="5.2" ry="3.6" fill="${c.dark}"/>
          <path d="M60 66.5 V69 M55.5 70 Q60 73.5 64.5 70" stroke="${c.dark}" stroke-width="1.4" fill="none" stroke-linecap="round"/>
          ${dots(c.dark, [[51, 68], [49.5, 71.5], [69, 68], [70.5, 71.5]])}`,
        eyes: [49, 71, 55], eyeSize: 3.3,
        hat: { x: 60, y: 37, w: 50 }, neck: { x: 60, y: 92, w: 58 },
      }
    case 'seal':
      return {
        back: '',
        body: `<path d="M18 120 Q20 90 60 87 Q100 90 102 120Z" fill="${c.base}"/>
          <path d="M35 64 Q33 88 28 100 L92 100 Q87 88 85 64Z" fill="${c.base}"/>
          <ellipse cx="60" cy="56" rx="28" ry="27" fill="${c.base}"/>
          ${dots(c.dark, [[40, 44], [78, 40], [84, 60], [36, 70], [74, 92], [44, 104]], 1.6, 0.35)}`,
        face: `<circle cx="54" cy="68" r="7.5" fill="${c.light}"/><circle cx="66" cy="68" r="7.5" fill="${c.light}"/>
          <path d="M56 61 Q60 59 64 61 Q61 65.5 60 65.5 Q59 65.5 56 61Z" fill="${INK}"/>
          <path d="M60 65.5 V68.5" stroke="${INK}" stroke-width="1.2" stroke-linecap="round"/>
          ${dots(c.dark, [[51, 67], [53, 70.5], [69, 67], [67, 70.5]])}`,
        eyes: [48, 72, 54], eyeSize: 4.2,
        hat: { x: 60, y: 33, w: 52 }, neck: { x: 60, y: 95, w: 64 },
      }
    case 'heron':
      return {
        back: `<path d="M44 46 Q30 40 20 46 Q30 42 42 50Z" fill="${c.dark}"/>`,
        body: `<path d="M50 66 Q48 92 30 120 L90 120 Q72 92 70 66Z" fill="${c.base}"/>
          <path d="M56 80 Q55 100 52 120 L68 120 Q65 100 64 80Z" fill="${c.light}" opacity=".8"/>
          ${[88, 98, 108].map((y) => `<path d="M56 ${y} l4 3 l4 -3" stroke="${c.dark}" stroke-width="1" fill="none" opacity=".5"/>`).join('')}
          <ellipse cx="60" cy="53" rx="23" ry="22" fill="${c.light}"/>
          <path d="M41 49 Q50 43 60 45 Q50 47 43 54Z" fill="${c.dark}"/>`,
        face: `<path d="M63 59 L104 69 L63 65.5Z" fill="${c.extra}"/>
          <path d="M63 62.4 L104 69" stroke="${shade(c.extra!, -0.35)}" stroke-width=".9"/>`,
        eyes: [52, 67, 52], eyeSize: 3.2,
        hat: { x: 60, y: 33, w: 46 }, neck: { x: 60, y: 84, w: 32 },
      }
    case 'puffin':
      return {
        back: '',
        body: `<path d="M20 120 Q22 92 60 88 Q98 92 100 120Z" fill="${c.base}"/>
          <path d="M42 120 Q44 96 60 94 Q76 96 78 120Z" fill="${c.light}"/>
          <circle cx="60" cy="56" r="27" fill="${c.base}"/>
          <ellipse cx="60" cy="62" rx="21" ry="17.5" fill="${c.light}"/>`,
        face: `<path d="M49 62 Q60 55 71 62 L60 81Z" fill="${c.extra}"/>
          <path d="M49.5 62 Q60 55.5 70.5 62 L68.5 65.5 Q60 60.5 51.5 65.5Z" fill="#59626e"/>
          <path d="M52.5 69 Q60 65 67.5 69" stroke="#f3c454" stroke-width="1.8" fill="none"/>
          <path d="M55.5 74.5 Q60 72 64.5 74.5" stroke="${shade(c.extra!, -0.25)}" stroke-width="1.2" fill="none"/>
          <path d="M45 51 l3 -4 l3 4Z M69 51 l3 -4 l3 4Z" fill="#59626e"/>`,
        eyes: [48, 72, 55], eyeSize: 3, sclera: false,
        hat: { x: 60, y: 32, w: 50 }, neck: { x: 60, y: 92, w: 58 },
      }
    case 'crab':
      return {
        back: `<path d="M30 84 Q16 80 14 66" stroke="${c.base}" stroke-width="6" fill="none" stroke-linecap="round"/>
          <path d="M90 84 Q104 80 106 66" stroke="${c.base}" stroke-width="6" fill="none" stroke-linecap="round"/>
          ${claw(14, 58, c, false)}${claw(106, 58, c, true)}
          ${[92, 99, 106].map((y, i) => `<path d="M${30 - i * 2} ${y} l-${12 - i * 2} ${6 + i * 2}" stroke="${c.dark}" stroke-width="4" stroke-linecap="round"/><path d="M${90 + i * 2} ${y} l${12 - i * 2} ${6 + i * 2}" stroke="${c.dark}" stroke-width="4" stroke-linecap="round"/>`).join('')}
          <path d="M50 60 Q46 50 41 40 M70 60 Q74 50 79 40" stroke="${c.base}" stroke-width="4.5" fill="none" stroke-linecap="round"/>`,
        body: `<ellipse cx="60" cy="82" rx="36" ry="26" fill="${c.base}"/>
          <path d="M28 76 Q60 58 92 76" stroke="${c.light}" stroke-width="3" fill="none" opacity=".55" stroke-linecap="round"/>
          ${dots(c.dark, [[44, 74], [76, 74], [60, 69]], 2.2, 0.35)}`,
        face: `<path d="M53 90 Q60 95 67 90" stroke="${c.dark}" stroke-width="1.8" fill="none" stroke-linecap="round"/>`,
        eyes: [41, 79, 38], eyeSize: 3.2, sclera: true,
        hat: { x: 60, y: 60, w: 34 }, neck: { x: 60, y: 101, w: 52 },
      }
    case 'octopus':
      return {
        // Six soft arms: each leaves the mantle, swells out and curls up at the tip.
        back: [[-1, 24, 104], [-1, 38, 116], [-1, 52, 122], [1, 68, 122], [1, 82, 116], [1, 96, 104]]
          .map(([d, x, y]) => {
            const x0 = 60 + (x - 60) * 0.4
            return `<path d="M${x0} 70 C${x0 + d * 4} 92 ${x - d * 12} ${y - 6} ${x} ${y - 2} q${d * 7} -1 ${d * 5} -9" stroke="${c.base}" stroke-width="10" fill="none" stroke-linecap="round"/>`
          })
          .join(''),
        body: `<path d="M31 66 Q29 22 60 21 Q91 22 89 66 Q89 78 60 80 Q31 78 31 66Z" fill="${c.base}"/>
          ${dots(c.light, [[46, 34], [70, 30], [78, 44], [40, 48]], 2.8, 0.6)}`,
        face: `<path d="M55 70 Q60 74 65 70" stroke="${c.dark}" stroke-width="1.6" fill="none" stroke-linecap="round"/>`,
        eyes: [48, 72, 58], eyeSize: 3.6,
        hat: { x: 60, y: 24, w: 52 }, neck: { x: 60, y: 82, w: 54 },
      }
    case 'turtle':
      return {
        back: `<ellipse cx="60" cy="114" rx="48" ry="28" fill="${c.extra}"/>
          <ellipse cx="60" cy="114" rx="48" ry="28" fill="none" stroke="${shade(c.extra!, 0.3)}" stroke-width="3"/>
          <path d="M42 96 L50 90 L70 90 L78 96 L70 104 L50 104Z M22 108 L36 100 M98 108 L84 100 M42 96 L30 92 M78 96 L90 92" stroke="${shade(c.extra!, -0.35)}" stroke-width="2" fill="none"/>`,
        body: `<path d="M47 68 Q45 88 42 100 L78 100 Q75 88 73 68Z" fill="${c.base}"/>
          <ellipse cx="60" cy="56" rx="23" ry="21" fill="${c.base}"/>
          ${dots(c.dark, [[44, 46], [76, 46], [52, 38], [69, 38], [48, 84], [72, 86]], 1.7, 0.4)}`,
        face: `<path d="M47 66 Q60 73 73 66" stroke="${c.dark}" stroke-width="1.7" fill="none" stroke-linecap="round"/>
          <path d="M58.5 60 h3" stroke="${c.dark}" stroke-width="1.4" stroke-linecap="round"/>`,
        eyes: [50, 70, 54], eyeSize: 3.2,
        hat: { x: 60, y: 37, w: 42 }, neck: { x: 60, y: 88, w: 46 },
      }
    case 'walrus':
      return {
        back: '',
        body: `<path d="M16 120 Q18 90 60 86 Q102 90 104 120Z" fill="${c.base}"/>
          <ellipse cx="60" cy="58" rx="29" ry="26" fill="${c.base}"/>
          <path d="M40 92 Q60 98 80 92" stroke="${c.dark}" stroke-width="1.4" fill="none" opacity=".4"/>`,
        face: `<path d="M51 76 Q49 90 52 98 Q54 90 55.5 77Z M69 76 Q71 90 68 98 Q66 90 64.5 77Z" fill="#f3ead6" stroke="#cfc3a8" stroke-width=".8"/>
          <circle cx="51.5" cy="70" r="10" fill="${c.light}"/><circle cx="68.5" cy="70" r="10" fill="${c.light}"/>
          <ellipse cx="60" cy="63.5" rx="4.5" ry="3" fill="${c.dark}"/>
          ${dots(c.dark, [[46, 69], [50, 73], [55, 71], [65, 71], [70, 73], [74, 69], [48, 76], [72, 76]], 1)}`,
        eyes: [47, 73, 53], eyeSize: 2.7,
        hat: { x: 60, y: 35, w: 54 }, neck: { x: 60, y: 101, w: 66 },
      }
  }
}

function dots(fill: string, pts: number[][], r = 0.9, opacity = 1) {
  return pts.map(([x, y]) => `<circle cx="${x}" cy="${y}" r="${r}" fill="${fill}" opacity="${opacity}"/>`).join('')
}

function claw(x: number, y: number, c: Coat, flip: boolean) {
  const f = flip ? -1 : 1
  return `<g transform="translate(${x} ${y}) scale(${f} 1)">
    <path d="M-8 6 Q-12 -10 0 -14 Q6 -15 9 -9 L1 -4 L10 0 Q10 10 0 12 Q-7 12 -8 6Z" fill="${c.base}"/>
    <path d="M-4 -6 Q-2 -11 3 -11" stroke="${c.light}" stroke-width="1.6" fill="none" opacity=".6" stroke-linecap="round"/>
  </g>`
}

function eye(x: number, y: number, s: number, style: Eyes, sclera: boolean) {
  const white = sclera ? `<circle cx="${x}" cy="${y}" r="${s * 1.9}" fill="#fbf8f1" stroke="${INK}" stroke-width=".8"/>` : ''
  switch (style) {
    case 'dot':
      return `${white}<circle cx="${x}" cy="${y}" r="${s}" fill="${INK}"/><circle cx="${x + s * 0.35}" cy="${y - s * 0.35}" r="${s * 0.32}" fill="#fff"/>`
    case 'shine':
      return `${white}<circle cx="${x}" cy="${y}" r="${s * 1.35}" fill="${INK}"/><circle cx="${x + s * 0.45}" cy="${y - s * 0.45}" r="${s * 0.5}" fill="#fff"/><circle cx="${x - s * 0.5}" cy="${y + s * 0.5}" r="${s * 0.22}" fill="#fff"/>`
    case 'sleepy':
      return `${white}<path d="M${x - s * 1.2} ${y - s * 0.2} Q${x} ${y + s * 1.1} ${x + s * 1.2} ${y - s * 0.2}" stroke="${INK}" stroke-width="1.8" fill="none" stroke-linecap="round"/><path d="M${x - s * 1.2} ${y - s * 0.2} l-${s * 0.5} ${s * 0.45} M${x + s * 1.2} ${y - s * 0.2} l${s * 0.5} ${s * 0.45}" stroke="${INK}" stroke-width="1.2" stroke-linecap="round"/>`
    case 'happy':
      return `${white}<path d="M${x - s * 1.2} ${y + s * 0.4} Q${x} ${y - s * 1.3} ${x + s * 1.2} ${y + s * 0.4}" stroke="${INK}" stroke-width="1.8" fill="none" stroke-linecap="round"/>`
  }
}

/** Hats are drawn 50 wide, sitting on (0, 0), growing upward. */
function hat(style: Hat, a: Anchor, col: string) {
  const d = shade(col, -0.28)
  const l = shade(col, 0.35)
  let g = ''
  switch (style) {
    case 'none': return ''
    case 'beanie':
      g = `<path d="M-23 3 Q-25 -27 0 -28 Q25 -27 23 3Z" fill="${col}"/>
        <rect x="-26" y="-3" width="52" height="10" rx="4" fill="${d}"/>
        ${[-18, -10, -2, 6, 14].map((x) => `<path d="M${x + 2} -1 v6" stroke="${col}" stroke-width="1.2"/>`).join('')}
        <circle cx="0" cy="-30" r="7" fill="${l}"/>`
      break
    case 'souwester':
      g = `<path d="M-18 0 Q-20 -24 0 -25 Q20 -24 18 0Z" fill="${col}"/>
        <path d="M-35 3 Q0 -6 35 3 Q31 12 0 10 Q-31 12 -35 3Z" fill="${d}"/>
        <path d="M0 -25 V-2" stroke="${d}" stroke-width="1.2"/>`
      break
    case 'captain':
      g = `<path d="M-25 -6 Q-28 -22 0 -25 Q28 -22 25 -6Z" fill="#eeeae0"/>
        <rect x="-24" y="-9" width="48" height="9" rx="2" fill="#23304a"/>
        <path d="M-21 0 Q0 11 21 0 Q0 5 -21 0Z" fill="#141a27"/>
        <circle cx="0" cy="-4.5" r="3.2" fill="${col}"/>`
      break
    case 'bucket':
      g = `<path d="M-19 -4 L-15 -18 Q0 -22 15 -18 L19 -4Z" fill="${col}"/>
        <path d="M-30 2 Q0 -9 30 2 L26 8 Q0 1 -26 8Z" fill="${d}"/>
        <path d="M-17.5 -8 Q0 -11 17.5 -8" stroke="${l}" stroke-width="1.4" fill="none"/>`
      break
    case 'beret':
      g = `<ellipse cx="4" cy="-8" rx="29" ry="11" transform="rotate(-8 4 -8)" fill="${col}"/>
        <path d="M-22 -2 Q0 4 24 -4" stroke="${d}" stroke-width="2.5" fill="none" stroke-linecap="round"/>
        <path d="M7 -18 l2 -5" stroke="${d}" stroke-width="2.4" stroke-linecap="round"/>`
      break
    case 'shells':
      g = `<path d="M-24 0 Q0 -8 24 0" stroke="#5f8a5b" stroke-width="3" fill="none" stroke-linecap="round"/>
        ${scallop(-15, -4, 0.8, col)}${scallop(0, -8, 1, l)}${scallop(15, -4, 0.8, col)}`
      break
  }
  return `<g transform="translate(${a.x} ${a.y}) scale(${a.w / 50})">${g}</g>`
}

function scallop(x: number, y: number, k: number, col: string) {
  return `<g transform="translate(${x} ${y}) scale(${k})">
    <path d="M0 4 L-9 -6 Q0 -14 9 -6Z" fill="${col}" stroke="${shade(col, -0.3)}" stroke-width=".8"/>
    ${[-5, 0, 5].map((dx) => `<path d="M0 4 L${dx} -9" stroke="${shade(col, -0.3)}" stroke-width=".6"/>`).join('')}
  </g>`
}

/** Neckwear is drawn 50 wide, centred on (0, 0). */
function neck(style: Neck, a: Anchor, col: string) {
  const d = shade(col, -0.28)
  let g = ''
  switch (style) {
    case 'none': return ''
    case 'scarf':
      g = `<path d="M-26 -5 Q0 4 26 -5 L27 5 Q0 14 -27 5Z" fill="${col}"/>
        <path d="M9 6 L17 25 L9 27 L4 8Z" fill="${d}"/>
        <path d="M-14 0 V9 M-4 2 V11" stroke="${d}" stroke-width="2"/>`
      break
    case 'bandana':
      g = `<path d="M-25 -4 Q0 4 25 -4 L0 19Z" fill="${col}"/>
        ${dots('#fbf8f1', [[-10, 1], [0, 6], [10, 1], [-3, 13], [5, 12]], 1.1, 0.8)}`
      break
    case 'bowtie':
      g = `<path d="M0 0 L-13 -8 L-13 8Z M0 0 L13 -8 L13 8Z" fill="${col}"/><circle r="3.4" fill="${d}"/>`
      break
    case 'collar':
      g = `<path d="M-27 -6 Q0 5 27 -6 L27 7 Q0 18 -27 7Z" fill="${col}"/>
        ${[-20, -12, -4, 4, 12, 20].map((x) => `<path d="M${x} ${-2 + Math.abs(x) * -0.1} v10" stroke="${d}" stroke-width="1.4"/>`).join('')}`
      break
    case 'necklace':
      g = `<path d="M-24 -6 Q0 12 24 -6" stroke="#cdbf9e" stroke-width="1.2" fill="none"/>
        ${dots(col, [[-17, 0], [-9, 4], [9, 4], [17, 0]], 1.8)}${scallop(0, 9, 0.75, col)}`
      break
  }
  return `<g transform="translate(${a.x} ${a.y}) scale(${a.w / 50})">${g}</g>`
}

/**
 * The avatar as an SVG string. `id` must be unique on the page (it names the
 * badge's clip path). badge = round night-sea medallion behind the creature.
 */
export function avatarSvg(spec: AvatarSpec, { id = 'av', badge = true, size = 120 } = {}): string {
  const c = COATS[spec.species][spec.coat] ?? COATS[spec.species][0]
  const d = species(spec.species, c)
  const col = ACCENTS[spec.accent]
  const [lx, rx, ey] = d.eyes
  const s = d.eyeSize
  const blush = spec.blush
    ? `<ellipse cx="${lx - 2}" cy="${ey + s * 2.6}" rx="${s * 1.3}" ry="${s * 0.7}" fill="#f08f8f" opacity=".35"/>
       <ellipse cx="${rx + 2}" cy="${ey + s * 2.6}" rx="${s * 1.3}" ry="${s * 0.7}" fill="#f08f8f" opacity=".35"/>`
    : ''
  const art = `${d.back}${d.body}${eye(lx, ey, s, spec.eyes, !!d.sclera)}${eye(rx, ey, s, spec.eyes, !!d.sclera)}${d.face}${blush}${neck(spec.neck, d.neck, col)}${hat(spec.hat, d.hat, col)}`
  const inner = badge
    ? `<defs><clipPath id="${id}-c"><circle cx="60" cy="60" r="58"/></clipPath>
         <radialGradient id="${id}-g" cx="50%" cy="35%" r="70%"><stop offset="0" stop-color="#1d3a55"/><stop offset="1" stop-color="#0a1628"/></radialGradient></defs>
       <circle cx="60" cy="60" r="58" fill="url(#${id}-g)"/>
       <g clip-path="url(#${id}-c)">${art}</g>
       <circle cx="60" cy="60" r="57.5" fill="none" stroke="${col}" stroke-opacity=".5" stroke-width="1.5"/>`
    : art
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 120" width="${size}" height="${size}" role="img" aria-label="${spec.species} avatar">${inner}</svg>`
}

const pick = <T extends string>(list: readonly T[], v: unknown, fallback: T): T =>
  list.includes(v as T) ? (v as T) : fallback

/** Anything from the server or storage, made safe to draw: unknown values fall
 *  back to defaults, so nothing outside the part lists reaches the SVG. */
export function normalizeAvatar(x: unknown): AvatarSpec {
  const o = (x && typeof x === 'object' ? x : {}) as Record<string, unknown>
  const coat = typeof o.coat === 'number' && [0, 1, 2, 3].includes(o.coat) ? o.coat : 0
  return {
    species: pick(SPECIES, o.species, 'otter'),
    coat,
    eyes: pick(EYES, o.eyes, 'dot'),
    hat: pick(HATS, o.hat, 'none'),
    neck: pick(NECKS, o.neck, 'none'),
    accent: pick(Object.keys(ACCENTS) as Accent[], o.accent, 'seafoam'),
    blush: o.blush === true,
  }
}
