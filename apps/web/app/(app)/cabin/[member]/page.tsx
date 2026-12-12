'use client'

import Link from 'next/link'
import { useParams } from 'next/navigation'
import { PageTitle } from '@/components/layout/AppShell'
import { Button } from '@/components/ui/Button'
import AvatarBadge from '@/components/cabin/AvatarBadge'
import CabinRoom from '@/components/cabin/CabinRoom'
import { BatteryBadge } from '@/components/cabin/Battery'
import { WeatherBadge } from '@/components/cabin/Barometer'
import { DriftwoodForm, DriftwoodList } from '@/components/cabin/DriftwoodWall'
import { useGetCabinQuery, useWriteDriftwoodMutation } from '@/store/api/bottleApi'

// A crewmate's Cabin (069). Crew only: their room, pinned note, Crew wall and
// Driftwood wall, where you can carve one line a week.

export default function VisitCabinPage() {
  const { member } = useParams<{ member: string }>()
  const { data, error, refetch } = useGetCabinQuery(member)
  const [carve, carveState] = useWriteDriftwoodMutation()
  const crewOnly = ((error as { error?: string } | undefined)?.error ?? '').includes('crew_only')
  const carveError = (carveState.error as { error?: string } | undefined)?.error

  return (
    <div className="mt-14 flex h-[calc(100%-3.5rem)] flex-col overflow-y-auto px-5 pt-2 pb-28">
      <PageTitle title="Cabin" line={data?.alias ?? null} />
      <div className="mx-auto w-full max-w-sm space-y-5">
        {!data && !error && <div className="aspect-[390/700] w-full rounded-3xl skeleton" />}
        {crewOnly && (
          <div className="space-y-2 text-center font-ui text-sm text-sand/60">
            <p>Cabins open to crew only.</p>
            <Link href="/cabin" className="text-seafoam underline-offset-4 hover:underline">Back to your Cabin</Link>
          </div>
        )}
        {error && !crewOnly && (
          <div className="space-y-3" role="alert">
            <p className="font-ui text-sm text-sand/60">Couldn&rsquo;t open this Cabin. Check your connection.</p>
            <Button variant="glass" size="sm" onClick={() => refetch()}>Try again</Button>
          </div>
        )}
        {data && (
          <>
            <div className="flex items-center gap-4">
              <AvatarBadge avatar={data.avatar} size={64} label={`${data.alias}’s avatar`} />
              <div className="min-w-0 flex-1">
                <h2 className="font-display text-xl leading-tight text-sand">{data.alias}</h2>
                <span className="flex flex-wrap gap-x-3"><BatteryBadge level={data.battery} /><WeatherBadge weather={data.weather} /></span>
              </div>
            </div>
            <CabinRoom
              wood={data.cabin.wood}
              blanket={data.cabin.blanket}
              crew={data.crew_wall.map((c) => c.avatar)}
              noteLabel="Their pinned note"
            />
            {data.note && (
              <figure className="rounded-2xl bg-white/[0.04] p-4">
                <blockquote className="whitespace-pre-wrap font-display text-base leading-relaxed text-sand/90">{data.note}</blockquote>
                <figcaption className="mt-2 font-ui text-xs text-sand/45">Pinned to their wall</figcaption>
              </figure>
            )}
            <Link
              href={`/letters/${data.id}`}
              className="press block rounded-full bg-seafoam px-5 py-3 text-center font-ui text-sm font-semibold text-ocean-deep outline-none focus-visible:ring-2 focus-visible:ring-sand/70"
            >
              Write a letter
            </Link>
            <section className="space-y-3" aria-labelledby="dw-title">
              <h2 id="dw-title" className="font-ui text-xs font-medium text-sand/60">Driftwood wall</h2>
              <DriftwoodForm
                visit={data}
                saving={carveState.isLoading}
                error={carveError ? (carveError.includes('one_a_week') ? 'One line a week here.' : 'Couldn’t carve that. Try again.') : null}
                onSave={(body) => void carve({ owner: member, body })}
              />
              <DriftwoodList notes={data.driftwood} />
            </section>
          </>
        )}
      </div>
    </div>
  )
}
