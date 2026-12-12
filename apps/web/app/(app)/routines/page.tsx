'use client'

import { useEffect, useState } from 'react'
import { useRouter } from 'next/navigation'
import { AnimatePresence } from 'motion/react'
import { Bell, Pencil, Plus, Trash2, X } from 'lucide-react'
import { cn } from '@/lib/utils'
import { PageTitle } from '@/components/layout/AppShell'
import Sheet from '@/components/ui/Sheet'
import { Button } from '@/components/ui/Button'
import ConfirmButton from '@/components/ui/ConfirmButton'
import KeeperPlans from '@/components/keeper/KeeperPlans'
import { mmss } from '@/components/gatherings/useServerClock'
import { useOptimisticTicks } from '@/components/shared/useOptimistic'
import {
  useDeleteRoutineMutation,
  useGetRoutinesQuery,
  useSaveRoutineMutation,
  useSetShiftGoalMutation,
  useStartShiftNowMutation,
  useTickRoutineMutation,
  type Routine,
  type RoutineStep,
} from '@/store/api/bottleApi'

// Anchor Routines (Wave 1, 073): up to three small routines, ticked per day,
// with an optional gentle timer per step and a reminder at your own time.
// Nothing is lost by missing a day.

const KEEPER_ON = process.env.NEXT_PUBLIC_KEEPER === 'on'

export default function RoutinesPage() {
  const router = useRouter()
  useEffect(() => {
    if (!KEEPER_ON) router.replace('/sea')
  }, [router])
  const { data, error } = useGetRoutinesQuery(undefined, { skip: !KEEPER_ON })
  const [editing, setEditing] = useState<Routine | 'new' | null>(null)
  const [running, setRunning] = useState<string | null>(null)
  const locked = ((error as { error?: string } | undefined)?.error ?? '').includes('members_only')

  return (
    <div className="mt-14 flex h-[calc(100%-3.5rem)] flex-col overflow-y-auto px-5 pt-2 pb-28">
      <PageTitle title="Routines" />
      <div className="mx-auto w-full max-w-md space-y-4">
        {locked && (
          <div className="rounded-3xl glass-tint p-5 space-y-3">
            <p className="font-display text-lg text-sand">Small anchors for the day</p>
            <KeeperPlans />
          </div>
        )}
        {data?.map((r) =>
          running === r.id ? (
            <RunRoutine key={r.id} routine={r} onClose={() => setRunning(null)} />
          ) : (
            <RoutineCard key={r.id} routine={r} onRun={() => setRunning(r.id)} onEdit={() => setEditing(r)} />
          ),
        )}
        {data && data.length < 3 && (
          <Button variant="glass" className="w-full" onClick={() => setEditing('new')}>
            <Plus size={16} aria-hidden="true" /> {data.length === 0 ? 'Make your first routine' : 'Add a routine'}
          </Button>
        )}
        {data && data.length === 0 && (
          <p className="text-center font-ui text-sm text-sand/50">A morning, an evening, a starting-work ritual: up to ten small steps each.</p>
        )}
      </div>
      <AnimatePresence>
        {editing && (
          <Sheet key="edit" title={editing === 'new' ? 'New routine' : 'Edit routine'} onClose={() => setEditing(null)}>
            <RoutineEditor routine={editing === 'new' ? null : editing} onDone={() => setEditing(null)} />
          </Sheet>
        )}
      </AnimatePresence>
    </div>
  )
}

