import dynamic from 'next/dynamic'
import AppShell from '@/components/layout/AppShell'

// Client-only — Supabase Realtime + Redux dispatch
const RealtimeBottleListener = dynamic(
  () => import('@/components/shared/RealtimeBottleListener'),
  { ssr: false }
)

// Client-only — reads Redux banner state, no SSR needed
const ReceivedBanner = dynamic(
  () => import('@/components/shared/ReceivedBanner'),
  { ssr: false }
)

// Client-only — "your bottle reached someone" (044)
const RippleBanner = dynamic(
  () => import('@/components/shared/RippleBanner'),
  { ssr: false }
)

// Client-only — 18+ / terms gate over the app until confirmed (051)
const ConsentGate = dynamic(
  () => import('@/components/shared/ConsentGate'),
  { ssr: false }
)

// Client-only — persistent "your bottle was delivered" toast
const DeliveredBanner = dynamic(
  () => import('@/components/shared/DeliveredBanner'),
  { ssr: false }
)

// Client-only — the Deck check-in, waves and invites from crew (075)
const DeckPings = dynamic(
  () => import('@/components/shared/DeckPings'),
  { ssr: false }
)

export default function AppLayout({ children }: { children: React.ReactNode }) {
  return (
    <AppShell>
      <RealtimeBottleListener />
      <ConsentGate />
      {/* One stack for all toasts, so they never overlap each other — and
          above the bottom nav, clear of the throwable bottle pinned top-right. */}
      <div
        className="print:hidden pointer-events-none fixed right-4 z-[100] flex w-80 max-w-[calc(100vw-2rem)] flex-col gap-2"
        style={{ bottom: 'calc(4.75rem + env(safe-area-inset-bottom))' }}
      >
        <ReceivedBanner />
        <DeliveredBanner />
        <RippleBanner />
        <DeckPings />
      </div>
      {children}
    </AppShell>
  )
}
