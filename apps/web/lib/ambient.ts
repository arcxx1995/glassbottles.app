// Ambient sea sounds for the Sensory Kit: rain, waves, wind, hull creak, all
// made in the browser from noise (no files, no licences). One player for the
// whole app, so it keeps playing as you move between pages. Starts only on a
// tap (browsers require it); off by default.

type Layer = 'rain' | 'waves' | 'wind' | 'creak'
type Ctx = AudioContext

let ctx: Ctx | null = null
let master: GainNode | null = null
const gains: Partial<Record<Layer, GainNode>> = {}
let creakTimer: ReturnType<typeof setTimeout> | null = null
let playing = false
const listeners = new Set<(on: boolean) => void>()

function noise(c: Ctx, kind: 'pink' | 'brown', seconds = 4): AudioBuffer {
  const len = c.sampleRate * seconds
  const buf = c.createBuffer(1, len, c.sampleRate)
  const d = buf.getChannelData(0)
  let b0 = 0, b1 = 0, b2 = 0, last = 0
  for (let i = 0; i < len; i++) {
    const w = Math.random() * 2 - 1
    if (kind === 'pink') {
      b0 = 0.99765 * b0 + w * 0.099046
      b1 = 0.963 * b1 + w * 0.2965164
      b2 = 0.57 * b2 + w * 1.0526913
      d[i] = (b0 + b1 + b2 + w * 0.1848) * 0.15
    } else {
      last = (last + 0.02 * w) / 1.02
      d[i] = last * 3.5
    }
  }
  return buf
}

function loop(c: Ctx, buf: AudioBuffer) {
  const s = c.createBufferSource()
  s.buffer = buf
  s.loop = true
  s.start()
  return s
}

function lfo(c: Ctx, hz: number, depth: number, target: AudioParam) {
  const o = c.createOscillator()
  const g = c.createGain()
  o.frequency.value = hz
  g.gain.value = depth
  o.connect(g).connect(target)
  o.start()
}

function build(c: Ctx, vols: Record<Layer, number>) {
  master = c.createGain()
  master.gain.value = 0.6
  master.connect(c.destination)
  const pink = noise(c, 'pink')
  const brown = noise(c, 'brown')
  for (const layer of ['rain', 'waves', 'wind', 'creak'] as Layer[]) {
    const g = c.createGain()
    g.gain.value = vols[layer]
    g.connect(master)
    gains[layer] = g
  }
  // Rain: bright pink noise.
  const rainF = c.createBiquadFilter()
  rainF.type = 'highpass'
  rainF.frequency.value = 900
  loop(c, pink).connect(rainF).connect(gains.rain!)
  // Waves: deep brown noise swelling every ~9 s.
  const waveF = c.createBiquadFilter()
  waveF.type = 'lowpass'
  waveF.frequency.value = 450
  const swell = c.createGain()
  swell.gain.value = 0.5
  lfo(c, 0.11, 0.45, swell.gain)
  loop(c, brown).connect(waveF).connect(swell).connect(gains.waves!)
  // Wind: a band of pink noise that drifts in pitch.
  const windF = c.createBiquadFilter()
  windF.type = 'bandpass'
  windF.frequency.value = 500
  windF.Q.value = 1.2
  lfo(c, 0.05, 250, windF.frequency)
  loop(c, pink).connect(windF).connect(gains.wind!)
}

// Hull creak: a short low groan every 6–14 s.
function creak(c: Ctx) {
  if (!playing || !gains.creak) return
  const o = c.createOscillator()
  const g = c.createGain()
  o.type = 'sawtooth'
  o.frequency.setValueAtTime(70 + Math.random() * 40, c.currentTime)
  o.frequency.linearRampToValueAtTime(55 + Math.random() * 30, c.currentTime + 0.9)
  g.gain.setValueAtTime(0, c.currentTime)
  g.gain.linearRampToValueAtTime(0.12, c.currentTime + 0.25)
  g.gain.linearRampToValueAtTime(0, c.currentTime + 1)
  const f = c.createBiquadFilter()
  f.type = 'lowpass'
  f.frequency.value = 300
  o.connect(f).connect(g).connect(gains.creak)
  o.start()
  o.stop(c.currentTime + 1.1)
  creakTimer = setTimeout(() => creak(c), 6000 + Math.random() * 8000)
}

export function isPlaying() {
  return playing
}

export function onPlayingChange(fn: (on: boolean) => void) {
  listeners.add(fn)
  return () => void listeners.delete(fn)
}

export async function play(vols: Record<Layer, number>) {
  const Ctor = window.AudioContext ?? (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext
  if (!Ctor) return false
  if (!ctx) {
    ctx = new Ctor()
    build(ctx, vols)
  }
  await ctx.resume()
  playing = true
  if (!creakTimer) creak(ctx)
  listeners.forEach((l) => l(true))
  return true
}

export async function pause() {
  playing = false
  if (creakTimer) clearTimeout(creakTimer)
  creakTimer = null
  await ctx?.suspend()
  listeners.forEach((l) => l(false))
}

export function setVolume(layer: Layer, v: number) {
  const g = gains[layer]
  if (g && ctx) g.gain.setTargetAtTime(v, ctx.currentTime, 0.2)
}
