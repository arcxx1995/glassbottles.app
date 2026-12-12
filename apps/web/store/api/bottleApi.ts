import { createApi, fetchBaseQuery } from '@reduxjs/toolkit/query/react'
import { createClient } from '@/lib/supabase/client'
import type { Bottle, DailyQuota, ReportReason } from '@/types'
import type { AtelierPiece, BottleStyle, Weather } from '@/lib/dressing'
import { hasAccess } from '@/lib/keeper'

/** Lightweight shape for floating bottles — only what the sea renders.
 *  No message/receiver fields leak; just id (key) and day_key (date label). */
export interface SailingBottle {
  id: string
  message: string
  sent_at: string
  day_key: string
  /** Your own dressing — your sea shows the bottle you threw (042). */
  style?: BottleStyle | null
}

/** A sent bottle that was matched but whose "delivered" toast the sender has
 *  not yet acknowledged. Drives the persistent DeliveredBanner. No receiver
 *  fields — anonymity enforced at the RPC level. */
export interface UnackedDeliveredBottle {
  id: string
  sent_at: string
  received_at: string
  day_key: string
  /** How far it drifted — UTC-offset gap band, never a place (migration 039). */
  drift_band?: 'same' | 'near' | 'far' | 'distant' | null
}

export interface TodayBottleStatus {
  quota: DailyQuota
  sentBottle: Bottle | null
  receivedBottle: Bottle | null
  sailingBottles: SailingBottle[]
  unackedDelivered: UnackedDeliveredBottle[]
  /** Consecutive local days with a throw (migration 039). */
  tides?: number
  /** Latest bottle the safety screen kept ashore, not yet acknowledged
   *  (043; crisis since 052). Its throw for the day is already restored. */
  heldBottle?: HeldBottle | null
  /** Own bottles a stranger said reached them, not yet seen (044). */
  ripples?: { id: string; rippled_at: string }[]
  /** Moby Dick's window today, if it surfaces, and whether you've spotted it (058). */
  whale?: { start: string; end: string; spotted: boolean } | null
}

/** A bottle the safety screen kept ashore — its words come back to rewrite. */
export interface HeldBottle {
  id: string
  message: string
  screen_reason: string | null
  day_key: string
}

export interface SendBottleRequest {
  message: string
  style?: BottleStyle
  weather?: Weather | null
}

export interface BottleCountResponse {
  count: number
  date: string
}

/** Precomputed public landing stats (migration 021). */
export interface PublicStats {
  adriftCount: number
  totalCount: number
}

/** Keeper membership (migration 041). access_until decides access; the
 *  server re-checks with is_keeper() on every paid action. */
export interface Membership {
  plan: 'monthly' | 'yearly' | 'lifetime'
  status: string
  access_until: string
  keeper_since: string
}

/** Letters to yourself (migration 047): arrived ones whole, waiting ones sealed. */
export interface FutureBottles {
  arrived: {
    id: string
    message: string
    style: BottleStyle | null
    weather: Weather | null
    created_at: string
    delivered_at: string
    read_at: string | null
  }[]
  waiting: { id: string; deliver_on: string }[]
  can_send_after: string | null
}

export interface KeeperState {
  membership: Membership | null
  isKeeper: boolean
  foundingSpotsLeft: number
}

export interface AccountNotice {
  id: string
  kind: 'warn' | 'suspended' | 'banned' | 'lifted' | 'report_outcome'
  body: string
  at: string
}

/** A member's own Cabin (migration 067). `member` false with no alias = never
 *  had one; false with an alias = lapsed, the Cabin is frozen read-only. */
export type Battery = 'full' | 'half' | 'low'
export interface WallMate { id?: string; alias: string; avatar: unknown }
export interface DriftNote { id: string; alias: string; avatar: unknown; body: string; at: string; mine: boolean }

export interface CabinState {
  member: boolean
  alias?: string
  can_reroll?: boolean
  avatar?: unknown // drawn only through normalizeAvatar
  cabin?: { wood: string; blanket: string }
  battery?: Battery
  crew_wall?: WallMate[]
  driftwood?: DriftNote[]
  note?: { body: string; state: 'pending' | 'ok' | 'held'; reason: string | null } | null
}

/** Gatherings (migration 068). People are pseudonymous public ids, never user ids. */
export interface GatheringRoomSummary {
  id: string
  length: 25 | 50
  starts_at: string
  ends_at: string
  here: number
  started_by_member: boolean
}
export type TableKind = 'deep_water' | 'chain_story' | 'sand_drawing' | 'tidy_tide' | 'blackout_tide' | 'sea_shanty' | 'constellation'
export interface Gatherings {
  server_now: string
  next_shift: string
  wake_me: boolean
  current: string | null
  current_kind: 'quiet_shift' | 'night_watch' | 'quiz' | TableKind | null
  rooms: GatheringRoomSummary[]
  /** Tables waiting for company, by kind (070). */
  waiting: Partial<Record<TableKind, number>>
}
export interface RoomSeat {
  /** Tidy Tide (073): a chore category, never the chore. */
  icon?: string | null
  id: string
  alias: string
  avatar: unknown
  done: boolean
  me: boolean
  can_keep: boolean
  kept: boolean
  crew: boolean
}
export interface DeepWaterAnswer {
  mine: boolean
  pass: boolean
  body: string | null
  state: 'pending' | 'ok' | 'held'
  reason: string | null
}
export interface DeepWaterCard {
  seq: number
  level: 'shallows' | 'open' | 'deep'
  body: string
  mine: boolean
  answers: DeepWaterAnswer[]
}
export interface StoryLine {
  turn: number
  alias: string
  mine: boolean
  body: string
  state: 'pending' | 'ok' | 'held'
  reason: string | null
}
export interface Keepsakes {
  stories: { id: string; at: string; prompt: string; lines: { alias: string; body: string }[] }[]
  drawings: { id: string; at: string; prompt: string | null; strokes: { c: number; p: [number, number][] }[] }[]
  /** Wave 3a (076). */
  poems?: { id: string; at: string; page: string; source: string; author: string; poems: BlackoutPoem[] | null }[]
  loops?: { id: string; at: string; rows: ShantyRow[] | null }[]
  reels?: { id: string; at: string; prompt: string; items: EchoItem[] | null }[]
  skies?: { id: string; at: string; shapes: { alias: string; mine: boolean; stars: number[]; myth: string }[] | null }[]
}
export interface QuizQuestion {
  seq: number
  topic: string
  body: string
  options: string[]
  answer: number | null
  team: number | null
  mine: number | null
  picks: { alias: string; choice: number }[] | null
  reactions: { alias: string; mine: boolean; reaction: number }[] | null
}
export interface EchoItem { kind: 'draw' | 'describe' | 'prompt'; body: string | null; strokes: { c: number; p: [number, number][] }[] | null; alias?: string }
export interface EchoChain {
  id: string
  begun: boolean
  finished: boolean
  players: number
  turns_done: number
  my_turn_done: boolean
  my_turn: null | {
    kind: 'draw' | 'describe'
    due_at: string
    state: 'open' | 'pending' | 'ok' | 'held'
    reason: string | null
    body: string | null
    strokes: EchoItem['strokes']
    respond_to: EchoItem
  }
  reel: null | { prompt: string; items: EchoItem[] }
}
export interface BlackoutPoem { alias: string; mine: boolean; words: number[] }
export interface ShantyRow { instrument: number; steps: number; alias?: string; mine?: boolean }
export interface WatchLine { id: string; alias: string; mine: boolean; preset: number | null; body: string | null; state: 'ok' | 'pending' | 'held'; reason: string | null }
export interface SkyShape { alias: string; mine: boolean; stars: number[]; named: boolean; myth: string | null; state: 'pending' | 'ok' | 'held' | null; reason: string | null }
export interface SandStroke { id: number; c: number; p: [number, number][]; mine: boolean }
export interface Room {
  id: string
  kind: 'quiet_shift' | 'night_watch' | 'quiz' | TableKind
  length: number
  /** Null while a table waits for company (070). */
  starts_at: string | null
  ends_at: string | null
  server_now: string
  begun: boolean
  closed: boolean
  cap: number
  min: number
  my_turn_to_draw?: boolean
  cards?: DeepWaterCard[]
  /** Chain Story (071) and Sand Drawing: the opening line or prompt. */
  prompt?: string | null
  turn?: number
  turns?: number
  writer?: string | null
  wrote_this_turn?: boolean
  lines?: StoryLine[]
  /** Wave 3a (076). Night Watch returns WatchLine[] in `lines`. */
  wrote_free_line?: boolean
  page?: { body: string; source: string; author: string } | null
  my_words?: number[]
  gallery?: BlackoutPoem[] | null
  rows?: ShantyRow[]
  shapes?: SkyShape[]
  /** Quiz Against the Sea (077). */
  seq?: number
  target?: number
  score?: number
  questions?: QuizQuestion[]
  me: { id: string; goal: string | null; done: boolean; here: boolean; stayed: boolean }
  seats: RoomSeat[]
}
export interface CrewMate { id: string; alias: string; avatar: unknown; since: string; battery: Battery; on_wall: boolean; weather?: string | null }

