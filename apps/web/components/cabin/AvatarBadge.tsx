'use client'

import { useId, useMemo } from 'react'
import { avatarSvg, normalizeAvatar } from '@/lib/avatar/avatar'

/** A member's avatar medallion. Safe to inject: normalizeAvatar keeps every
 *  value inside the part lists, and avatarSvg adds nothing else. */
export default function AvatarBadge({ avatar, size = 56, label }: { avatar: unknown; size?: number; label?: string }) {
  const id = 'av' + useId().replace(/[^a-zA-Z0-9]/g, '')
  const html = useMemo(() => avatarSvg(normalizeAvatar(avatar), { id, size }), [avatar, id, size])
  return (
    <span
      role="img"
      aria-label={label ?? 'Avatar'}
      className="inline-block shrink-0 rounded-full [&>svg]:block"
      style={{ width: size, height: size }}
      dangerouslySetInnerHTML={{ __html: html }}
    />
  )
}
