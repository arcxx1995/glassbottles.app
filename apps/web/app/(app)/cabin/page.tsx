'use client'

import { useEffect, useState } from 'react'
import Link from 'next/link'
import { useRouter } from 'next/navigation'
import { AnimatePresence } from 'motion/react'
import { Frame, Mail, Pencil, StickyNote } from 'lucide-react'
import { cn } from '@/lib/utils'
import { PageTitle } from '@/components/layout/AppShell'
import Sheet from '@/components/ui/Sheet'
import { Button } from '@/components/ui/Button'
import KeeperPlans from '@/components/keeper/KeeperPlans'
import AvatarBadge from '@/components/cabin/AvatarBadge'
import AvatarBuilder from '@/components/cabin/AvatarBuilder'
import CabinRoom from '@/components/cabin/CabinRoom'
import NoteEditor from '@/components/cabin/NoteEditor'
import ConfirmButton from '@/components/ui/ConfirmButton'
import BatteryPicker, { BatteryBadge } from '@/components/cabin/Battery'
import Barometer, { WeatherBadge } from '@/components/cabin/Barometer'
import CrewWallPicker from '@/components/cabin/CrewWallPicker'
import { DriftwoodList } from '@/components/cabin/DriftwoodWall'
import Pebble from '@/components/cabin/Pebble'
import { BlackoutPage } from '@/components/gatherings/BlackoutRoom'
import { LoopPlayer } from '@/components/gatherings/ShantyRoom'
import { Myths, Sky } from '@/components/gatherings/ConstellationRoom'
import Reel from '@/components/echoes/Reel'
import { sandSvg } from '@/lib/sand'
import { HELD_COPY } from '@/lib/messageCheck'
import { ACCENTS, type Accent } from '@/lib/avatar/avatar'
import {
  useGetKeepsakesQuery,
  useMyPebblesQuery,
  useHideDriftwoodMutation,
  useLettersUnreadQuery,
  useReportDriftwoodMutation,
  useSetBatteryMutation,
  useSetCrewWallMutation,
  useGetCrewQuery,
  useRemoveCrewMutation,
  useGetMyCabinQuery,
  useRerollAliasMutation,
  useSaveAvatarMutation,
  useSaveCabinMutation,
  useSaveCabinNoteMutation,
} from '@/store/api/bottleApi'

// The Cabin (v3, migration 067): a member's room below deck. Alias, avatar,
// blanket colour and one pinned note. Crew wall and Driftwood wall arrive
// with crew (C3).

const KEEPER_ON = process.env.NEXT_PUBLIC_KEEPER === 'on'

const ERRORS: Record<string, string> = {
  members_only: 'Cabins are for members.',
  reroll_used: 'You’ve already had your one new name.',
  rate_limited: 'That’s a lot of notes for one day. Try again tomorrow.',
  content_not_allowed: HELD_COPY.blocked,
  account_suspended: HELD_COPY.account_suspended,
  age_unconfirmed: HELD_COPY.age_unconfirmed,
}
function errorText(e: unknown): string | null {
  if (!e) return null
  const msg = (e as { error?: string }).error ?? ''
  const key = Object.keys(ERRORS).find((k) => msg.includes(k))
  return key ? ERRORS[key] : 'Something went wrong. Please try again.'
}