/** Wave 1 (073). */
export interface Barometer {
  today: { weather: string; shared: boolean } | null
  history: { day: string; weather: string }[]
  care: boolean
}
export interface Untangle { id: string; task: string; steps: { text: string; done: boolean }[]; at: string }
export interface Untangles { left: number; items: Untangle[] }
export interface Chore { id: string; label: string; category: string }
export interface RoutineStep { label: string; minutes: number }
export interface Routine { id: string; name: string; steps: RoutineStep[]; remind_at: string | null; done: number[] }

/** Letters (069). The writer's own letters never say whether they arrived or were read. */
export interface Letter {
  id: string
  mine: boolean
  body: string
  at: string
  unread?: boolean
  slow?: boolean
  state?: 'pending' | 'held' | 'sent'
  reason?: string | null
}
export interface LetterThread {
  member: { id: string; alias: string; avatar: unknown; crew: boolean; battery: Battery | null }
  can_write: boolean
  letters: Letter[]
}
export interface LetterSummary {
  id: string
  alias: string
  avatar: unknown
  crew: boolean
  battery: Battery | null
  unread: number
  last_at: string | null
}
/** A crewmate's Cabin, as a visitor sees it. */
export interface VisitCabin {
  id: string
  alias: string
  avatar: unknown
  cabin: { wood: string; blanket: string }
  battery: Battery
  weather?: string | null
  note: string | null
  crew_wall: WallMate[]
  driftwood: DriftNote[]
  my_note: { body: string; state: 'pending' | 'ok' | 'held'; reason: string | null } | null
  can_write: boolean
}
export interface Crew { cap: number; crew: CrewMate[] }

// Wave 2, meet people (075).
export type RoomKind = 'quiet_shift' | 'deep_water' | 'chain_story' | 'sand_drawing' | 'tidy_tide' | 'night_watch'
  | 'blackout_tide' | 'sea_shanty' | 'constellation' | 'quiz'
export interface DeckMate {
  id: string
  alias: string
  avatar: unknown
  online: boolean
  battery: Battery | null
  weather?: string | null
  activity: { room: string; kind: RoomKind; joinable: boolean } | null
}
export interface Deck { visible: boolean; crew: DeckMate[] }
export interface Notice {
  id: string
  kind: RoomKind
  now: boolean
  starts_at: string
  length: number | null
  seats_left: number
  alias: string
  avatar: unknown
  mine: boolean
  crew: boolean
  taken: boolean
  room: string | null
}
export interface Wave2Prefs {
  interests: string[]
  open_house: boolean
  deck_visible: boolean
  digest_hour: number | null
  digest_types: string[]
  tags: { tag: string; label: string }[]
}
export interface WanderCabin {
  id: string
  alias: string
  avatar: unknown
  cabin: { wood: string; blanket: string }
  note: string | null
  left_pebble: boolean
}
export type PebbleKind = 'shell' | 'star' | 'wave' | 'feather' | 'lantern'
export interface PenPal {
  opted_in: boolean
  week: string
  pair: null | {
    id: string
    prompt: string
    since: string
    open: boolean
    alias: string
    avatar: unknown
    sent: number
    can_write: boolean
    kept: boolean
    crew: boolean
    letters: Letter[]
  }
}

/** One Supabase RPC, with its error message as the error. */
async function rpc<T>(fn: string, args?: Record<string, unknown>) {
  const { data, error } = await createClient().rpc(fn, args)
  if (error) return { error: { status: 'CUSTOM_ERROR' as const, error: error.message } }
  return { data: data as T }
}

