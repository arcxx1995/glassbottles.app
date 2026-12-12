// Sea Shanty sound (076): five instruments made with Web Audio, no files.
// Every note comes from one pentatonic scale (D minor pentatonic), so any
// pattern sounds fine together. Each row's step plays its own pitch, set by
// its position, so a row is a little tune, not one repeated note.
// Starts only on a tap; one player for the page; stop() on leave.

import { STEPS, hasStep } from './wave3'

export const BPM = 92
const SCALE = [0, 3, 5, 7, 10] // minor pentatonic, semitones
const ROOT = 62 // D4
const midiHz = (m: number) => 440 * 2 ** ((m - 69) / 12)
/** Pitch of a step for an instrument (pure, tested). */
export function stepPitch(instrument: number, step: number): number {
  const octave = [1, -1, 0, 0, -2][instrument] ?? 0
  const degree = (step * 3 + instrument) % SCALE.length
  return ROOT + octave * 12 + SCALE[degree]
}

let ctx: AudioContext | null = null
let timer: ReturnType<typeof setInterval> | null = null
let rows: { instrument: number; steps: number }[] = []
let step = 0
let onStep: ((i: number) => void) | null = null

function voice(c: AudioContext, instrument: number, at: number, pitch: number) {
  const out = c.createGain()
  out.connect(c.destination)
  const hz = midiHz(pitch)
  if (instrument === 1) {
    // rope drum: a short filtered noise thump
    const len = c.sampleRate * 0.15
    const buf = c.createBuffer(1, len, c.sampleRate)
    const d = buf.getChannelData(0)
    for (let i = 0; i < len; i++) d[i] = (Math.random() * 2 - 1) * (1 - i / len) ** 3
    const src = c.createBufferSource()
    const lp = c.createBiquadFilter()
    lp.type = 'lowpass'
    lp.frequency.value = 400
    src.buffer = buf
    src.connect(lp).connect(out)
    out.gain.value = 0.5
    src.start(at)
    return
  }
  const osc = c.createOscillator()
  osc.type = (['sine', 'triangle', 'sine', 'triangle', 'sawtooth'] as OscillatorType[])[instrument]
  osc.frequency.value = hz
  const decay = [1.2, 0.2, 0.9, 0.35, 0.5][instrument]
  const peak = [0.18, 0.4, 0.07, 0.16, 0.07][instrument]
  const attack = instrument === 2 ? 0.25 : 0.005 // the wave pad swells in
  out.gain.setValueAtTime(0.0001, at)
  out.gain.exponentialRampToValueAtTime(peak, at + attack)
  out.gain.exponentialRampToValueAtTime(0.0001, at + attack + decay)
  if (instrument === 0) {
    // bell buoy: add a bright partial
    const o2 = c.createOscillator()
    o2.frequency.value = hz * 2.76
    const g2 = c.createGain()
    g2.gain.setValueAtTime(0.05, at)
    g2.gain.exponentialRampToValueAtTime(0.0001, at + 0.6)
    o2.connect(g2).connect(c.destination)
    o2.start(at)
    o2.stop(at + 0.7)
  }
  osc.connect(out)
  osc.start(at)
  osc.stop(at + attack + decay + 0.05)
}

export function setPattern(next: { instrument: number; steps: number }[]) {
  rows = next
}

export function play(pattern: { instrument: number; steps: number }[], tick?: (i: number) => void) {
  stop()
  setPattern(pattern)
  onStep = tick ?? null
  ctx = ctx ?? new AudioContext()
  void ctx.resume()
  step = 0
  const every = 60_000 / BPM / 4 // sixteenth notes
  timer = setInterval(() => {
    const c = ctx!
    const at = c.currentTime + 0.05
    for (const r of rows) if (hasStep(r.steps, step)) voice(c, r.instrument, at, stepPitch(r.instrument, step))
    onStep?.(step)
    step = (step + 1) % STEPS
  }, every)
}

export function stop() {
  if (timer) clearInterval(timer)
  timer = null
  onStep?.(-1)
  onStep = null
}

export const isPlaying = () => timer !== null
