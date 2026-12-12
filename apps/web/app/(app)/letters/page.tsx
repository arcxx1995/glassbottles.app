'use client'

import Link from 'next/link'
import { PageTitle } from '@/components/layout/AppShell'
import { Button } from '@/components/ui/Button'
import AvatarBadge from '@/components/cabin/AvatarBadge'
import { BatteryBadge } from '@/components/cabin/Battery'
import { useGetLettersQuery, useGetPenPalQuery, type LetterSummary } from '@/store/api/bottleApi'

// Letters (069): one thread per crewmate, plus letters you kept from people
// who are no longer crew.

export default function LettersPage() {
  const { data, isLoading, isError, refetch } = useGetLettersQuery()
  const { data: penpal } = useGetPenPalQuery()
  const penpalNew = penpal?.pair?.letters.some((l) => !l.mine && l.unread)
  const crew = data?.filter((t) => t.crew) ?? []
  const kept = data?.filter((t) => !t.crew) ?? []
  return (
    <div className="mt-14 flex h-[calc(100%-3.5rem)] flex-col overflow-y-auto px-5 pt-2 pb-28">
      <PageTitle title="Letters" />
      <div className="mx-auto w-full max-w-md space-y-5">
        {isLoading && <div className="h-40 rounded-3xl skeleton" />}
        {isError && (
          <div className="space-y-3" role="alert">
            <p className="font-ui text-sm text-sand/60">Couldn&rsquo;t open your letters. Check your connection.</p>
            <Button variant="glass" size="sm" onClick={() => refetch()}>Try again</Button>
          </div>
        )}
        {data && crew.length === 0 && (
          <p className="font-ui text-sm leading-relaxed text-sand/60">
            Letters go to crew. Join a Quiet Shift and keep in touch with someone who kept you company.
            <Link href="/gatherings" className="ml-1 text-seafoam underline-offset-4 hover:underline">Gather</Link>
          </p>
        )}
        <Link
          href="/letters/strangers"
          className="press block rounded-2xl bg-white/[0.04] p-4 font-ui text-sm text-sand outline-none hover:bg-white/[0.07] focus-visible:ring-2 focus-visible:ring-seafoam/60"
        >
          Strangers at Sea{penpalNew && <span className="ml-2 rounded-full bg-coral px-2 py-0.5 text-[11px] font-semibold text-ocean-deep">new</span>}
          <span className="mt-1 block text-xs text-sand/50">
            {penpal?.pair?.open ? `Writing with ${penpal.pair.alias}` : 'A pen pal for two weeks, paired on Mondays'}
          </span>
        </Link>
        {crew.length > 0 && <ThreadList title="Crew" threads={crew} />}
        {kept.length > 0 && <ThreadList title="Letters you kept" threads={kept} />}
      </div>
    </div>
  )
}

function ThreadList({ title, threads }: { title: string; threads: LetterSummary[] }) {
  return (
    <section className="space-y-2" aria-label={title}>
      <h2 className="font-ui text-xs font-medium text-sand/60">{title}</h2>
      <ul className="space-y-2">
        {threads.map((t) => (
          <li key={t.id}>
            <Link
              href={`/letters/${t.id}`}
              className="press flex items-center gap-3 rounded-2xl bg-white/[0.04] p-3 outline-none hover:bg-white/[0.07] focus-visible:ring-2 focus-visible:ring-seafoam/60"
            >
              <AvatarBadge avatar={t.avatar} size={44} label={`${t.alias}’s avatar`} />
              <span className="min-w-0 flex-1">
                <span className="block truncate font-ui text-sm text-sand/90">{t.alias}</span>
                <BatteryBadge level={t.battery} />
              </span>
              {t.unread > 0 && (
                <span className="rounded-full bg-coral px-2 py-0.5 font-ui text-[11px] font-semibold text-ocean-deep">
                  {t.unread > 9 ? '9+' : t.unread}<span className="sr-only"> new</span>
                </span>
              )}
            </Link>
          </li>
        ))}
      </ul>
    </section>
  )
}