export const bottleApi = createApi({
  reducerPath: 'bottleApi',
  baseQuery: fetchBaseQuery({ baseUrl: '/api' }),
  tagTypes: ['BottleStatus', 'ReceivedBottles', 'BottleCount', 'Membership', 'Future', 'Notices', 'Cabin',
    'Gatherings', 'Room', 'Crew', 'Letters', 'Letter', 'LettersUnread', 'Visit', 'Keepsakes', 'Strokes',
    'Barometer', 'Untangles', 'Chores', 'Routines', 'Deck', 'Notices2', 'Prefs2', 'Pebbles', 'PenPal', 'Quiz', 'Echoes'],
  endpoints: (builder) => ({
    // Reads go straight to Supabase via SECURITY DEFINER RPCs (migration 014) —
    // no Vercel Function in the path, so polling costs zero compute. The RPCs
    // derive identity from auth.uid() and return only anonymity-safe columns.
    getTodayBottleStatus: builder.query<TodayBottleStatus, void>({
      queryFn: async () => {
        const supabase = createClient()
        const { data, error } = await supabase.rpc('get_today_bottle_status')
        if (error) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error.message } }
        }
        return { data: data as TodayBottleStatus }
      },
      providesTags: ['BottleStatus'],
    }),
    sendBottle: builder.mutation<Bottle, SendBottleRequest>({
      // Single atomic Supabase RPC (migration 024) — replaces the
      // /api/bottles/send Vercel route. One round trip, no Function cold start.
      queryFn: async ({ message, style, weather }) => {
        const supabase = createClient()
        const { data, error } = await supabase.rpc('send_bottle', {
          p_message: message,
          p_style: style && Object.keys(style).length ? style : null,
          p_weather: weather ?? null,
        })
        if (error) {
          // Surface the SQLSTATE so the UI can distinguish "already sent" (23505)
          // from a real failure. RTK's CUSTOM_ERROR carries it on `data`.
          return {
            error: {
              status: 'CUSTOM_ERROR' as const,
              error: error.message,
              data: { code: error.code },
            },
          }
        }
        return { data: data as Bottle }
      },
      // Optimistic: flip today's quota.has_sent the instant the throw fires so
      // "Sent today ✓", the drift copy and the DailyTimer appear immediately
      // instead of waiting on the round trip (the old perceived freeze). The
      // BottleStatus invalidation then reconciles with server truth (and swaps
      // the optimistic sea placeholder for the real bottle).
      async onQueryStarted(_arg, { dispatch, queryFulfilled }) {
        const patch = dispatch(
          bottleApi.util.updateQueryData(
            'getTodayBottleStatus',
            undefined,
            (draft) => {
              if (draft?.quota) draft.quota.has_sent = true
            }
          )
        )
        try {
          await queryFulfilled
        } catch {
          patch.undo()
        }
      },
      // Invalidate both status (quota + sent bottle) and the ambient counter so the
      // "X bottles in the ocean" display refreshes immediately after a successful throw.
      invalidatesTags: ['BottleStatus', 'BottleCount'],
    }),
    getReceivedBottles: builder.query<Bottle[], void>({
      queryFn: async () => {
        const supabase = createClient()
        const { data, error } = await supabase.rpc('get_received_bottles')
        if (error) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error.message } }
        }
        return { data: (data ?? []) as Bottle[] }
      },
      providesTags: ['ReceivedBottles'],
    }),
    // Sender dismisses the "Your bottle found someone" toast. Persisted in the
    // DB (delivered_ack_at) so the dismissal holds across reloads and devices.
    ackDeliveredBottles: builder.mutation<void, void>({
      queryFn: async () => {
        const supabase = createClient()
        const { error } = await supabase.rpc('ack_delivered_bottles')
        if (error) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error.message } }
        }
        return { data: undefined }
      },
      invalidatesTags: ['BottleStatus'],
    }),
    // Read and report are Supabase RPCs (migration 038), off Vercel like
    // send_bottle — opening a bottle marks it read, so this is a hot path.
    // Each returns false when the bottle is not the caller's received bottle.
    // The sender has seen (or picked up to rewrite) a held bottle (043).
    ackHeldBottle: builder.mutation<void, string>({
      queryFn: async (bottleId) => {
        const supabase = createClient()
        const { error } = await supabase.rpc('ack_held_bottle', { p_bottle_id: bottleId })
        if (error) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error.message } }
        }
        return { data: undefined }
      },
      // Hide it at once; the refetch confirms.
      async onQueryStarted(_id, { dispatch, queryFulfilled }) {
        const patch = dispatch(
          bottleApi.util.updateQueryData('getTodayBottleStatus', undefined, (draft) => {
            draft.heldBottle = null
          }),
        )
        queryFulfilled.catch(patch.undo)
      },
      invalidatesTags: ['BottleStatus'],
    }),
    // "This reached me" — the receiver's one quiet answer (044). Optimistic:
    // the button settles at once; a failure rolls it back.
    rippleBottle: builder.mutation<void, string>({
      queryFn: async (bottleId) => {
        const supabase = createClient()
        const { error } = await supabase.rpc('ripple_bottle', { p_bottle_id: bottleId })
        if (error) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error.message } }
        }
        return { data: undefined }
      },
      async onQueryStarted(bottleId, { dispatch, queryFulfilled }) {
        const patch = dispatch(
          bottleApi.util.updateQueryData('getReceivedBottles', undefined, (draft) => {
            const b = draft.find((x) => x.id === bottleId)
            if (b) b.rippled_at = new Date().toISOString()
          }),
        )
        queryFulfilled.catch(patch.undo)
      },
    }),
    // Keep (or let go of) a received bottle as a keepsake (045). Optimistic.
    keepBottle: builder.mutation<void, { id: string; keep: boolean }>({
      queryFn: async ({ id, keep }) => {
        const supabase = createClient()
        const { error } = await supabase.rpc('keep_bottle', { p_bottle_id: id, p_keep: keep })
        if (error) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error.message } }
        }
        return { data: undefined }
      },
      async onQueryStarted({ id, keep }, { dispatch, queryFulfilled }) {
        const patch = dispatch(
          bottleApi.util.updateQueryData('getReceivedBottles', undefined, (draft) => {
            const b = draft.find((x) => x.id === id)
            if (b) b.kept_at = keep ? new Date().toISOString() : null
          }),
        )
        queryFulfilled.catch(patch.undo)
      },
    }),
    // The sender has seen their ripples (044).
    ackRipples: builder.mutation<void, void>({
      queryFn: async () => {
        const supabase = createClient()
        const { error } = await supabase.rpc('ack_ripples')
        if (error) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error.message } }
        }
        return { data: undefined }
      },
      async onQueryStarted(_arg, { dispatch, queryFulfilled }) {
        const patch = dispatch(
          bottleApi.util.updateQueryData('getTodayBottleStatus', undefined, (draft) => {
            draft.ripples = []
          }),
        )
        queryFulfilled.catch(patch.undo)
      },
      invalidatesTags: ['BottleStatus'],
    }),
    markBottleRead: builder.mutation<void, string>({
      queryFn: async (bottleId) => {
        const supabase = createClient()
        const { data, error } = await supabase.rpc('mark_bottle_read', {
          p_bottle_id: bottleId,
        })
        if (error || data !== true) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error?.message ?? 'Bottle not found' } }
        }
        return { data: undefined }
      },
      // Optimistic: the unread dot, nav badge and ReceivedBanner all read this
      // cache, so they clear the instant the bottle opens. Server state then
      // already matches — no refetch.
      async onQueryStarted(bottleId, { dispatch, queryFulfilled }) {
        const patch = dispatch(
          bottleApi.util.updateQueryData('getReceivedBottles', undefined, (draft) => {
            const b = draft.find((x) => x.id === bottleId)
            if (b) {
              b.is_read = true
              b.read_at ??= new Date().toISOString()
            }
          })
        )
        try {
          await queryFulfilled
        } catch {
          patch.undo()
        }
      },
    }),
    reportBottle: builder.mutation<void, { bottleId: string; reason: ReportReason }>({
      queryFn: async ({ bottleId, reason }) => {
        const supabase = createClient()
        // 065: waits for an admin. The live site keeps report_bottle until cutover.
        const { data, error } = await supabase.rpc('report_bottle_for_review', {
          p_bottle_id: bottleId,
          p_reason: reason,
        })
        if (error || data !== true) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error?.message ?? 'Bottle not found' } }
        }
        return { data: undefined }
      },
      // Optimistic: a reported bottle leaves the shelf at once (038 keeps it
      // out of get_received_bottles); a failed report puts it back.
      async onQueryStarted({ bottleId }, { dispatch, queryFulfilled }) {
        const patch = dispatch(
          bottleApi.util.updateQueryData('getReceivedBottles', undefined, (draft) =>
            draft.filter((x) => x.id !== bottleId)
          )
        )
        try {
          await queryFulfilled
        } catch {
          patch.undo()
        }
      },
    }),
    // Ambient social proof counter — total bottles thrown today across all users.
    // No PII. Refreshes every 5 minutes; not critical-path.
    getBottleCount: builder.query<BottleCountResponse, void>({
      queryFn: async () => {
        const supabase = createClient()
        const { data, error } = await supabase.rpc('get_todays_bottle_count')
        if (error) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error.message } }
        }
        return {
          data: {
            count: (data as number | null) ?? 0,
            date: new Date().toISOString().split('T')[0],
          },
        }
      },
      providesTags: ['BottleCount'],
    }),

    // Public landing-page stats — reads ONE precomputed row (migration 021),
    // never a live COUNT. Granted to anon, so it works unauthenticated.
    //   adrift_count = undelivered bottles at sea now (refreshed hourly)
    //   total_count  = all bottles ever thrown (refreshed daily)
    getPublicStats: builder.query<PublicStats, void>({
      queryFn: async () => {
        const supabase = createClient()
        const { data, error } = await supabase.rpc('get_public_stats')
        if (error) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error.message } }
        }
        // RPC returns a single-row set.
        const row = Array.isArray(data) ? data[0] : data
        return {
          data: {
            adriftCount: row?.adrift_count ?? 0,
            totalCount: row?.total_count ?? 0,
          },
        }
      },
    }),

    // Moby Dick (058): the lifetime sighting count, or 0 if nothing was spotted.
    spotWhale: builder.mutation<number, void>({
      queryFn: async () => {
        const supabase = createClient()
        const { data, error } = await supabase.rpc('spot_whale')
        if (error) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error.message } }
        }
        return { data: data as number }
      },
      invalidatesTags: ['BottleStatus'],
    }),

    // Letters to yourself (047).
    getFutureBottles: builder.query<FutureBottles, void>({
      queryFn: async () => {
        const supabase = createClient()
        const { data, error } = await supabase.rpc('get_future_bottles')
        if (error) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error.message } }
        }
        return { data: data as FutureBottles }
      },
      providesTags: ['Future'],
    }),
    sendFutureBottle: builder.mutation<
      { id: string; deliver_on: string },
      { message: string; months: 1 | 6 | 12; style?: BottleStyle; weather?: Weather | null }
    >({
      queryFn: async ({ message, months, style, weather }) => {
        const supabase = createClient()
        const { data, error } = await supabase.rpc('send_future_bottle', {
          p_message: message,
          p_months: months,
          p_style: style && Object.keys(style).length ? style : null,
          p_weather: weather ?? null,
        })
        if (error) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error.message, data: { code: error.code } } }
        }
        return { data: data as { id: string; deliver_on: string } }
      },
      invalidatesTags: ['Future'],
    }),
    markFutureRead: builder.mutation<void, string>({
      queryFn: async (id) => {
        const supabase = createClient()
        const { error } = await supabase.rpc('mark_future_read', { p_id: id })
        if (error) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error.message } }
        }
        return { data: undefined }
      },
    }),

    // The Atelier catalog (042): readable by everyone signed in, changes only
    // by migration — fetched once per session, never refetched.
    getAtelier: builder.query<AtelierPiece[], void>({
      queryFn: async () => {
        const supabase = createClient()
        const { data, error } = await supabase
          .from('atelier_pieces')
          .select('kind, id, name, tier, look, sort, retired')
          .order('kind')
          .order('sort')
        if (error) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error.message } }
        }
        return { data: data as AtelierPiece[] }
      },
      keepUnusedDataFor: 24 * 60 * 60,
    }),

    // Own membership row (RLS) + founding spots, straight from Supabase.
    // Refreshed by the 'membership' realtime broadcast, never polled.
    getKeeper: builder.query<KeeperState, void>({
      queryFn: async () => {
        const supabase = createClient()
        const [m, spots] = await Promise.all([
          supabase
            .from('memberships')
            .select('plan, status, access_until, keeper_since')
            .maybeSingle(),
          supabase.rpc('founding_spots_left'),
        ])
        const error = m.error ?? spots.error
        if (error) {
          return { error: { status: 'CUSTOM_ERROR' as const, error: error.message } }
        }
        const membership = m.data as Membership | null
        return {
          data: {
            membership,
            isKeeper:
              hasAccess(membership?.access_until),
            foundingSpotsLeft: (spots.data as number | null) ?? 0,
          },
        }
      },
      providesTags: ['Membership'],
    }),

    // The Cabin (067). Every write returns the fresh Cabin, which replaces the
    // cached one, so no refetch.
    getMyCabin: builder.query<CabinState, void>({
      queryFn: () => rpc<CabinState>('get_my_cabin'),
      providesTags: ['Cabin'],
    }),
    rerollAlias: builder.mutation<CabinState, void>({
      queryFn: () => rpc<CabinState>('reroll_alias'),
      onQueryStarted: putCabin,
    }),
    saveAvatar: builder.mutation<CabinState, unknown>({
      queryFn: (avatar) => rpc<CabinState>('save_avatar', { p_avatar: avatar }),
      onQueryStarted: putCabin,
    }),
    saveCabin: builder.mutation<CabinState, { wood: string; blanket: string }>({
      queryFn: (cabin) => rpc<CabinState>('save_cabin', { p_cabin: cabin }),
      onQueryStarted: putCabin,
    }),
    saveCabinNote: builder.mutation<CabinState, string>({
      queryFn: (body) => rpc<CabinState>('save_cabin_note', { p_body: body }),
      onQueryStarted: putCabin,
    }),

    // Gatherings and crew (068).
    getGatherings: builder.query<Gatherings, void>({
      queryFn: () => rpc<Gatherings>('get_gatherings'),
      providesTags: ['Gatherings'],
    }),
    joinNextShift: builder.mutation<string, 25 | 50>({
      queryFn: (length) => rpc<string>('join_next_shift', { p_length: length }),
      invalidatesTags: ['Gatherings'],
    }),
    joinRoom: builder.mutation<string, string>({
      queryFn: (room) => rpc<string>('join_room', { p_room: room }),
      invalidatesTags: ['Gatherings'],
    }),
    startShiftNow: builder.mutation<string, 25 | 50>({
      queryFn: (length) => rpc<string>('start_shift_now', { p_length: length }),
      invalidatesTags: ['Gatherings'],
    }),
    setWakeMe: builder.mutation<boolean, boolean>({
      queryFn: (on) => rpc<boolean>('set_wake_me', { p_on: on }),
      invalidatesTags: ['Gatherings'],
    }),
    getRoom: builder.query<Room, string>({
      queryFn: (room) => rpc<Room>('get_room', { p_room: room }),
      providesTags: (_r, _e, room) => [{ type: 'Room', id: room }],
    }),
    setShiftGoal: builder.mutation<void, { room: string; goal: string }>({
      queryFn: ({ room, goal }) => rpc<void>('set_shift_goal', { p_room: room, p_goal: goal }),
      invalidatesTags: (_r, _e, { room }) => [{ type: 'Room', id: room }],
    }),
    tickShiftGoal: builder.mutation<void, { room: string; done: boolean }>({
      queryFn: ({ room, done }) => rpc<void>('tick_shift_goal', { p_room: room, p_done: done }),
      invalidatesTags: (_r, _e, { room }) => [{ type: 'Room', id: room }],
    }),
    leaveRoom: builder.mutation<void, string>({
      queryFn: (room) => rpc<void>('leave_room', { p_room: room }),
      invalidatesTags: (_r, _e, room) => ['Gatherings', { type: 'Room', id: room }],
    }),
    keepInTouch: builder.mutation<'kept' | 'crew', { room: string; member: string }>({
      queryFn: ({ room, member }) => rpc<'kept' | 'crew'>('keep_in_touch', { p_room: room, p_member: member }),
      invalidatesTags: (_r, _e, { room }) => ['Crew', { type: 'Room', id: room }],
    }),
    findTable: builder.mutation<string, TableKind>({
      queryFn: (kind) => rpc<string>('find_table', { p_kind: kind }),
      invalidatesTags: ['Gatherings'],
    }),
    beginTable: builder.mutation<void, string>({
      queryFn: (room) => rpc<void>('begin_table', { p_room: room }),
      invalidatesTags: (_r, _e, room) => [{ type: 'Room', id: room }],
    }),
    drawCard: builder.mutation<void, { room: string; level: DeepWaterCard['level'] }>({
      queryFn: ({ room, level }) => rpc<void>('draw_card', { p_room: room, p_level: level }),
      invalidatesTags: (_r, _e, { room }) => [{ type: 'Room', id: room }],
    }),
    answerCard: builder.mutation<void, { room: string; body: string | null }>({
      queryFn: ({ room, body }) => rpc<void>('answer_card', { p_room: room, p_body: body }),
      invalidatesTags: (_r, _e, { room }) => [{ type: 'Room', id: room }],
    }),
    postStoryLine: builder.mutation<void, { room: string; body: string }>({
      queryFn: ({ room, body }) => rpc<void>('post_story_line', { p_room: room, p_body: body }),
      invalidatesTags: (_r, _e, { room }) => [{ type: 'Room', id: room }],
    }),
    getStrokes: builder.query<SandStroke[], string>({
      queryFn: (room) => rpc<SandStroke[]>('get_strokes', { p_room: room }),
      providesTags: (_r, _e, room) => [{ type: 'Strokes', id: room }],
    }),
    addStroke: builder.mutation<number, { room: string; c: number; p: [number, number][] }>({
      queryFn: ({ room, c, p }) => rpc<number>('add_stroke', { p_room: room, p_color: c, p_points: p }),
      invalidatesTags: (_r, _e, { room }) => [{ type: 'Strokes', id: room }],
    }),
    undoStroke: builder.mutation<void, string>({
      queryFn: (room) => rpc<void>('undo_stroke', { p_room: room }),
      invalidatesTags: (_r, _e, room) => [{ type: 'Strokes', id: room }],
    }),
    // Wave 1 (073).
    getBarometer: builder.query<Barometer, void>({
      queryFn: () => rpc<Barometer>('get_barometer'),
      providesTags: ['Barometer'],
    }),
    setBarometer: builder.mutation<Barometer, { weather: string; share: boolean }>({
      queryFn: ({ weather, share }) => rpc<Barometer>('set_barometer', { p_weather: weather, p_share: share }),
      async onQueryStarted(_a, { dispatch, queryFulfilled }) {
        try {
          const { data } = await queryFulfilled
          dispatch(bottleApi.util.upsertQueryData('getBarometer', undefined, data))
        } catch {
          /* the picker shows the error */
        }
      },
    }),
    getUntangles: builder.query<Untangles, void>({
      queryFn: () => rpc<Untangles>('get_untangles'),
      providesTags: ['Untangles'],
    }),
    // The model call runs in the untangle edge function, which saves the result.
    untangle: builder.mutation<{ untangle?: Untangle; crisis?: boolean }, string>({
      queryFn: async (task) => {
        const { data, error } = await createClient().functions.invoke<{ untangle?: Untangle; crisis?: boolean; error?: string }>(
          'untangle', { body: { task }, timeout: 30_000 },
        )
        if (error || !data || data.error) {
          let code = data?.error ?? 'unavailable'
          const ctx = (error as { context?: Response } | null)?.context
          if (ctx && typeof ctx.json === 'function') code = ((await ctx.json().catch(() => ({}))) as { error?: string }).error ?? code
          return { error: { status: 'CUSTOM_ERROR' as const, error: code } }
        }
        return { data }
      },
      invalidatesTags: ['Untangles'],
    }),
    tickUntangle: builder.mutation<void, { id: string; step: number; done: boolean }>({
      queryFn: ({ id, step, done }) => rpc<void>('tick_untangle', { p_id: id, p_step: step, p_done: done }),
      invalidatesTags: ['Untangles'],
    }),
    deleteUntangle: builder.mutation<void, string>({
      queryFn: (id) => rpc<void>('delete_untangle', { p_id: id }),
      invalidatesTags: ['Untangles'],
    }),
    getChores: builder.query<Chore[], void>({
      queryFn: () => rpc<Chore[]>('get_chores'),
      providesTags: ['Chores'],
    }),
    addChore: builder.mutation<Chore[], { label: string; category: string }>({
      queryFn: ({ label, category }) => rpc<Chore[]>('add_chore', { p_label: label, p_category: category }),
      invalidatesTags: ['Chores'],
    }),
    removeChore: builder.mutation<Chore[], string>({
      queryFn: (id) => rpc<Chore[]>('remove_chore', { p_id: id }),
      invalidatesTags: ['Chores'],
    }),
    setTidyIcon: builder.mutation<void, { room: string; category: string }>({
      queryFn: ({ room, category }) => rpc<void>('set_tidy_icon', { p_room: room, p_category: category }),
      invalidatesTags: (_r, _e, { room }) => [{ type: 'Room', id: room }],
    }),
    getRoutines: builder.query<Routine[], void>({
      queryFn: () => rpc<Routine[]>('get_routines'),
      providesTags: ['Routines'],
    }),
    saveRoutine: builder.mutation<Routine[], { id: string | null; name: string; steps: RoutineStep[]; remindAt: string | null }>({
      queryFn: ({ id, name, steps, remindAt }) =>
        rpc<Routine[]>('save_routine', { p_id: id, p_name: name, p_steps: steps, p_remind_at: remindAt ?? '' }),
      invalidatesTags: ['Routines'],
    }),
    deleteRoutine: builder.mutation<Routine[], string>({
      queryFn: (id) => rpc<Routine[]>('delete_routine', { p_id: id }),
      invalidatesTags: ['Routines'],
    }),
    tickRoutine: builder.mutation<Routine[], { id: string; step: number; done: boolean }>({
      queryFn: ({ id, step, done }) => rpc<Routine[]>('tick_routine', { p_id: id, p_step: step, p_done: done }),
      invalidatesTags: ['Routines'],
    }),
    getKeepsakes: builder.query<Keepsakes, void>({
      queryFn: () => rpc<Keepsakes>('get_keepsakes'),
      providesTags: ['Keepsakes'],
    }),
    getCrew: builder.query<Crew, void>({
      queryFn: () => rpc<Crew>('get_crew'),
      providesTags: ['Crew'],
    }),
    removeCrew: builder.mutation<void, string>({
      queryFn: (member) => rpc<void>('remove_crew', { p_member: member }),
      invalidatesTags: ['Crew'],
    }),

    // Letters, battery, walls (069).
    setBattery: builder.mutation<Battery, Battery>({
      queryFn: (level) => rpc<Battery>('set_battery', { p_level: level }),
      invalidatesTags: ['Cabin'],
    }),
    getLetters: builder.query<LetterSummary[], void>({
      queryFn: () => rpc<LetterSummary[]>('get_letters'),
      providesTags: ['Letters'],
    }),
    getLetterThread: builder.query<LetterThread, string>({
      queryFn: (member) => rpc<LetterThread>('get_letter_thread', { p_member: member }),
      providesTags: (_r, _e, member) => [{ type: 'Letter', id: member }],
    }),
    sendLetter: builder.mutation<LetterThread, { to: string; body: string; slow: boolean }>({
      queryFn: ({ to, body, slow }) => rpc<LetterThread>('send_letter', { p_to: to, p_body: body, p_slow: slow }),
      async onQueryStarted({ to }, { dispatch, queryFulfilled }) {
        try {
          const { data } = await queryFulfilled
          dispatch(bottleApi.util.upsertQueryData('getLetterThread', to, data))
        } catch {
          /* the composer shows the error */
        }
      },
    }),
    markLettersRead: builder.mutation<void, string>({
      queryFn: (member) => rpc<void>('mark_letters_read', { p_member: member }),
      invalidatesTags: ['Letters', 'LettersUnread'],
    }),
    lettersUnread: builder.query<number, void>({
      queryFn: () => rpc<number>('letters_unread'),
      providesTags: ['LettersUnread'],
    }),
    reportLetter: builder.mutation<boolean, { letter: string; member: string; reason: string }>({
      queryFn: ({ letter, reason }) => rpc<boolean>('report_letter', { p_letter: letter, p_reason: reason }),
      invalidatesTags: (_r, _e, { member }) => ['Letters', 'Crew', 'Cabin', 'LettersUnread', { type: 'Letter', id: member }],
    }),
    setCrewWall: builder.mutation<void, string[]>({
      queryFn: (members) => rpc<void>('set_crew_wall', { p_members: members }),
      invalidatesTags: ['Cabin', 'Crew'],
    }),
    getCabin: builder.query<VisitCabin, string>({
      queryFn: (member) => rpc<VisitCabin>('get_cabin', { p_member: member }),
      providesTags: (_r, _e, member) => [{ type: 'Visit', id: member }],
    }),
    writeDriftwood: builder.mutation<VisitCabin, { owner: string; body: string }>({
      queryFn: ({ owner, body }) => rpc<VisitCabin>('write_driftwood', { p_owner: owner, p_body: body }),
      async onQueryStarted({ owner }, { dispatch, queryFulfilled }) {
        try {
          const { data } = await queryFulfilled
          dispatch(bottleApi.util.upsertQueryData('getCabin', owner, data))
        } catch {
          /* the form shows the error */
        }
      },
    }),
    hideDriftwood: builder.mutation<void, string>({
      queryFn: (note) => rpc<void>('hide_driftwood', { p_note: note }),
      invalidatesTags: ['Cabin'],
    }),
    reportDriftwood: builder.mutation<boolean, { note: string; reason: string }>({
      queryFn: ({ note, reason }) => rpc<boolean>('report_driftwood', { p_note: note, p_reason: reason }),
      invalidatesTags: ['Cabin', 'Crew'],
    }),

    // Wave 2, meet people (075).
    getDeck: builder.query<Deck, void>({
      queryFn: () => rpc<Deck>('get_deck'),
      providesTags: ['Deck'],
    }),
    checkIn: builder.mutation<void, void>({
      queryFn: () => rpc<void>('check_in'),
    }),
    setDeckVisible: builder.mutation<boolean, boolean>({
      queryFn: (on) => rpc<boolean>('set_deck_visible', { p_on: on }),
      invalidatesTags: ['Deck', 'Prefs2'],
    }),
    waveTo: builder.mutation<boolean, string>({
      queryFn: (member) => rpc<boolean>('wave_to', { p_member: member }),
    }),
    inviteCrew: builder.mutation<boolean, string>({
      queryFn: (member) => rpc<boolean>('invite_crew', { p_member: member }),
    }),
    joinTable: builder.mutation<string, string>({
      queryFn: (room) => rpc<string>('join_table', { p_room: room }),
      invalidatesTags: ['Gatherings', 'Deck'],
    }),
    getNotices: builder.query<Notice[], void>({
      queryFn: () => rpc<Notice[]>('get_notices'),
      providesTags: ['Notices2'],
    }),
    postNotice: builder.mutation<string, { kind: RoomKind; at: string | null; length: number; seats: number }>({
      queryFn: ({ kind, at, length, seats }) =>
        rpc<string>('post_notice', { p_kind: kind, p_at: at, p_length: length, p_seats: seats }),
      invalidatesTags: ['Notices2'],
    }),
    takeNotice: builder.mutation<string, string>({
      queryFn: (id) => rpc<string>('take_notice', { p_notice: id }),
      invalidatesTags: ['Notices2', 'Gatherings', 'Deck'],
    }),
    dropNotice: builder.mutation<void, string>({
      queryFn: (id) => rpc<void>('drop_notice', { p_notice: id }),
      invalidatesTags: ['Notices2'],
    }),
    getWave2Prefs: builder.query<Wave2Prefs, void>({
      queryFn: () => rpc<Wave2Prefs>('get_wave2_prefs'),
      providesTags: ['Prefs2'],
    }),
    setInterests: builder.mutation<string[], string[]>({
      queryFn: (tags) => rpc<string[]>('set_interests', { p_tags: tags }),
      invalidatesTags: ['Prefs2'],
    }),
    setOpenHouse: builder.mutation<boolean, boolean>({
      queryFn: (on) => rpc<boolean>('set_open_house', { p_on: on }),
      invalidatesTags: ['Prefs2'],
    }),
    setDigest: builder.mutation<Wave2Prefs, { hour: number | null; types: string[] }>({
      queryFn: ({ hour, types }) => rpc<Wave2Prefs>('set_digest', { p_hour: hour, p_types: types }),
      async onQueryStarted(_a, { dispatch, queryFulfilled }) {
        try {
          const { data } = await queryFulfilled
          dispatch(bottleApi.util.upsertQueryData('getWave2Prefs', undefined, data))
        } catch {
          /* settings show the error */
        }
      },
    }),
    wander: builder.mutation<WanderCabin | null, void>({
      queryFn: () => rpc<WanderCabin | null>('wander'),
    }),
    leavePebble: builder.mutation<boolean, { owner: string; kind: PebbleKind }>({
      queryFn: ({ owner, kind }) => rpc<boolean>('leave_pebble', { p_owner: owner, p_kind: kind }),
    }),
    myPebbles: builder.query<{ kind: PebbleKind; day: string }[], void>({
      queryFn: () => rpc<{ kind: PebbleKind; day: string }[]>('my_pebbles'),
      providesTags: ['Pebbles'],
    }),
    getPenPal: builder.query<PenPal, void>({
      queryFn: () => rpc<PenPal>('get_penpal'),
      providesTags: ['PenPal'],
    }),
    setPenPalOptIn: builder.mutation<boolean, boolean>({
      queryFn: (on) => rpc<boolean>('set_penpal_optin', { p_on: on }),
      invalidatesTags: ['PenPal'],
    }),
    sendPenPalLetter: builder.mutation<PenPal, { body: string; slow: boolean }>({
      queryFn: ({ body, slow }) => rpc<PenPal>('send_penpal_letter', { p_body: body, p_slow: slow }),
      async onQueryStarted(_a, { dispatch, queryFulfilled }) {
        try {
          const { data } = await queryFulfilled
          dispatch(bottleApi.util.upsertQueryData('getPenPal', undefined, data))
        } catch {
          /* the composer shows the error */
        }
      },
    }),
    markPenPalRead: builder.mutation<void, void>({
      queryFn: () => rpc<void>('mark_penpal_read'),
      invalidatesTags: ['PenPal', 'LettersUnread'],
    }),
    keepPenPal: builder.mutation<'kept' | 'crew', void>({
      queryFn: () => rpc<'kept' | 'crew'>('keep_penpal'),
      invalidatesTags: ['PenPal', 'Crew', 'Deck'],
    }),

    // Wave 3a, play together (076).
    getNightWatch: builder.query<{ open: boolean; here: number }, void>({
      queryFn: () => rpc<{ open: boolean; here: number }>('get_night_watch'),
      providesTags: ['Gatherings'],
    }),
    joinNightWatch: builder.mutation<string, void>({
      queryFn: () => rpc<string>('join_night_watch'),
      invalidatesTags: ['Gatherings'],
    }),
    postWatchLine: builder.mutation<void, { room: string; preset: number | null; body: string | null }>({
      queryFn: ({ room, preset, body }) => rpc<void>('post_watch_line', { p_room: room, p_preset: preset, p_body: body }),
      invalidatesTags: (_r, _e, { room }) => [{ type: 'Room', id: room }],
    }),
    saveBlackout: builder.mutation<void, { room: string; words: number[] }>({
      queryFn: ({ room, words }) => rpc<void>('save_blackout', { p_room: room, p_words: words }),
    }),
    setShantyRow: builder.mutation<void, { room: string; instrument: number; steps: number }>({
      queryFn: ({ room, instrument, steps }) => rpc<void>('set_shanty_row', { p_room: room, p_instrument: instrument, p_steps: steps }),
      invalidatesTags: (_r, _e, { room }) => [{ type: 'Room', id: room }],
    }),
    saveConstellation: builder.mutation<void, { room: string; stars: number[] }>({
      queryFn: ({ room, stars }) => rpc<void>('save_constellation', { p_room: room, p_stars: stars }),
      invalidatesTags: (_r, _e, { room }) => [{ type: 'Room', id: room }],
    }),
    nameConstellation: builder.mutation<void, { room: string; name: string; myth: string }>({
      queryFn: ({ room, name, myth }) => rpc<void>('name_constellation', { p_room: room, p_name: name, p_myth: myth }),
      invalidatesTags: (_r, _e, { room }) => [{ type: 'Room', id: room }],
    }),

    // Wave 3b (077): Quiz Against the Sea, Echoes.
    getQuiz: builder.query<{ next_slot: string; open: boolean; here: number }, void>({
      queryFn: () => rpc<{ next_slot: string; open: boolean; here: number }>('get_quiz'),
      providesTags: ['Quiz'],
    }),
    joinQuiz: builder.mutation<string, void>({
      queryFn: () => rpc<string>('join_quiz'),
      invalidatesTags: ['Quiz', 'Gatherings'],
    }),
    pickQuiz: builder.mutation<void, { room: string; seq: number; choice: number }>({
      queryFn: ({ room, seq, choice }) => rpc<void>('pick_quiz', { p_room: room, p_seq: seq, p_choice: choice }),
      invalidatesTags: (_r, _e, { room }) => [{ type: 'Room', id: room }],
    }),
    reactQuiz: builder.mutation<void, { room: string; reaction: number }>({
      queryFn: ({ room, reaction }) => rpc<void>('react_quiz', { p_room: room, p_reaction: reaction }),
      invalidatesTags: (_r, _e, { room }) => [{ type: 'Room', id: room }],
    }),
    getEchoes: builder.query<EchoChain[], void>({
      queryFn: () => rpc<EchoChain[]>('get_echoes'),
      providesTags: ['Echoes'],
    }),
    joinEchoes: builder.mutation<string, void>({
      queryFn: () => rpc<string>('join_echoes'),
      invalidatesTags: ['Echoes'],
    }),
    submitEchoDrawing: builder.mutation<void, { chain: string; strokes: { c: number; p: [number, number][] }[] }>({
      queryFn: ({ chain, strokes }) => rpc<void>('submit_echo_drawing', { p_chain: chain, p_strokes: strokes }),
      invalidatesTags: ['Echoes'],
    }),
    submitEchoLine: builder.mutation<void, { chain: string; body: string }>({
      queryFn: ({ chain, body }) => rpc<void>('submit_echo_line', { p_chain: chain, p_body: body }),
      invalidatesTags: ['Echoes'],
    }),
    leaveEchoes: builder.mutation<void, string>({
      queryFn: (chain) => rpc<void>('leave_echoes', { p_chain: chain }),
      invalidatesTags: ['Echoes'],
    }),

    blockBottleSender: builder.mutation<boolean, string>({
      queryFn: (bottle) => rpc<boolean>('block_bottle_sender', { p_bottle_id: bottle }),
    }),
    getMyNotices: builder.query<AccountNotice[], void>({
      queryFn: () => rpc<AccountNotice[]>('my_notices'),
      providesTags: ['Notices'],
    }),
    ackNotice: builder.mutation<boolean, string>({
      queryFn: (id) => rpc<boolean>('ack_notice', { p_id: id }),
      invalidatesTags: ['Notices'],
    }),
    // Bottle blocks live in kayak_blocks (063); the name outlived the Harbour.
    unblockAll: builder.mutation<number, void>({
      queryFn: () => rpc<number>('unblock_all_kayaks'),
    }),
  }),
})

