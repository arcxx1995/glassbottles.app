'use client'

import { useEffect, useState } from 'react'
import Link from 'next/link'
import { PageTitle } from '@/components/layout/AppShell'
import { Button } from '@/components/ui/Button'
import AvatarBadge from '@/components/cabin/AvatarBadge'
import CabinRoom from '@/components/cabin/CabinRoom'
import Pebble from '@/components/cabin/Pebble'
import { PEBBLE_KINDS, PEBBLE_LABEL } from '@/lib/wave2'
import { useLeavePebbleMutation, useWanderMutation, type PebbleKind } from '@/store/api/bottleApi'

// Open House (075): wander into a random open Cabin that isn't crew. Look
// around, leave one pebble a day; the owner sees the pebble, never who.

export default function WanderPage() {
  const [wander, { data, isLoading, isError, isUninitialized }] = useWanderMutation()
  const [leave] = useLeavePebbleMutation()
  const [left, setLeft] = useState<PebbleKind | null>(null)
  useEffect(() => {
    void wander()
  }, [wander])
  const next = () => {
    setLeft(null)
    void wander()
  }
  const members = isError

  return (
    <div className="mt-14 flex h-[calc(100%-3.5rem)] flex-col overflow-y-auto px-5 pt-2 pb-28">
      <PageTitle title="Wander" line={data?.alias ?? null} />
      <div className="mx-auto w-full max-w-sm space-y-5">
        {(isLoading || isUninitialized) && <div className="aspect-[390/700] w-full rounded-3xl skeleton" />}
        {members && (
          <div className="space-y-3" role="alert">
            <p className="font-ui text-sm text-sand/60">Wandering is for members. Check your connection, or try again.</p>
            <Button variant="glass" size="sm" onClick={next}>Try again</Button>
          </div>
        )}
        {!isLoading && !isUninitialized && !isError && !data && (
          <p className="font-ui text-sm leading-relaxed text-sand/60">
            No Cabins are open to visitors right now. Open yours in Settings so someone can wander in.
            <Link href="/gatherings" className="ml-1 text-seafoam underline-offset-4 hover:underline">Back to Gather</Link>
          </p>
        )}
        {data && !isLoading && (
          <>
            <div className="flex items-center gap-4">
              <AvatarBadge avatar={data.avatar} size={56} label={`${data.alias}’s avatar`} />
              <div className="min-w-0 flex-1">
                <h2 className="font-display text-xl leading-tight text-sand">{data.alias}</h2>
                <p className="font-ui text-xs text-sand/50">An open Cabin. Look around; nobody is told who visited.</p>
              </div>
            </div>
            <CabinRoom wood={data.cabin.wood} blanket={data.cabin.blanket} crew={[]} noteLabel="Their pinned note" />
            {data.note && (
              <figure className="rounded-2xl bg-white/[0.04] p-4">
                <blockquote className="whitespace-pre-wrap font-display text-base leading-relaxed text-sand/90">{data.note}</blockquote>
                <figcaption className="mt-2 font-ui text-xs text-sand/45">Pinned to their wall</figcaption>
              </figure>
            )}
            <section className="space-y-2" aria-labelledby="pebble-title">
              <h3 id="pebble-title" className="font-ui text-xs font-medium text-sand/60">Leave a pebble by the door</h3>
              {data.left_pebble || left ? (
                <p className="flex items-center gap-2 font-ui text-sm text-seafoam" aria-live="polite">
                  {left && <Pebble kind={left} />} You left a pebble here today.
                </p>
              ) : (
                <div className="flex flex-wrap gap-2">
                  {PEBBLE_KINDS.map((k) => (
                    <button
                      key={k}
                      type="button"
                      aria-label={`Leave ${PEBBLE_LABEL[k].toLowerCase()}`}
                      onClick={() => void leave({ owner: data.id, kind: k }).then((r) => 'data' in r && setLeft(k))}
                      className="press flex h-11 w-11 items-center justify-center rounded-full bg-white/[0.06] text-sand/80 outline-none hover:bg-white/[0.1] hover:text-seafoam focus-visible:ring-2 focus-visible:ring-seafoam/60"
                    >
                      <Pebble kind={k} />
                    </button>
                  ))}
                </div>
              )}
            </section>
            <Button variant="glass" className="w-full" onClick={next}>Wander on</Button>
          </>
        )}
      </div>
    </div>
  )
}
