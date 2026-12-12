'use client'

import { useEffect } from 'react'
import { createClient } from '@/lib/supabase/client'
import { useAppDispatch } from '@/store'
import { bottleApi } from '@/store/api/bottleApi'

/** Listens on the room's private topic (068). The hint carries nothing about
 *  who did what; the room is re-read from the server. */
export function useRoomChannel(roomId: string | undefined) {
  const dispatch = useAppDispatch()
  useEffect(() => {
    if (!roomId) return
    const supabase = createClient()
    let cancelled = false
    let channel: ReturnType<typeof supabase.channel> | null = null
    void supabase.realtime.setAuth().then(() => {
      if (cancelled) return
      channel = supabase
        .channel(`room:${roomId}`, { config: { private: true } })
        .on('broadcast', { event: 'room_changed' }, () => {
          dispatch(bottleApi.util.invalidateTags([{ type: 'Room', id: roomId }]))
        })
        // Someone drew or undid a stroke (072): only the strokes change.
        .on('broadcast', { event: 'stroke' }, () => {
          dispatch(bottleApi.util.invalidateTags([{ type: 'Strokes', id: roomId }]))
        })
        .subscribe()
    })
    return () => {
      cancelled = true
      if (channel) void supabase.removeChannel(channel)
    }
  }, [roomId, dispatch])
}