function RoutineCard({ routine: r, onRun, onEdit }: { routine: Routine; onRun: () => void; onEdit: () => void }) {
  const [tick] = useTickRoutineMutation()
  const ticks = useOptimisticTicks()
  const router = useRouter()
  const [startShift, shiftState] = useStartShiftNowMutation()
  const [setGoal] = useSetShiftGoalMutation()
  const done = r.done.length

  async function withCompany() {
    const res = await startShift(25)
    if ('data' in res && res.data) {
      await setGoal({ room: res.data, goal: r.name })
      router.push(`/gatherings/${res.data}`)
    }
  }

  return (
    <section className="space-y-3 rounded-3xl bg-white/[0.04] p-4" aria-label={r.name}>
      <div className="flex items-start justify-between gap-2">
        <div>
          <h2 className="font-display text-lg text-sand">{r.name}</h2>
          <p className="font-ui text-xs text-sand/50">
            {done} of {r.steps.length} today
            {r.remind_at && (
              <span className="ml-2 inline-flex items-center gap-1"><Bell size={12} aria-hidden="true" /> {r.remind_at}</span>
            )}
          </p>
        </div>
        <button
          type="button"
          onClick={onEdit}
          aria-label={`Edit ${r.name}`}
          className="press grid h-11 w-11 place-items-center rounded-full text-sand/50 outline-none hover:text-sand focus-visible:ring-2 focus-visible:ring-seafoam/60"
        >
          <Pencil size={15} aria-hidden="true" />
        </button>
      </div>
      <ol className="space-y-1">
        {r.steps.map((s, i) => (
          <li key={i}>
            <label className="flex min-h-[44px] cursor-pointer items-center gap-3 rounded-xl px-2 hover:bg-white/[0.04]">
              <input
                type="checkbox"
                checked={ticks.value(`${r.id}:${i}`, r.done.includes(i))}
                onChange={(e) => ticks.set(`${r.id}:${i}`, e.target.checked, () => tick({ id: r.id, step: i, done: e.target.checked }))}
                className="h-5 w-5 accent-seafoam"
              />
              <span className={cn('flex-1 font-ui text-sm', ticks.value(`${r.id}:${i}`, r.done.includes(i)) ? 'text-sand/40 line-through' : 'text-sand/85')}>{s.label}</span>
              {s.minutes > 0 && <span className="font-ui text-[11px] text-sand/40">{s.minutes} min</span>}
            </label>
          </li>
        ))}
      </ol>
      <div className="grid grid-cols-2 gap-2">
        <Button size="sm" onClick={onRun} disabled={done === r.steps.length}>Step by step</Button>
        <Button size="sm" variant="glass" disabled={shiftState.isLoading} onClick={() => void withCompany()}>With company</Button>
      </div>
      {shiftState.isError && (
        <p role="alert" className="font-ui text-xs text-coral">You opened a shift recently. Take a desk at the next one from Gather.</p>
      )}
    </section>
  )
}

/** One step at a time; a quiet sand timer when the step has minutes. */
function RunRoutine({ routine: r, onClose }: { routine: Routine; onClose: () => void }) {
  const [tick] = useTickRoutineMutation()
  const next = r.steps.findIndex((_, i) => !r.done.includes(i))
  const step = next >= 0 ? r.steps[next] : null
  const [endsAt, setEndsAt] = useState<number | null>(null)
  const [now, setNow] = useState(() => Date.now())
  useEffect(() => {
    setEndsAt(step && step.minutes > 0 ? Date.now() + step.minutes * 60_000 : null)
  }, [next, step])
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 1000)
    return () => clearInterval(t)
  }, [])
  const left = endsAt ? Math.max(0, endsAt - now) : 0
  const frac = endsAt && step ? left / (step.minutes * 60_000) : 0

  return (
    <section className="space-y-4 rounded-3xl glass-tint p-5 text-center" aria-label={`${r.name}, step by step`}>
      <div className="flex items-center justify-between">
        <span className="font-ui text-xs text-sand/55">{r.name} · step {Math.min(next + 1, r.steps.length)} of {r.steps.length}</span>
        <button type="button" onClick={onClose} aria-label="Close step by step" className="press grid h-11 w-11 place-items-center rounded-full text-sand/50 outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60">
          <X size={16} aria-hidden="true" />
        </button>
      </div>
      {step ? (
        <>
          <p className="font-display text-2xl leading-snug text-sand">{step.label}</p>
          {endsAt && (
            <div className="mx-auto w-24" aria-label={`${mmss(left)} left`} role="timer">
              <svg viewBox="0 0 40 60" className="mx-auto h-20 w-14" aria-hidden="true">
                <path d="M6 4 H34 M6 56 H34 M8 4 Q8 22 20 30 Q32 22 32 4 M8 56 Q8 38 20 30 Q32 38 32 56" stroke="#c9974f" strokeWidth="2" fill="none" />
                <path d={`M10 ${6 + (1 - frac) * 20} Q20 ${6 + (1 - frac) * 20} 30 ${6 + (1 - frac) * 20} Q28 22 20 29 Q12 22 10 ${6 + (1 - frac) * 20}Z`} fill="#ead9b5" />
                <path d={`M10 54 Q20 ${54 - (1 - frac) * 20} 30 54Z`} fill="#ead9b5" />
              </svg>
              <p className="font-ui text-sm tabular-nums text-sand/70">{mmss(left)}</p>
            </div>
          )}
          <Button className="w-full" onClick={() => tick({ id: r.id, step: next, done: true })}>Done, next</Button>
        </>
      ) : (
        <p className="font-display text-xl text-sand">All done for today. Well anchored.</p>
      )}
    </section>
  )
}