export default function CabinPage() {
  const router = useRouter()
  useEffect(() => {
    if (!KEEPER_ON) router.replace('/sea')
  }, [router])

  const [pending, setPending] = useState(false)
  const { data, isLoading, isError, refetch } = useGetMyCabinQuery(undefined, {
    skip: !KEEPER_ON,
    // A new note is screened within seconds; look again until it lands.
    // eslint-disable-next-line no-restricted-syntax -- polls a Supabase RPC (queryFn), not a Vercel /api route
    pollingInterval: pending ? 4000 : 0,
    skipPollingIfUnfocused: true,
  })
  useEffect(() => setPending(data?.note?.state === 'pending'), [data?.note?.state])

  const [sheet, setSheet] = useState<'avatar' | 'note' | 'wall' | null>(null)
  const [confirmName, setConfirmName] = useState(false)
  const [reroll, rerollState] = useRerollAliasMutation()
  const [saveAvatar, avatarState] = useSaveAvatarMutation()
  const [saveCabin, cabinState] = useSaveCabinMutation()
  const [saveNote, noteState] = useSaveCabinNoteMutation()

  const { data: crew } = useGetCrewQuery(undefined, { skip: !data?.alias })
  const { data: unread } = useLettersUnreadQuery(undefined, { skip: !data?.alias })
  const { data: keepsakes } = useGetKeepsakesQuery(undefined, { skip: !data?.alias })
  const { data: pebbles } = useMyPebblesQuery(undefined, { skip: !data?.alias })
  const [setBattery, batteryState] = useSetBatteryMutation()
  const [setWall, wallState] = useSetCrewWallMutation()
  const [hideNote] = useHideDriftwoodMutation()
  const [reportNote] = useReportDriftwoodMutation()
  const [removeCrew] = useRemoveCrewMutation()

  const member = !!data?.member
  const frozen = !!data && !data.member && !!data.alias

  return (
    <div className="mt-14 flex h-[calc(100%-3.5rem)] flex-col overflow-y-auto px-5 pt-2 pb-28">
      <PageTitle title="Cabin" />
      <div className="mx-auto w-full max-w-sm space-y-5">
        {isLoading && <div className="aspect-[390/700] w-full rounded-3xl skeleton" />}

        {isError && (
          <div className="space-y-3" role="alert">
            <p className="font-ui text-sm text-sand/60">Couldn&rsquo;t open your Cabin. Check your connection and try again.</p>
            <Button variant="glass" size="sm" onClick={() => refetch()}>Try again</Button>
          </div>
        )}

        {data && !data.alias && (
          <div className="space-y-5">
            <CabinRoom noteLabel="Pinned note" />
            <div className="rounded-3xl glass-tint p-5 space-y-3">
              <p className="font-display text-lg text-sand">A room of your own, below deck</p>
              <p className="font-ui text-sm leading-relaxed text-sand/60">
                Members get a Cabin: a name the sea gives you, a creature to be, and a wall for a few
                words about yourself. Nobody sees who you are, and nothing here links to the bottles you throw.
              </p>
              <KeeperPlans />
            </div>
          </div>
        )}

        {data?.alias && (
          <>
            <div className="flex items-center gap-4">
              <AvatarBadge avatar={data.avatar} size={64} label={`${data.alias}’s avatar`} />
              <div className="min-w-0 flex-1">
                <h2 className="font-display text-xl leading-tight text-sand">{data.alias}</h2>
                {member && data.can_reroll && !confirmName && (
                  <button
                    type="button"
                    onClick={() => setConfirmName(true)}
                    className="mt-1 font-ui text-xs text-sand/50 underline-offset-4 hover:text-sand hover:underline"
                  >
                    Ask the sea for another name
                  </button>
                )}
                {confirmName && (
                  <div className="mt-1 space-y-2">
                    <p className="font-ui text-xs text-sand/60">You get one new name, ever. It&rsquo;s random.</p>
                    <div className="flex gap-2">
                      <Button size="sm" disabled={rerollState.isLoading} onClick={() => reroll().then(() => setConfirmName(false))}>
                        New name
                      </Button>
                      <Button size="sm" variant="ghost" onClick={() => setConfirmName(false)}>Keep this one</Button>
                    </div>
                  </div>
                )}
                {rerollState.error && <p role="alert" className="mt-1 font-ui text-xs text-coral">{errorText(rerollState.error)}</p>}
              </div>
            </div>

            {frozen && (
              <div className="rounded-3xl glass-tint p-5 space-y-3">
                <p className="font-ui text-sm leading-relaxed text-sand/70">
                  Your Cabin is resting while your membership is paused. Everything is kept just as you left it.
                </p>
                <KeeperPlans />
              </div>
            )}

            <CabinRoom
              wood={data.cabin?.wood}
              blanket={data.cabin?.blanket}
              onNote={member ? () => setSheet('note') : undefined}
              noteLabel="Your pinned note"
              crew={data.crew_wall?.map((c) => c.avatar)}
            />

            {data.note && (
              <figure className="rounded-2xl bg-white/[0.04] p-4">
                <blockquote className="whitespace-pre-wrap font-display text-base leading-relaxed text-sand/90">{data.note.body}</blockquote>
                <figcaption className="mt-2 font-ui text-xs text-sand/45">
                  {data.note.state === 'ok' ? 'Pinned to your wall' : data.note.state === 'pending' ? 'Being read by the screen' : 'Not pinned: open it to rewrite'}
                </figcaption>
              </figure>
            )}

            {member && data.battery && (
              <BatteryPicker value={data.battery} disabled={batteryState.isLoading} onChange={(b) => void setBattery(b)} />
            )}
            {member && <Barometer />}

            <Link
              href="/letters"
              className="press flex items-center gap-3 rounded-2xl bg-white/[0.05] p-4 outline-none hover:bg-white/[0.08] focus-visible:ring-2 focus-visible:ring-seafoam/60"
            >
              <Mail size={18} className="text-seafoam" aria-hidden="true" />
              <span className="flex-1 font-ui text-sm text-sand/90">Letters</span>
              {!!unread && (
                <span className="rounded-full bg-coral px-2 py-0.5 font-ui text-[11px] font-semibold text-ocean-deep">
                  {unread > 9 ? '9+' : unread}<span className="sr-only"> new</span>
                </span>
              )}
            </Link>

            {/* Crew (068): made only by mutual "Keep in touch" after a gathering. */}
            <section className="space-y-2" aria-labelledby="crew-title">
              <div className="flex items-center justify-between gap-2">
                <h2 id="crew-title" className="font-ui text-xs font-medium text-sand/60">Crew</h2>
                {member && !!crew?.crew.length && (
                  <button
                    type="button"
                    onClick={() => setSheet('wall')}
                    className="press inline-flex min-h-[44px] items-center gap-1.5 font-ui text-xs text-seafoam outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60 rounded-full px-2"
                  >
                    <Frame size={14} aria-hidden="true" /> Choose your Crew wall
                  </button>
                )}
              </div>
              {crew && crew.crew.length === 0 && (
                <p className="font-ui text-sm text-sand/55">
                  Nobody yet. Crew comes from gatherings: after a Quiet Shift, keep in touch with someone
                  who kept you company. If they do too, you&rsquo;re crew.
                </p>
              )}
              <ul className="space-y-2">
                {crew?.crew.map((c) => (
                  <li key={c.id} className="flex items-center gap-3 rounded-2xl bg-white/[0.04] p-3">
                    <Link href={`/cabin/${c.id}`} className="flex min-w-0 flex-1 items-center gap-3 rounded-xl outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60">
                      <AvatarBadge avatar={c.avatar} size={40} label={`${c.alias}’s avatar`} />
                      <span className="min-w-0">
                        <span className="block truncate font-ui text-sm text-sand/85">{c.alias}</span>
                        <span className="flex flex-wrap gap-x-3"><BatteryBadge level={c.battery} /><WeatherBadge weather={c.weather} /></span>
                      </span>
                    </Link>
                    <Link
                      href={`/letters/${c.id}`}
                      aria-label={`Letters with ${c.alias}`}
                      className="press grid h-11 w-11 place-items-center rounded-full text-sand/60 outline-none hover:text-sand focus-visible:ring-2 focus-visible:ring-seafoam/60"
                    >
                      <Mail size={16} aria-hidden="true" />
                    </Link>
                    <ConfirmButton
                      onConfirm={() => removeCrew(c.id)}
                      confirmLabel="Remove, quietly"
                      aria-label={`Remove ${c.alias} from your crew`}
                      className="font-ui text-xs text-sand/45 hover:text-sand"
                    >
                      Remove
                    </ConfirmButton>
                  </li>
                ))}
              </ul>
            </section>

            {/* Keepsakes (071): stories you wrote with others and stayed to the end of. */}
            {!!keepsakes?.stories.length && (
              <section className="space-y-2" aria-labelledby="ks-title">
                <h2 id="ks-title" className="font-ui text-xs font-medium text-sand/60">Stories you wrote together</h2>
                <ul className="space-y-2">
                  {keepsakes.stories.map((st) => (
                    <li key={st.id}>
                      <details className="group rounded-2xl bg-[#efe3c8] p-4 text-[#3b3226]">
                        <summary className="cursor-pointer list-none font-display text-base italic leading-snug outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60 rounded-lg">
                          {st.prompt}
                          <span className="mt-1 block font-ui text-[11px] not-italic text-[#3b3226]/55">
                            {new Date(st.at).toLocaleDateString([], { month: 'short', day: 'numeric' })} · {st.lines.length} lines · tap to read
                          </span>
                        </summary>
                        <div className="mt-3 space-y-1.5">
                          {st.lines.map((l, i) => (
                            <p key={i} className="font-display text-[15px] leading-snug">
                              {l.body} <span className="font-ui text-[11px] text-[#3b3226]/55">— {l.alias}</span>
                            </p>
                          ))}
                        </div>
                      </details>
                    </li>
                  ))}
                </ul>
              </section>
            )}

            {/* Keepsakes (072): sand drawings the screen passed. Strokes are numbers
                and a colour index, so the SVG is safe to inject. */}
            {!!keepsakes?.drawings.length && (
              <section className="space-y-2" aria-labelledby="kd-title">
                <h2 id="kd-title" className="font-ui text-xs font-medium text-sand/60">Drawings in the sand</h2>
                <ul className="grid grid-cols-2 gap-2">
                  {keepsakes.drawings.map((d) => (
                    <li key={d.id}>
                      <figure className="space-y-1">
                        <div
                          role="img"
                          aria-label={d.prompt ? `Sand drawing: ${d.prompt}` : 'Sand drawing'}
                          className="overflow-hidden rounded-2xl [&>svg]:h-auto [&>svg]:w-full"
                          dangerouslySetInnerHTML={{ __html: sandSvg(d.strokes, 300) }}
                        />
                        {d.prompt && <figcaption className="truncate font-ui text-[11px] text-sand/55">{d.prompt}</figcaption>}
                      </figure>
                    </li>
                  ))}
                </ul>
              </section>
            )}

            {/* Keepsakes (077): finished Echoes reels. */}
            {!!keepsakes?.reels?.length && (
              <section className="space-y-2" aria-labelledby="kr-title">
                <h2 id="kr-title" className="font-ui text-xs font-medium text-sand/60">Echoes</h2>
                <ul className="space-y-2">
                  {keepsakes.reels.map((rl) => (
                    <li key={rl.id}>
                      <details className="rounded-2xl bg-white/[0.04] p-4">
                        <summary className="cursor-pointer list-none font-ui text-sm text-sand/85 outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60 rounded-lg">
                          {rl.prompt}
                          <span className="block text-[11px] text-sand/50">{(rl.items ?? []).length} turns · tap to watch</span>
                        </summary>
                        <div className="mt-3"><Reel prompt={rl.prompt} items={rl.items ?? []} /></div>
                      </details>
                    </li>
                  ))}
                </ul>
              </section>
            )}
            {/* Keepsakes (076): blackout poems, shanty loops, skies. */}
            {!!keepsakes?.poems?.length && (
              <section className="space-y-2" aria-labelledby="kp-title">
                <h2 id="kp-title" className="font-ui text-xs font-medium text-sand/60">Blackout poems</h2>
                <ul className="space-y-2">
                  {keepsakes.poems.map((pg) => (
                    <li key={pg.id}>
                      <details className="rounded-2xl bg-white/[0.04] p-4">
                        <summary className="cursor-pointer list-none font-ui text-sm text-sand/85 outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60 rounded-lg">
                          {pg.source}, {pg.author}
                          <span className="block text-[11px] text-sand/50">{new Date(pg.at).toLocaleDateString([], { month: 'short', day: 'numeric' })} · {(pg.poems ?? []).length} poems · tap to read</span>
                        </summary>
                        <div className="mt-3 space-y-3">
                          {(pg.poems ?? []).map((q) => (
                            <figure key={q.alias} className="space-y-1">
                              <BlackoutPage body={pg.page} kept={q.words} label={`${q.mine ? 'Your' : `${q.alias}’s`} poem`} />
                              <figcaption className="font-ui text-[11px] text-sand/50">{q.mine ? 'Yours' : q.alias}</figcaption>
                            </figure>
                          ))}
                        </div>
                      </details>
                    </li>
                  ))}
                </ul>
              </section>
            )}
            {!!keepsakes?.loops?.length && (
              <section className="space-y-2" aria-labelledby="kl-title">
                <h2 id="kl-title" className="font-ui text-xs font-medium text-sand/60">Shanties</h2>
                <ul className="space-y-3">
                  {keepsakes.loops.map((lp) => (
                    <li key={lp.id} className="rounded-2xl bg-white/[0.04] p-4 space-y-2">
                      <p className="font-ui text-[11px] text-sand/50">{new Date(lp.at).toLocaleDateString([], { month: 'short', day: 'numeric' })}</p>
                      <LoopPlayer rows={lp.rows ?? []} label={`the shanty from ${new Date(lp.at).toLocaleDateString([], { month: 'short', day: 'numeric' })}`} />
                    </li>
                  ))}
                </ul>
              </section>
            )}
            {!!keepsakes?.skies?.length && (
              <section className="space-y-2" aria-labelledby="ky-title">
                <h2 id="ky-title" className="font-ui text-xs font-medium text-sand/60">Skies</h2>
                <ul className="space-y-3">
                  {keepsakes.skies.map((sk) => (
                    <li key={sk.id} className="space-y-2">
                      <Sky seed={sk.id} shapes={sk.shapes ?? []} label={`Constellations from ${new Date(sk.at).toLocaleDateString([], { month: 'short', day: 'numeric' })}`} />
                      <Myths shapes={sk.shapes ?? []} />
                    </li>
                  ))}
                </ul>
              </section>
            )}

            {/* Pebbles (075): left by visitors to your open Cabin. Never who. */}
            {!!pebbles?.length && (
              <section className="space-y-2" aria-labelledby="pb-title">
                <h2 id="pb-title" className="font-ui text-xs font-medium text-sand/60">Pebbles by the door</h2>
                <ul className="flex flex-wrap gap-2" aria-label={pebbles.length === 1 ? 'One pebble' : `${pebbles.length} pebbles`}>
                  {pebbles.map((p, i) => (
                    <li key={i} className="flex h-9 w-9 items-center justify-center rounded-full bg-white/[0.05] text-sand/70" title={p.day}>
                      <Pebble kind={p.kind} size={16} />
                    </li>
                  ))}
                </ul>
                <p className="font-ui text-xs text-sand/45">Left by visitors to your open Cabin. Nobody is told who.</p>
              </section>
            )}

            {/* Driftwood wall (069): lines your crew carved. Hide or report any. */}
            <section className="space-y-2" aria-labelledby="dw-title">
              <h2 id="dw-title" className="font-ui text-xs font-medium text-sand/60">Driftwood wall</h2>
              <DriftwoodList
                notes={data.driftwood ?? []}
                owner
                onHide={(id) => void hideNote(id)}
                onReport={(id, reason) => void reportNote({ note: id, reason })}
              />
            </section>

            {member && (
              <>
                <div className="grid grid-cols-2 gap-2">
                  <Button variant="glass" onClick={() => setSheet('avatar')}>
                    <Pencil size={16} aria-hidden="true" /> Avatar
                  </Button>
                  <Button variant="glass" onClick={() => setSheet('note')}>
                    <StickyNote size={16} aria-hidden="true" /> {data.note ? 'Note' : 'Pin a note'}
                  </Button>
                </div>
                <fieldset className="space-y-2">
                  <legend className="font-ui text-xs font-medium text-sand/60">Blanket</legend>
                  <div className="flex flex-wrap gap-2">
                    {(Object.keys(ACCENTS) as Accent[]).map((a) => {
                      const on = data.cabin?.blanket === a
                      return (
                        <button
                          key={a}
                          type="button"
                          aria-pressed={on}
                          aria-label={`${a} blanket`}
                          disabled={cabinState.isLoading}
                          onClick={() => saveCabin({ wood: data.cabin?.wood ?? 'teak', blanket: a })}
                          className={cn(
                            'press h-11 w-11 rounded-full outline-none focus-visible:ring-2 focus-visible:ring-seafoam/70',
                            on && 'ring-2 ring-sand ring-offset-2 ring-offset-ocean-deep',
                          )}
                          style={{ background: ACCENTS[a] }}
                        />
                      )
                    })}
                  </div>
                  {cabinState.error && <p role="alert" className="font-ui text-xs text-coral">{errorText(cabinState.error)}</p>}
                </fieldset>
              </>
            )}
          </>
        )}
      </div>

      <AnimatePresence>
        {sheet === 'avatar' && data?.alias && (
          <Sheet key="avatar" title="Your avatar" onClose={() => setSheet(null)}>
            <AvatarBuilder
              initial={data.avatar}
              saving={avatarState.isLoading}
              error={errorText(avatarState.error)}
              onSave={(spec) => saveAvatar(spec).unwrap().then(() => setSheet(null), () => {})}
            />
          </Sheet>
        )}
        {sheet === 'wall' && data?.alias && crew && (
          <Sheet key="wall" title="Your Crew wall" onClose={() => setSheet(null)}>
            <CrewWallPicker
              crew={crew.crew}
              saving={wallState.isLoading}
              onSave={(ids) => setWall(ids).unwrap().then(() => setSheet(null), () => {})}
            />
          </Sheet>
        )}
        {sheet === 'note' && data?.alias && (
          <Sheet key="note" title="Your note" onClose={() => setSheet(null)}>
            <NoteEditor
              note={data.note}
              saving={noteState.isLoading}
              error={errorText(noteState.error)}
              onSave={(body) => saveNote(body).unwrap().then(() => setSheet(null), () => {})}
            />
          </Sheet>
        )}
      </AnimatePresence>
    </div>
  )
}
