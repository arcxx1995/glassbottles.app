'use client'

import { useEffect, useState } from 'react'
import { useRouter } from 'next/navigation'
import { Trash2 } from 'lucide-react'
import { cn } from '@/lib/utils'
import { PageTitle } from '@/components/layout/AppShell'
import { Button } from '@/components/ui/Button'
import KeeperPlans from '@/components/keeper/KeeperPlans'
import CrisisSupport from '@/components/bottle/CrisisSupport'
import { useOptimisticTicks } from '@/components/shared/useOptimistic'
import {
  useDeleteUntangleMutation,
  useGetUntanglesQuery,
  useJoinNextShiftMutation,
  useSetShiftGoalMutation,
  useTickUntangleMutation,
  useUntangleMutation,
  type Untangle,
} from '@/store/api/bottleApi'

// Task Untangler (Wave 1, 073): a task that feels too big, broken into tiny
// steps by the untangle edge function. Private; 10 a day; kept 30 days.

const KEEPER_ON = process.env.NEXT_PUBLIC_KEEPER === 'on'
const ERRORS: Record<string, string> = {
  rate_limited: 'That’s ten for today. The list will be here tomorrow.',
  members_only: 'The Untangler is for members.',
  unavailable: 'The untangler is resting. Try again in a minute.',
  bad_task: 'A task in a few words, up to 200 characters.',
}

export default function UntanglePage() {
  const router = useRouter()
  useEffect(() => {
    if (!KEEPER_ON) router.replace('/sea')
  }, [router])
  const { data, error: listError } = useGetUntanglesQuery(undefined, { skip: !KEEPER_ON })
  const [untangle, state] = useUntangleMutation()
  const [task, setTask] = useState('')
  const [crisis, setCrisis] = useState(false)
  const [tick] = useTickUntangleMutation()
  const ticks = useOptimisticTicks()
  const [remove] = useDeleteUntangleMutation()
  const [joinNext] = useJoinNextShiftMutation()
  const [setGoal] = useSetShiftGoalMutation()

  const locked = ((listError as { error?: string } | undefined)?.error ?? '').includes('members_only')
  const errCode = (state.error as { error?: string } | undefined)?.error
  const errText = errCode ? ERRORS[errCode] ?? ERRORS.unavailable : null

  async function go() {
    setCrisis(false)
    const res = await untangle(task.trim())
    if ('data' in res && res.data?.crisis) setCrisis(true)
    else if ('data' in res) setTask('')
  }

  async function shiftWith(u: Untangle) {
    const step = u.steps.find((s) => !s.done)?.text ?? u.task
    const res = await joinNext(25)
    if ('data' in res && res.data) {
      await setGoal({ room: res.data, goal: step.slice(0, 140) })
      router.push(`/gatherings/${res.data}`)
    }
  }

  return (
    <div className="mt-14 flex h-[calc(100%-3.5rem)] flex-col overflow-y-auto px-5 pt-2 pb-28">
      <PageTitle title="Untangle" />
      <div className="mx-auto w-full max-w-md space-y-5">
        {locked ? (
          <div className="rounded-3xl glass-tint p-5 space-y-3">
            <p className="font-display text-lg text-sand">When a task is a knot</p>
            <p className="font-ui text-sm text-sand/60">Members can untangle a big task into tiny steps, then take the first one to a Quiet Shift.</p>
            <KeeperPlans />
          </div>
        ) : (
          <>
            <section className="space-y-3 rounded-3xl glass-tint p-4" aria-label="Untangle a task">
              <label htmlFor="task" className="font-ui text-sm text-sand/80">What feels too big right now?</label>
              <textarea
                id="task"
                value={task}
                maxLength={200}
                rows={2}
                onChange={(e) => setTask(e.target.value)}
                placeholder="Sort out the tax letter"
                className="w-full resize-none rounded-2xl bg-white/[0.06] p-3 font-ui text-base text-sand placeholder:text-sand/35 outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60"
              />
              <div className="flex items-center justify-between gap-3">
                <span className="font-ui text-[11px] text-sand/45">
                  {data ? `${data.left} left today · only you can see these` : 'Only you can see these'}
                </span>
                <Button className="shrink-0" disabled={!task.trim() || state.isLoading || data?.left === 0} onClick={go}>
                  {state.isLoading ? 'Untangling…' : 'Untangle'}
                </Button>
              </div>
              {errText && <p role="alert" className="font-ui text-xs text-coral">{errText}</p>}
              {crisis && <CrisisSupport lead="This sounds heavier than a task." />}
            </section>

            <ul className="space-y-3" aria-label="Your untangled tasks">
              {data?.items.map((u) => (
                <li key={u.id} className="space-y-2 rounded-3xl bg-white/[0.04] p-4">
                  <div className="flex items-start justify-between gap-2">
                    <p className="font-display text-base text-sand">{u.task}</p>
                    <button
                      type="button"
                      onClick={() => remove(u.id)}
                      aria-label={`Delete “${u.task}”`}
                      className="press grid h-11 w-11 shrink-0 place-items-center rounded-full text-sand/40 outline-none hover:text-sand focus-visible:ring-2 focus-visible:ring-seafoam/60"
                    >
                      <Trash2 size={15} aria-hidden="true" />
                    </button>
                  </div>
                  <ol className="space-y-1">
                    {u.steps.map((s, i) => (
                      <li key={i}>
                        <label className="flex min-h-[44px] cursor-pointer items-center gap-3 rounded-xl px-2 hover:bg-white/[0.04]">
                          <input
                            type="checkbox"
                            checked={ticks.value(`${u.id}:${i}`, s.done)}
                            onChange={(e) => ticks.set(`${u.id}:${i}`, e.target.checked, () => tick({ id: u.id, step: i, done: e.target.checked }))}
                            className="h-5 w-5 accent-seafoam"
                          />
                          <span className={cn('font-ui text-sm', ticks.value(`${u.id}:${i}`, s.done) ? 'text-sand/40 line-through' : 'text-sand/85')}>{s.text}</span>
                        </label>
                      </li>
                    ))}
                  </ol>
                  {u.steps.some((s) => !s.done) && (
                    <Button variant="glass" size="sm" onClick={() => void shiftWith(u)}>
                      Take the next step to a Quiet Shift
                    </Button>
                  )}
                </li>
              ))}
            </ul>
          </>
        )}
      </div>
    </div>
  )
}
