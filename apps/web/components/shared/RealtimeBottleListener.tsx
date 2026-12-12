'use client'

import { useEffect, useRef } from 'react'
import { createClient } from '@/lib/supabase/client'
import { useAppDispatch, useAppSelector } from '@/store'
import { selectUser } from '@/store/authSlice'
import { bottleApi } from '@/store/api/bottleApi'
import type { SupabaseClient, RealtimeChannel } from '@supabase/supabase-js'

/**
 * RealtimeBottleListener
 *
 * Mounts once in the (app) layout. Subscribes to the user's private Broadcast
 * topic `user:<uuid>` — events are sent by the `notify_bottle_matched()`
 * database trigger (migration 015) when a bottle transitions unmatched → matched.
 *
 * Realtime is ONLY a cache-refresh hint here — it makes the UI react quickly
 * when the socket happens to be alive. It does not own any user-facing state:
 * the Received/Delivered banners derive from server state (unread bottle /
 * unacked delivery, migration 016) and surface on any refetch path — realtime
 * invalidation, the slow fallback poll, navigation, or reload. A missed event
 * delays a notification; it can never lose one.
 *
 * Returns null — no UI.
 */
export default function RealtimeBottleListener() {
  const dispatch = useAppDispatch()
  const user = useAppSelector(selectUser)
  // Stable ref — avoids recreating the Supabase client on every render
  const supabaseRef = useRef<SupabaseClient>(createClient())

  useEffect(() => {
    if (!user?.id) return

    const supabase = supabaseRef.current
    let channel: RealtimeChannel | null = null
    let cancelled = false

    const subscribe = async () => {
      // Private channels require the realtime socket to carry the user's JWT —
      // setAuth() pulls the current session token onto the connection.
      await supabase.realtime.setAuth()
      if (cancelled) return

      channel = supabase
        .channel(`user:${user.id}`, { config: { private: true } })
        .on('broadcast', { event: 'bottle_received' }, () => {
          // A bottle arrived — refetch shelf + status; ReceivedBanner derives
          // its visibility from the refetched unread state.
          dispatch(
            bottleApi.util.invalidateTags(['BottleStatus', 'ReceivedBottles'])
          )
        })
        .on('broadcast', { event: 'bottle_delivered' }, () => {
          // A sent bottle was matched — refetch status; DeliveredBanner derives
          // from unackedDelivered, and the matched bottle drops out of
          // sailingBottles (it animates out of the sea).
          dispatch(bottleApi.util.invalidateTags(['BottleStatus']))
        })
        // The safety screen kept a sent bottle ashore (held), or read it as
        // someone in danger (care) — refetch status; heldBottle drives the
        // notice and the day's throw comes back (043/052).
        .on('broadcast', { event: 'bottle_held' }, () => {
          dispatch(bottleApi.util.invalidateTags(['BottleStatus']))
        })
        .on('broadcast', { event: 'bottle_care' }, () => {
          dispatch(bottleApi.util.invalidateTags(['BottleStatus']))
        })
        .on('broadcast', { event: 'bottle_rippled' }, () => {
          // A stranger said one of your bottles reached them (044).
          dispatch(bottleApi.util.invalidateTags(['BottleStatus']))
        })
        .on('broadcast', { event: 'future_arrived' }, () => {
          // A letter to yourself washed back (047).
          dispatch(bottleApi.util.invalidateTags(['Future']))
        })
        .on('broadcast', { event: 'notices' }, () => {
          // An admin decided something that concerns this person (065).
          dispatch(bottleApi.util.invalidateTags(['Notices']))
        })
        .on('broadcast', { event: 'crew' }, () => {
          // Someone you tapped "Keep in touch" on tapped you back (068).
          dispatch(bottleApi.util.invalidateTags(['Crew']))
        })
        // A crewmate waved, or asked you to join them (075). The toast lives in
        // DeckPings; a window event keeps this one channel per topic.
        .on('broadcast', { event: 'wave' }, ({ payload }) => {
          window.dispatchEvent(new CustomEvent('gb:deck', { detail: { ...payload, event: 'wave' } }))
        })
        .on('broadcast', { event: 'invite' }, ({ payload }) => {
          window.dispatchEvent(new CustomEvent('gb:deck', { detail: { ...payload, event: 'invite' } }))
        })
        .on('broadcast', { event: 'membership' }, () => {
          // The Dodo webhook changed this user's Keeper membership (041); seeing
          // dressing needs one (057).
          dispatch(bottleApi.util.invalidateTags(['Membership', 'ReceivedBottles', 'BottleStatus', 'Future']))
        })
        .subscribe()
    }

    void subscribe()

    // Access tokens rotate (~hourly). Without re-running setAuth() the socket
    // keeps the expired JWT and the private channel silently stops delivering —
    // realtime was effectively dead after the first refresh (polls masked it).
    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange((event) => {
      if (event === 'TOKEN_REFRESHED') void supabase.realtime.setAuth()
    })

    return () => {
      cancelled = true
      subscription.unsubscribe()
      if (channel) supabase.removeChannel(channel)
    }
  }, [user?.id, dispatch])

  return null
}
