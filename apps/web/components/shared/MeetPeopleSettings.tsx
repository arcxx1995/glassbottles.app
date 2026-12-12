'use client'

import Switch from '@/components/ui/Switch'
import { cn } from '@/lib/utils'
import { DIGEST_TYPES } from '@/lib/wave2'
import {
  useGetWave2PrefsQuery,
  useSetDeckVisibleMutation,
  useSetDigestMutation,
  useSetInterestsMutation,
  useSetOpenHouseMutation,
} from '@/store/api/bottleApi'

// Wave 2 settings (075): interests, Open House, the Deck, the daily digest.

const hourLabel = (h: number) => new Date(2000, 0, 1, h).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })

function Toggle({ label, meta, checked, onChange }: { label: string; meta: string; checked: boolean; onChange: (v: boolean) => void }) {
  return (
    <div className="flex items-center gap-4 py-3">
      <span className="min-w-0 flex-1">
        <span className="block font-ui text-sm text-sand/90">{label}</span>
        <span className="block font-ui text-xs text-sand/45">{meta}</span>
      </span>
      <Switch checked={checked} onChange={onChange} label={label} />
    </div>
  )
}

export default function MeetPeopleSettings() {
  const { data, isLoading } = useGetWave2PrefsQuery()
  const [setInterests] = useSetInterestsMutation()
  const [setOpenHouse] = useSetOpenHouseMutation()
  const [setDeck] = useSetDeckVisibleMutation()
  const [setDigest] = useSetDigestMutation()

  if (isLoading) return <div className="m-4 h-24 rounded-2xl skeleton" />
  if (!data) {
    return <p className="px-4 py-3 font-ui text-sm text-sand/55">Open your Cabin first; these settings live with it.</p>
  }
  const picked = new Set(data.interests)
  const toggleTag = (tag: string) => {
    const next = picked.has(tag) ? data.interests.filter((t) => t !== tag) : [...data.interests, tag]
    if (next.length <= 5) void setInterests(next)
  }
  const types = new Set(data.digest_types)

  return (
    <div className="divide-y divide-white/[0.06] px-4">
      <fieldset className="space-y-2 py-3">
        <legend className="font-ui text-sm text-sand/90">Interests</legend>
        <p className="font-ui text-xs text-sand/45">
          Up to five. They help match pen pals and order the noticeboard; they&rsquo;re never shown on your Cabin.
        </p>
        <div className="flex flex-wrap gap-1.5">
          {data.tags.map((t) => {
            const on = picked.has(t.tag)
            return (
              <button
                key={t.tag}
                type="button"
                aria-pressed={on}
                disabled={!on && picked.size >= 5}
                onClick={() => toggleTag(t.tag)}
                className={cn(
                  'press h-9 rounded-full px-3 font-ui text-xs outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60 disabled:opacity-40',
                  on ? 'bg-seafoam text-ocean-deep' : 'bg-white/[0.06] text-sand/75 hover:bg-white/[0.1]',
                )}
              >
                {t.label}
              </button>
            )
          })}
        </div>
      </fieldset>
      <Toggle
        label="Open House"
        meta="Members who aren't crew can wander into your Cabin and leave a pebble. They see your room and pinned note, nothing else."
        checked={data.open_house}
        onChange={(v) => void setOpenHouse(v)}
      />
      <Toggle
        label="Show me on deck"
        meta="Crew can see when you're around and what you're doing. Off: you stay below deck."
        checked={data.deck_visible}
        onChange={(v) => void setDeck(v)}
      />
      <div className="space-y-2 py-3">
        <label htmlFor="digest-hour" className="block font-ui text-sm text-sand/90">Daily digest</label>
        <p className="font-ui text-xs text-sand/45">
          One gentle note a day about what washed up, by push if you&rsquo;ve turned it on, otherwise by email.
        </p>
        <select
          id="digest-hour"
          value={data.digest_hour ?? 'off'}
          onChange={(e) => void setDigest({ hour: e.target.value === 'off' ? null : Number(e.target.value), types: data.digest_types })}
          className="h-11 rounded-full bg-white/[0.06] px-3 font-ui text-sm text-sand outline-none focus-visible:ring-2 focus-visible:ring-seafoam/60"
        >
          <option value="off">Off</option>
          {Array.from({ length: 24 }, (_, h) => <option key={h} value={h}>{hourLabel(h)}</option>)}
        </select>
        {data.digest_hour !== null && (
          <div className="space-y-1.5 pt-1">
            {DIGEST_TYPES.map((t) => (
              <label key={t.value} className="flex items-center gap-2 font-ui text-sm text-sand/80">
                <input
                  type="checkbox"
                  checked={types.has(t.value)}
                  onChange={(e) => void setDigest({
                    hour: data.digest_hour,
                    types: e.target.checked ? [...data.digest_types, t.value] : data.digest_types.filter((x) => x !== t.value),
                  })}
                  className="h-4 w-4 accent-seafoam"
                />
                {t.label}
              </label>
            ))}
          </div>
        )}
      </div>
    </div>
  )
}