export const {
  useGetTodayBottleStatusQuery,
  useSendBottleMutation,
  useGetReceivedBottlesQuery,
  useMarkBottleReadMutation,
  useReportBottleMutation,
  useGetBottleCountQuery,
  useGetPublicStatsQuery,
  useAckDeliveredBottlesMutation,
  useGetKeeperQuery,
  useGetAtelierQuery,
  useAckHeldBottleMutation,
  useRippleBottleMutation,
  useAckRipplesMutation,
  useKeepBottleMutation,
  useGetFutureBottlesQuery,
  useSendFutureBottleMutation,
  useMarkFutureReadMutation,
  useSpotWhaleMutation,
  useUnblockAllMutation,
  useBlockBottleSenderMutation,
  useGetMyNoticesQuery,
  useAckNoticeMutation,
  useGetMyCabinQuery,
  useRerollAliasMutation,
  useSaveAvatarMutation,
  useSaveCabinMutation,
  useSaveCabinNoteMutation,
  useGetGatheringsQuery,
  useJoinNextShiftMutation,
  useJoinRoomMutation,
  useStartShiftNowMutation,
  useSetWakeMeMutation,
  useGetRoomQuery,
  useSetShiftGoalMutation,
  useTickShiftGoalMutation,
  useLeaveRoomMutation,
  useKeepInTouchMutation,
  useGetCrewQuery,
  useRemoveCrewMutation,
  useFindTableMutation,
  useBeginTableMutation,
  useDrawCardMutation,
  useAnswerCardMutation,
  usePostStoryLineMutation,
  useGetBarometerQuery,
  useSetBarometerMutation,
  useGetUntanglesQuery,
  useUntangleMutation,
  useTickUntangleMutation,
  useDeleteUntangleMutation,
  useGetChoresQuery,
  useAddChoreMutation,
  useRemoveChoreMutation,
  useSetTidyIconMutation,
  useGetRoutinesQuery,
  useSaveRoutineMutation,
  useDeleteRoutineMutation,
  useTickRoutineMutation,
  useGetStrokesQuery,
  useAddStrokeMutation,
  useUndoStrokeMutation,
  useGetKeepsakesQuery,
  useSetBatteryMutation,
  useGetLettersQuery,
  useGetLetterThreadQuery,
  useSendLetterMutation,
  useMarkLettersReadMutation,
  useLettersUnreadQuery,
  useReportLetterMutation,
  useSetCrewWallMutation,
  useGetCabinQuery,
  useWriteDriftwoodMutation,
  useHideDriftwoodMutation,
  useReportDriftwoodMutation,
  useGetDeckQuery,
  useCheckInMutation,
  useSetDeckVisibleMutation,
  useWaveToMutation,
  useInviteCrewMutation,
  useJoinTableMutation,
  useGetNoticesQuery,
  usePostNoticeMutation,
  useTakeNoticeMutation,
  useDropNoticeMutation,
  useGetWave2PrefsQuery,
  useSetInterestsMutation,
  useSetOpenHouseMutation,
  useSetDigestMutation,
  useWanderMutation,
  useLeavePebbleMutation,
  useMyPebblesQuery,
  useGetPenPalQuery,
  useSetPenPalOptInMutation,
  useSendPenPalLetterMutation,
  useMarkPenPalReadMutation,
  useKeepPenPalMutation,
  useGetNightWatchQuery,
  useJoinNightWatchMutation,
  usePostWatchLineMutation,
  useSaveBlackoutMutation,
  useSetShantyRowMutation,
  useSaveConstellationMutation,
  useNameConstellationMutation,
  useGetQuizQuery,
  useJoinQuizMutation,
  usePickQuizMutation,
  useReactQuizMutation,
  useGetEchoesQuery,
  useJoinEchoesMutation,
  useSubmitEchoDrawingMutation,
  useSubmitEchoLineMutation,
  useLeaveEchoesMutation,
} = bottleApi

async function putCabin(
  _arg: unknown,
  { dispatch, queryFulfilled }: { dispatch: (a: unknown) => unknown; queryFulfilled: Promise<{ data: CabinState }> },
) {
  try {
    const { data } = await queryFulfilled
    dispatch(bottleApi.util.upsertQueryData('getMyCabin', undefined, data))
  } catch {
    /* the caller shows the error */
  }
}
