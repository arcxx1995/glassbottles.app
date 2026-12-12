import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { pushConfigured, pushToUser, type Payload } from '../_shared/push.ts'

// push-gathering — wakes members who asked to be told when someone starts a
// gathering now (migration 068, start_shift_now) or opens a table (070). The database picks who and
// rate-limits each person; this only sends. The push names no one.

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!
const SERVICE_ROLE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
const supabase = createClient(SUPABASE_URL, SERVICE_ROLE_KEY)

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } })

const WAKE: Record<string, (room: string) => Payload> = {
  quiet_shift: (room) => ({
    title: 'A Quiet Shift is starting',
    body: 'A member is settling in to work. Pull up a desk?',
    url: `/gatherings/${room}`,
  }),
  deep_water: (room) => ({
    title: 'Someone would like to talk',
    body: 'A member opened a Deep Water table: 15 quiet minutes, one card at a time.',
    url: `/gatherings/${room}`,
  }),
  chain_story: (room) => ({
    title: 'A story is waiting for its next line',
    body: 'A member opened a Chain Story table. One line each, six rounds.',
    url: `/gatherings/${room}`,
  }),
  tidy_tide: (room) => ({
    title: 'A Tidy Tide is starting',
    body: 'Fifteen minutes of small chores, side by side.',
    url: `/gatherings/${room}`,
  }),
  sand_drawing: (room) => ({
    title: 'Someone is drawing in the sand',
    body: 'A member opened a Sand Drawing table. Ten minutes, no words needed.',
    url: `/gatherings/${room}`,
  }),
  blackout_tide: (room) => ({
    title: 'A Blackout Tide is starting',
    body: 'One old page, ten minutes. Keep the words you like; the rest goes dark.',
    url: `/gatherings/${room}`,
  }),
  sea_shanty: (room) => ({
    title: 'Someone is making a sea shanty',
    body: 'A member opened a Sea Shanty table. Pick an instrument, tap a few beats.',
    url: `/gatherings/${room}`,
  }),
  constellation: (room) => ({
    title: 'Constellation Night is gathering',
    body: 'Join a few stars into a shape and give it a name.',
    url: `/gatherings/${room}`,
  }),
}

const ROUTINE: Payload = {
  title: 'Time for your routine',
  body: 'A small anchor for the day, one step at a time.',
  url: '/routines',
}

const ACTIVITY: Record<string, string> = {
  quiet_shift: 'a Quiet Shift', deep_water: 'Deep Water', chain_story: 'a Chain Story',
  sand_drawing: 'a Sand Drawing', tidy_tide: 'a Tidy Tide', blackout_tide: 'a Blackout Tide',
  sea_shanty: 'a Sea Shanty', constellation: 'Constellation Night', quiz: 'Quiz Against the Sea',
}

const UUID = /^[0-9a-f-]{36}$/i

Deno.serve(async (req) => {
  if (req.headers.get('Authorization')?.replace('Bearer ', '') !== SERVICE_ROLE_KEY) {
    return json({ error: 'Unauthorized' }, 401)
  }
  if (req.method !== 'POST') return new Response('Method not allowed', { status: 405 })
  if (!pushConfigured) return json({ pushed: false, reason: 'VAPID not configured' })

  const { kind, room_id, user_ids, alias, activity } = (await req.json().catch(() => ({}))) as {
    kind?: string
    room_id?: string
    user_ids?: string[]
    alias?: string
    activity?: string
  }
  if (!Array.isArray(user_ids)) return json({ error: 'user_ids required' }, 400)
  // Anchor Routines (073): the member's own reminder, no room.
  // Crew invites and later notices (075) name the activity; an invite names the
  // crewmate's alias (crew already know each other's alias).
  const label = ACTIVITY[activity ?? ''] ?? 'a gathering'
  const who = typeof alias === 'string' && /^[\p{L}\p{N} '-]{1,40}$/u.test(alias) ? alias : 'A crewmate'
  const make =
    kind === 'routine' ? () => ROUTINE
    : kind === 'echo_turn' ? () => ({ title: 'Your turn in Echoes', body: 'Something washed up for you to draw or describe. You have a day.', url: '/echoes' })
    : kind === 'crew_now' ? (room: string) => ({ title: `${who} is gathering`, body: `Join them for ${label}?`, url: `/gatherings/${room}` })
    : kind === 'notice_soon' ? (room: string) => ({ title: 'Your Quiet Shift starts soon', body: 'Your desk is waiting.', url: '/gatherings' })
    : kind ? WAKE[kind] : undefined
  if (!make || (kind !== 'routine' && kind !== 'echo_turn' && (!room_id || !UUID.test(room_id)))) {
    return json({ error: 'kind and room_id required' }, 400)
  }
  const payload = make(room_id ?? '')
  await Promise.all(user_ids.filter((u) => UUID.test(u)).slice(0, 500).map((u) => pushToUser(supabase, u, payload)))
  return json({ pushed: true })
})