function RoutineEditor({ routine, onDone }: { routine: Routine | null; onDone: () => void }) {
  const [save, saveState] = useSaveRoutineMutation()
  const [del] = useDeleteRoutineMutation()
  const [name, setName] = useState(routine?.name ?? '')
  const [steps, setSteps] = useState<RoutineStep[]>(routine?.steps ?? [{ label: '', minutes: 0 }])
  const [remind, setRemind] = useState(routine?.remind_at ?? '')
  const setStep = (i: number, patch: Partial<RoutineStep>) => setSteps((s) => s.map((x, j) => (j === i ? { ...x, ...patch } : x)))
  const clean = steps.map((s) => ({ label: s.label.trim(), minutes: Math.max(0, Math.min(60, Math.round(s.minutes) || 0)) })).filter((s) => s.label)
  const ok = name.trim() && clean.length > 0

  return (
    <div className="space-y-4">
      <div className="space-y-1">
        <label htmlFor="r-name" className="font-ui text-xs text-sand/60">Name</label>
        <input id="r-name" value={name} maxLength={40} onChange={(e) => setName(e.target.value)} placeholder="Morning"
          className="h-11 w-full rounded-full bg-white/[0.06] px-4 font-ui text-base text-sand outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60" />
      </div>
      <fieldset className="space-y-2">
        <legend className="font-ui text-xs text-sand/60">Steps (minutes are optional)</legend>
        {steps.map((s, i) => (
          <div key={i} className="flex items-center gap-2">
            <label htmlFor={`r-step-${i}`} className="sr-only">Step {i + 1}</label>
            <input id={`r-step-${i}`} value={s.label} maxLength={60} onChange={(e) => setStep(i, { label: e.target.value })} placeholder={i === 0 ? 'Glass of water' : 'Next step'}
              className="h-11 min-w-0 flex-1 rounded-full bg-white/[0.06] px-4 font-ui text-base text-sand outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60" />
            <label htmlFor={`r-min-${i}`} className="sr-only">Minutes for step {i + 1}</label>
            <input id={`r-min-${i}`} type="number" inputMode="numeric" min={0} max={60} value={s.minutes || ''} onChange={(e) => setStep(i, { minutes: Number(e.target.value) })} placeholder="min"
              className="h-11 w-16 rounded-full bg-white/[0.06] px-3 text-center font-ui text-base text-sand outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60" />
            <button type="button" aria-label={`Remove step ${i + 1}`} onClick={() => setSteps((x) => x.filter((_, j) => j !== i))} disabled={steps.length === 1}
              className="press grid h-11 w-11 place-items-center rounded-full text-sand/45 outline-none hover:text-sand focus-visible:ring-2 focus-visible:ring-seafoam/60 disabled:opacity-30">
              <X size={15} aria-hidden="true" />
            </button>
          </div>
        ))}
        {steps.length < 10 && (
          <Button variant="ghost" size="sm" onClick={() => setSteps((x) => [...x, { label: '', minutes: 0 }])}>
            <Plus size={14} aria-hidden="true" /> Add a step
          </Button>
        )}
      </fieldset>
      <div className="space-y-1">
        <label htmlFor="r-remind" className="font-ui text-xs text-sand/60">Remind me at (optional, your time)</label>
        <input id="r-remind" type="time" value={remind} onChange={(e) => setRemind(e.target.value)}
          className="h-11 w-full rounded-full bg-white/[0.06] px-4 font-ui text-base text-sand outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60" />
        <p className="font-ui text-[11px] text-sand/40">Reminders arrive as notifications; turn them on in Settings.</p>
      </div>
      {saveState.isError && <p role="alert" className="font-ui text-xs text-coral">Couldn&rsquo;t save that. Check the steps and try again.</p>}
      <div className="flex gap-2">
        {routine && (
          <ConfirmButton onConfirm={() => del(routine.id).then(onDone)} confirmLabel="Delete?" aria-label={`Delete ${routine.name}`}
            className="press inline-flex h-11 items-center gap-1.5 rounded-full px-4 font-ui text-sm text-sand/60 hover:text-coral">
            <Trash2 size={14} aria-hidden="true" /> Delete
          </ConfirmButton>
        )}
        <Button className="flex-1" disabled={!ok || saveState.isLoading}
          onClick={() => save({ id: routine?.id ?? null, name: name.trim(), steps: clean, remindAt: remind || null }).unwrap().then(onDone, () => {})}>
          Save
        </Button>
      </div>
    </div>
  )
}
