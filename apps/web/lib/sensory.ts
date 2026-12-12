// Sensory Kit (v3 Wave 1, free for everyone): reading font, text size,
// low-stimulus mode, read-aloud buttons. Kept on this device only.
// ponytail: per-device. Sync through member_profiles if people ask for it on
// a second device.

export type ReadFont = 'default' | 'atkinson' | 'lexend'
export interface SensoryPrefs {
  font: ReadFont
  /** 0.9–1.4: multiplies the root font size. */
  scale: number
  lowStim: boolean
  readAloud: boolean
  ambient: { rain: number; waves: number; wind: number; creak: number }
}

export const SENSORY_KEY = 'gb:sensory'
export const SENSORY_EVENT = 'gb:sensory'
export const DEFAULT_SENSORY: SensoryPrefs = {
  font: 'default',
  scale: 1,
  lowStim: false,
  readAloud: false,
  ambient: { rain: 0.5, waves: 0.6, wind: 0.2, creak: 0.15 },
}

const clamp = (v: unknown, lo: number, hi: number, d: number) =>
  typeof v === 'number' && Number.isFinite(v) ? Math.min(hi, Math.max(lo, v)) : d

/** Anything from storage, made safe. */
export function parseSensory(raw: string | null): SensoryPrefs {
  let o: Record<string, unknown> = {}
  try {
    o = raw ? (JSON.parse(raw) as Record<string, unknown>) : {}
  } catch {
    /* corrupt storage: defaults */
  }
  const a = (o.ambient ?? {}) as Record<string, unknown>
  const d = DEFAULT_SENSORY
  return {
    font: o.font === 'atkinson' || o.font === 'lexend' ? o.font : 'default',
    scale: clamp(o.scale, 0.9, 1.4, d.scale),
    lowStim: o.lowStim === true,
    readAloud: o.readAloud === true,
    ambient: {
      rain: clamp(a.rain, 0, 1, d.ambient.rain),
      waves: clamp(a.waves, 0, 1, d.ambient.waves),
      wind: clamp(a.wind, 0, 1, d.ambient.wind),
      creak: clamp(a.creak, 0, 1, d.ambient.creak),
    },
  }
}

export function loadSensory(): SensoryPrefs {
  try {
    return parseSensory(localStorage.getItem(SENSORY_KEY))
  } catch {
    return DEFAULT_SENSORY
  }
}

/** Paint the prefs onto <html>; globals.css does the rest. */
export function applySensory(p: SensoryPrefs, root: HTMLElement = document.documentElement) {
  if (p.font === 'default') delete root.dataset.readFont
  else root.dataset.readFont = p.font
  if (p.lowStim) root.dataset.lowstim = ''
  else delete root.dataset.lowstim
  root.style.setProperty('--text-scale', String(p.scale))
}

export function saveSensory(p: SensoryPrefs) {
  try {
    localStorage.setItem(SENSORY_KEY, JSON.stringify(p))
  } catch {
    /* blocked storage: applies for this visit only */
  }
  applySensory(p)
  window.dispatchEvent(new Event(SENSORY_EVENT))
}

/** The same as applySensory, as a tiny inline script that runs before paint. */
export const SENSORY_BOOT = `try{var s=JSON.parse(localStorage.getItem('${SENSORY_KEY}')||'{}'),r=document.documentElement;if(s.font==='atkinson'||s.font==='lexend')r.dataset.readFont=s.font;if(s.lowStim===true)r.dataset.lowstim='';if(typeof s.scale==='number'&&s.scale>=0.9&&s.scale<=1.4)r.style.setProperty('--text-scale',String(s.scale))}catch(e){}`
