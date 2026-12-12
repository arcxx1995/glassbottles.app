import { sandSvg } from '@/lib/sand'
import type { EchoItem } from '@/store/api/bottleApi'

// An Echoes reel (077): the prompt, then each drawing and line in turn.
// Strokes are numbers and a colour index, so the SVG is safe to inject.

export function EchoDrawing({ strokes, label }: { strokes: EchoItem['strokes']; label: string }) {
  return (
    <div role="img" aria-label={label} className="overflow-hidden rounded-2xl [&>svg]:h-auto [&>svg]:w-full"
      dangerouslySetInnerHTML={{ __html: sandSvg(strokes ?? [], 400) }} />
  )
}

export default function Reel({ prompt, items }: { prompt: string; items: EchoItem[] }) {
  return (
    <ol className="space-y-3">
      <li className="font-display text-base italic text-sand/80">It began with: {prompt}</li>
      {items.map((it, i) => (
        <li key={i} className="space-y-1">
          {it.kind === 'draw'
            ? <EchoDrawing strokes={it.strokes} label={`Drawing by ${it.alias ?? 'a player'}`} />
            : <p className="rounded-2xl bg-[#efe3c8] p-4 font-display text-[15px] text-[#3b3226]">{it.body}</p>}
          <p className="font-ui text-[11px] text-sand/50">{it.kind === 'draw' ? 'drawn' : 'described'} by {it.alias}</p>
        </li>
      ))}
    </ol>
  )
}
