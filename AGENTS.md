# AGENTS.md — glassbottles.app

Operating manual for any coding agent (Claude Code, Codex, Cursor, …) or human working in this repo.
Read this whole file before changing anything. `PLAN.md` holds live status (what is where, what's next).
`CLAUDE.md` adds Claude Code–specific tooling on top of this file.

> Last full rewrite: 2026-11-03. Keep it current: see **§1 Docs on every commit**.

---

## 0. What the product is

**glassbottles** — a quiet anti-social network. Write one message a day, throw it into the sea; at least
an hour later it washes up for one random stranger. No replies, no profiles on bottles, no feed, no
metrics. Domain: `glassbottles.app`.

**v3 (in build, decided 2026-12-12):** on top of the free bottle ritual, a **members-only anonymous
social layer for introverts and ADHD people** — a pseudonymous Cabin (MySpace-style room), crew made
only through shared activities, slow letters, and small structured "gatherings". Harbour/Kayak voyages
are removed. Details: §7.8.

Non-negotiables (break one of these and the change is wrong, whatever else it does):

1. **Anonymity is structural.** Sender and receiver can never learn each other's identity. `sender_id` /
   `receiver_id` never leave the database in client reads; Realtime payloads carry only a `bottle_id`.
   No UI element may hint at who sent something. A member's alias, avatar and Cabin never link to their
   bottles or real identity (v3 RPCs return alias/avatar, never `user_id`).
2. **One bottle per day, sent and received**, measured at each user's **local midnight** (stored IANA
   timezone, `user_local_date()`), not UTC.
3. **The wait is the feature.** `match_bottle()` refuses any bottle younger than **1 hour**. Matching runs
   from pg_cron every 15 min (`retry-unmatched-bottles`), so delivery lands ~1h00–1h15 after the throw.
   Unmatched bottles float forever; they never expire.
4. **Safety is fail-closed.** Every bottle is screened; if the screen can't decide, the bottle is held,
   not delivered. Crisis content is held and the writer is shown helplines; it is never delivered.
5. **The bottle ritual is free forever.** Membership ($4.99/mo, $39/yr, Founding $79) buys the social
   layer and beauty, never reach, priority or more bottles.
6. **Calm, nocturnal, introvert-first.** No small talk required, leave any time silently, social battery
   respected, no likes, counts, leaderboards, streak loss or seen receipts. Ocean-at-night look, one
   seafoam accent, motion with weight, `prefers-reduced-motion` fully honoured. See `PRODUCT.md` (local,
   git-ignored), `.impeccable/` and the v3 design rules in §7.8.

---

## 1. Docs on every commit (mandatory)

Three living docs sit at the repo root:

| File | Holds | Update when |
|---|---|---|
| `PLAN.md` | Status snapshot, in-flight branches, waiting-on-user items, roadmap, known issues, **commit log** | **Every commit** — add a Commit log line; refresh any status line the commit changes |
| `AGENTS.md` | How the system works, rules, commands, gotchas | Commit changes architecture, a rule, a command, env, deploy flow, or reveals a gotcha |
| `CLAUDE.md` | Claude Code–specific setup (RTK, hooks, subagents, MCP, auto-mode quirks) | Commit changes Claude tooling or workflow |

Procedure for every commit:

1. Make the code change.
2. Append a line to `PLAN.md → Commit log` (newest first):
   `- YYYY-MM-DD · <branch> · <type(scope): subject> — <one-line why / effect>`.
   The hash isn't known yet; the branch + subject identify it.
3. Update `PLAN.md` status tables (environments, in-flight, waiting-on-user, next, known issues) if the
   commit moves anything. Move finished items out of "Next"; add new debt to "Known issues".
4. Update `AGENTS.md` / `CLAUDE.md` if anything they describe changed (new migration number, new edge
   function, new env var, new gotcha, new rule). Bump "Last full rewrite" only on a full rewrite.
5. Stage the docs **in the same commit** as the code.

Decisions too: when the user settles a product question (Q&A round, plan approval), add a line to
`PLAN.md → Decisions` and update the matching memory file **in the same session**, even if no code
changed yet. Commit it with the next commit on that line.

Enforcement: `.claude/hooks/require-plan-update.sh` (Claude Code PreToolUse hook) refuses `git commit`
when `PLAN.md` has no changes in that checkout. Branches cut before the docs existed have no `PLAN.md`
and are skipped. Other agents: follow the procedure manually; nobody gets an exemption.

Also keep `CHANGELOG.md` for user-facing release notes when something ships to **prod** (main).

---

## 2. Repository map

```
glassbottlesapp/                     pnpm workspace (pnpm@9.15.0, Node ≥20; CI uses Node 22)
├─ AGENTS.md  CLAUDE.md  PLAN.md     living docs (this set)
├─ README.md                         public readme (stale since June 2026 — see PLAN known issues)
├─ CHANGELOG.md                      release history (Keep a Changelog)
├─ PRODUCT.md                        brand/design brief (git-ignored, local)
├─ apps/
│  ├─ web/                           the Next.js app (Vercel project "web")
│  │  ├─ app/
│  │  │  ├─ (app)/                   signed-in: home (the Sea), inbox, settings (+ layout, loading, error);
│  │  │  │                           v3 adds cabin/ (feat/v3-cabin); harbour/ removed by feat/v3-remove-harbour
│  │  │  ├─ (auth)/                  sign-in, sign-up, forgot-password, reset-password
│  │  │  ├─ auth/callback/route.ts   single PKCE code-exchange landing (safe same-origin `next`)
│  │  │  ├─ admin/moderation/        admin queue (main); replaced by /vvs console on test
│  │  │  ├─ api/                     account/delete, health, profile  (keep this list SHORT — §6.1)
│  │  │  ├─ guidelines/ privacy/ terms/ preview/
│  │  │  ├─ landing-page.tsx         the one brand-register surface
│  │  │  └─ page.tsx layout.tsx globals.css manifest.ts robots.ts sitemap.ts icon/og images
│  │  ├─ components/
│  │  │  ├─ cabin/                   v3: CabinRoom, AvatarBuilder, AvatarBadge, NoteEditor (feat/v3-cabin)
│  │  │  ├─ bottle/                  SailingSea, BottleCanvas, MessageEditor, TetheredBottle,
│  │  │  │                           ThrowAnimation, ReceivedBottle, CrisisSupport
│  │  │  ├─ layout/                  AppShell, BottomNav
│  │  │  ├─ shared/                  RealtimeBottleListener, ConsentGate, DailyTimer, banners, NightSky…
│  │  │  ├─ providers/               AuthProvider, ReduxProvider, ConsentAnalytics
│  │  │  └─ auth/ legal/
│  │  ├─ lib/                        supabase/{client,server,service}.ts, timezone.ts, feel.ts, utils.ts;
│  │  │                              v3: avatar/avatar.ts, cabin/scene.ts (pure SVG, like gems/engine.ts)
│  │  ├─ store/                      Redux Toolkit: authSlice, bottleSlice, uiSlice, api/bottleApi.ts
│  │  ├─ types/index.ts              shared types (Bottle omits sender_id on purpose)
│  │  ├─ e2e/                        Playwright specs + helpers.ts (refuses non-local Supabase)
│  │  ├─ middleware.ts               auth gate (getClaims, cookie-only guard for /api)
│  │  ├─ .eslintrc.json              includes the no-polling rule (§6.1)
│  │  ├─ playwright.config.ts vitest.config.ts next.config.mjs (typedRoutes) tailwind.config.ts
│  │  └─ vercel.json                 pnpm install --frozen-lockfile / pnpm build
│  └─ dashboard/                     internal agent-monitoring server (Express + SSE, :3333, localhost)
├─ supabase/
│  ├─ migrations/NNN_name.sql        001…054 on main; 055…065 only on `test`; 066+ only on v3
│  │                                 branches (`feat/v3-*`, unreleased) (§4)
│  ├─ functions/                     Deno edge functions + _shared/{classify,openrouter}.ts
│  ├─ tests/NNN_name.test.sql        SQL assertions run by CI against a fresh local stack
│  ├─ templates/                     auth email HTML (confirmation, recovery, email-change);
│  │                                 build.ts renders them (on main since PR #8)
│  ├─ config.toml                    LOCAL dev config — never push it (§6.2)
│  └─ seed.sql
├─ .github/workflows/                ci.yml (PRs → main), deploy.yml (broken, see PLAN)
├─ .claude/                          agents/, skills/, hooks/, settings.json (Claude Code)
├─ .impeccable/  .superpowers/       design-skill state / specs
├─ devtips/ docs/ scripts/ data/     notes and helper scripts (scripts/dashboard.sh)
└─ email-paste/                      git-ignored scratch copies of email templates
```

---

## 3. Stack

| Layer | Choice | Notes |
|---|---|---|
| Framework | Next.js **14.2.21** App Router, React 18, TypeScript 5.5 strict | `experimental.typedRoutes: true` — `Link`/`router.push` hrefs are type-checked |
| Styling | Tailwind 3.4, custom ocean/night tokens | v2 themes via CSS vars `--c-seafoam/--c-ocean-deep/--c-ocean-mid` under `html[data-current]` |
| Motion | **`motion` v12 (`motion/react`)** | Not `framer-motion` (older docs/agents say Framer; they're wrong) |
| State | Redux Toolkit 2 + RTK Query | `store/api/bottleApi.ts`; endpoints use `queryFn` → `supabase.rpc(...)` |
| Backend | Supabase: Postgres 15, Auth, Realtime, Edge Functions (Deno), pg_cron, pg_net, Vault | Prod project ref `fsjgccmtthbwvcqodmsx` |
| Auth | Supabase Auth: Google OAuth + email/password (both kept) | Middleware verifies JWT locally via `getClaims()` (ES256) |
| Email | Resend (SMTP for auth mail + API from edge fns) | Rate limit ~2 req/s — pace bulk sends ~1 per 3 s |
| AI screening | **OpenRouter** (default `google/gemini-2.5-flash-lite`, `provider.data_collection=deny`) | User decision: **no Anthropic API key**. Secrets `OPENROUTER_API_KEY`, optional `OPENROUTER_MODEL` |
| Payments (v2) | Dodo Payments (test mode only) | Env only on Vercel Preview (branch `test`) |
| Hosting | Vercel (Fluid Compute), Git integration deploys | Team `team_VtkJeEDxlzBNvw17fWWwdx4M`, project `web` |
| DNS | Spaceship (`launch1/2.spaceship.net`) | Not Vercel DNS. DNS changes are the user's manual step |
| Tests | Vitest 1.6 (unit), Playwright 1.64 (e2e, 3 device profiles), SQL tests via psql | |
| Analytics | `@vercel/analytics`, `@vercel/speed-insights` (consent-gated) | |

---

## 4. Environments, branches, worktrees

### 4.1 Environments

| Env | URL | Code from | Database | Notes |
|---|---|---|---|---|
| **Prod** | `glassbottles.app` (+ www) | branch `main` via Vercel Git integration | Supabase prod `fsjgccmtthbwvcqodmsx` | No Keeper/Dodo env; v2 UI absent; v2 schema present but dormant |
| **Test (public v2 preview)** | `test.glassbottles.app` | branch `test` (Vercel preview) | **the same prod DB** (no staging project — user's choice) | `NEXT_PUBLIC_KEEPER=on`, Dodo test checkout. Left public on purpose |
| **Admin console** | `vvs.glassbottles.app` | branch `test` | prod DB | Password-only login, admins only (`lib/consoleAccess.ts`). CNAME at Spaceship pending (PLAN) |
| **Local** | `localhost:3000` | your checkout | local `supabase start` — or, careful, prod (§9) | |

Because **test shares the prod database**, every migration or edge-function deploy made for test is a
**prod change**. Each one needs the user's explicit go-ahead.

### 4.2 Branch model

- `main` — production. PRs into `main` run CI. Feature branches for prod work are cut **from main**.
- `test` — the v2 line (Keeper, Shelf, currents, Atelier, Moby Dick, Harbour/Kayak voyages, vvs console).
  v2 feature branches are cut from the current `origin/test` tip and released by fast-forwarding `test`;
  most are never pushed by name and are **not** on main. Merge of v2 into main is deferred by the user.
- **v3 line** — `feat/v3-*` branches stacked off `origin/test` (`feat/v3-remove-harbour` → `feat/v3-cabin`
  → …), one phase / wave per worktree, released to `test` one phase at a time. Spec order in §7.8.
- Fixes needed on both lines are committed twice (cherry-pick); e.g. `5a861ac`/`8aad5af` on
  `feat/check-rate-limit` = `16bd1ff`/`0cde9b4` on test.
- Old branches (`test2`, `ci/e2e`, `perf/scene`, …) are history; `archive/test-2026-06` tag holds the
  pre-v2 `test`.

### 4.3 Worktrees

Several sessions run at once. **One worktree per session; never write into another session's worktree.**
Before any scripted edit run `git worktree list` and `git branch --show-current`.
Current worktrees are listed in `PLAN.md → In flight`.

### 4.4 Migration numbering

Migrations are numbered `NNN_name.sql`. **Supabase migration history compares the numeric prefix only** —
two files with the same number on different branches silently mask each other. Never reuse a number that
exists on any deployed branch (main *or* test). Next free number is in `PLAN.md`.

---

## 5. Commands

All root scripts delegate with `pnpm -r`. (Claude Code: prefix with `rtk`, see CLAUDE.md.)

```bash
pnpm install                       # Node ≥20 (CI 22), pnpm 9
pnpm dev                           # apps/web next dev on :3000
pnpm typecheck                     # tsc --noEmit (web)
pnpm lint                          # next lint (web) — includes the no-polling rule
pnpm test                          # vitest run (web), excludes e2e/
pnpm --filter web e2e              # Playwright; needs a LOCAL Supabase (helpers.ts refuses others)
pnpm build                         # next build
pnpm dashboard                     # apps/dashboard on :3333
```

Local Supabase + SQL tests (mirrors `.github/workflows/ci.yml`):

```bash
supabase start -x studio,imgproxy,vector,logflare,storage-api,edge-runtime,supavisor,postgres-meta
eval "$(supabase status -o env)"   # API_URL, ANON_KEY, SERVICE_ROLE_KEY, DB_URL
# SQL tests expect the notify config prod keeps in Vault:
psql "$DB_URL" -c "select vault.create_secret('http://kong:8000','app.settings.supabase_url'); select vault.create_secret('$SERVICE_ROLE_KEY','app.settings.service_role_key');"
for f in supabase/tests/*.sql; do psql "$DB_URL" -v ON_ERROR_STOP=1 -q -f "$f"; done
```

No host `psql` on the dev Mac: use `docker exec -i supabase_db_<project_id> psql -U postgres < file.sql`.
Port/stack collisions and other local traps: §9.

Env vars: see `.env.example`. Web needs `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY`,
`SUPABASE_SERVICE_ROLE_KEY` (server only), `NEXT_PUBLIC_APP_URL`, `NEXT_PUBLIC_APP_ENV`. v2 adds
`NEXT_PUBLIC_KEEPER`, `DODO_*`, `NEXT_PUBLIC_VAPID_PUBLIC_KEY` (Preview/test only).
**`apps/web/.env.local` in the main checkout points at PROD Supabase** — never use it for e2e or tests.

---

## 6. Hard rules

### 6.1 No polling against Vercel routes (June 2026 usage bloat)
Never give an RTK Query hook a `pollingInterval` whose endpoint hits a Vercel `/api/*` route (any
endpoint with `query:` / `fetchBaseQuery`). Each tick billed a function invocation plus provisioned-memory
wall-clock, per open tab, 24/7.
- Fresh reads → Supabase-direct `queryFn` (RPC/select) — zero Vercel compute. Pattern: `store/api/bottleApi.ts`.
- Live updates → Supabase Realtime broadcast (`RealtimeBottleListener`) is primary; polling is a slow
  fallback only.
- Any `pollingInterval` must pair with `skipPollingIfUnfocused: true`.
- Enforced by ESLint `no-restricted-syntax` in `apps/web/.eslintrc.json`; a Supabase-direct poll opts out
  with an eslint-disable comment naming its target.
- Middleware does **no** Supabase Auth call for `/api/*` (cookie-presence check only; each route calls
  `getUser()` itself) and none for anonymous `/` visitors. Keep it that way.

### 6.2 Never `supabase config push`
CLI v2.115 applies it **without prompting**, even with `echo n` piped. On 2026-10-24 it overwrote prod auth
(site_url → 127.0.0.1:3000, dropped redirect URLs, SMTP port 465→587, rate limits). `config.toml` holds
local values. To change prod auth email templates: `node supabase/templates/build.ts`, then GET
`/v1/projects/{ref}/config/auth`, PATCH only `mailer_templates_*_content` / `mailer_subjects_*`, read back.
The PATCH restarts GoTrue (>2 min) — wait, don't retry. `uri_allow_list` edits go the same way.

### 6.3 Production actions need explicit go-ahead
`supabase db push --linked`, `supabase functions deploy`, pushing/fast-forwarding `main` or `test`,
Vercel env changes, Management API PATCHes, DNS — each needs the user's explicit approval in the current
conversation. Approval for one step is not approval for the next.

### 6.4 Deploy order
- **Edge functions before web.** The web client is fail-closed on `check-message`; shipping the web first
  blocks every throw.
- **Migrations that drop things follow the client** that stops using them (e.g. 059 had to follow the
  client that stopped calling `get_coins`).
- `screen-bottle` must be deployed before any migration that starts sending it new shapes.
- Don't redeploy `push-notify` until main has `/shelf` (its new URL 404s on prod).
- v3 C1: push the client that drops Harbour **before** `db push` of 066 (it drops the Kayak RPCs); delete
  the `notify-kayak` function only after 066 is live.

### 6.5 Secrets & anonymity
- Service-role key only in route handlers / edge functions / `lib/supabase/service.ts`; never in a
  `'use client'` bundle. Never print or commit secrets; never store a password a user pastes.
- Client read RPCs return only anonymity-safe columns. New RPCs that touch bottles must be
  `SECURITY DEFINER`, scope by `auth.uid()`, and omit `sender_id`/`receiver_id`.
- Realtime topics are private `user:<uuid>`; payload = `bottle_id` only.

### 6.6 Truth to third parties
Claims to Dodo Payments (or any reviewer) must describe only what is live. Never claim a specific
message was blocked unless verified.

### 6.7 Art
Don't use Spline/Hana. Draw in code (SVG, CSS, canvas) and rasterise if needed.
Don't serve uncached CSS background images from `/public` (they revalidated on every visit — `max-age=0`).

---

## 7. Architecture

### 7.1 Data flow
- **Reads:** browser → `supabase.rpc(...)` inside RTK Query `queryFn`s. Main endpoints:
  `get_today_bottle_status`, `send_bottle`, `get_received_bottles`, `ack_delivered_bottles`,
  `ack_held_bottle`, `mark_bottle_read`, `report_bottle`, `get_todays_bottle_count`, `get_public_stats`.
- **API routes** (Vercel) only for things needing the service role: `/api/profile`, `/api/account/delete`,
  `/api/health` (public, uptime).
- **Realtime:** trigger `notify_bottle_matched` → private broadcast to `user:<uuid>` with `bottle_id`;
  `RealtimeBottleListener` invalidates RTK cache. Also `bottle_care` events for held/crisis (052).
  Realtime is a hint; every state derives from server truth and reconciles via a focused-tab poll ≤30 s
  (Supabase-direct) or navigation.

### 7.2 Throw → delivery
1. `MessageEditor` sends the draft to edge fn **`check-message`** while typing (800 ms debounce) and again
   on Throw. It runs `precheck_message` (suspension, 18+, blocklist, **rate limit 60 checks/10 min/user**
   via `check_rate`, mig 054), then contact-info detection, then the model classify. Model down or rate
   limited → `'unknown'` → client refuses the throw (fail-closed). Verdicts are keyed to the exact text
   judged, so editing a held draft re-enables "Seal & Throw" immediately.
2. `send_bottle` inserts; BEFORE INSERT trigger **`guard_user_content()`** re-checks suspension/age/
   blocklist (account checks only when `auth.uid()` is set).
3. Insert trigger → **`screen-bottle`** edge fn via pg_net → `apply_screen()`. Verdicts: `ok`, `held`
   (reasons sexual/harm/contact/minor/review/crisis). Held = `screen='held'` + `is_stale=TRUE` (excluded
   from matcher, sea and counters). `rescreen-pending` cron (*/5) retries; after 6 tries → held `review`.
4. Crisis → held with `screen_reason='crisis'`, never delivered, no strike, no queue; writer sees
   `CrisisSupport` helplines.
5. ≥1 h later `retry_unmatched_bottles` (cron */15) → `match_bottle()`: one transaction, `FOR UPDATE`,
   random eligible receiver (confirmed sign-up, 18+, not suspended, hasn't received on *their* local day),
   receiver-quota write. Claim-first to avoid races (029).
6. On match: Realtime broadcast to receiver and sender; `notify-receiver` email via Resend (config from
   Vault through `_notify_config()`, mig 034; retries capped, mig 033/037); web push via `push-notify`
   (`on_bottle_push` trigger, v2).
7. Receiver opens → auto-read (optimistic). Report → confirm → hide → toast; `report_bottle` queues it.

### 7.3 Moderation (051+)
Unified `moderation_queue`, `record_strike`, `suspend_user`, `blocked_terms` blocklist, 18+ consent gate
(`ConsentGate`, `accept_terms`, `age_confirmed_at`), admins in `admins` table (`is_admin()`).
`moderation-alert` cron (*/30) emails `ADMIN_ALERT_EMAIL` when new items arrive. Admin remove sets
`is_reported=TRUE` (inbox filters hide it).
On test: vvs console (mig 065) — reports wait for admin; dismiss / remove / warn / suspend 7|30 d / ban
(ban = hashed-email re-signup block, cancels renewing sub; `banned_until` far-future, **not** `'infinity'`,
which breaks GoTrue). `app_settings.auto_suspend_on_strikes` is a single shared-DB switch, ON until cutover.

### 7.4 Counters
`public_stats` single row maintained by triggers: `total_count` (+1 per throw, monotonic) and
`adrift_count` (exact delta over `received_at IS NULL AND is_stale = FALSE`). Hourly/daily refresh crons
correct drift. O(1) per event; landing page reads one row.

### 7.5 Cron jobs (pg_cron)
| Job | Schedule | Where |
|---|---|---|
| `retry-unmatched-bottles` | `*/15 * * * *` | main |
| `rescreen-pending` | `*/5 * * * *` | main (051) |
| `moderation-alert` | `*/30 * * * *` | main (051) |
| `refresh-adrift-count` | `0 * * * *` | main |
| `refresh-total-count` | `10 0 * * *` | main |
| `deliver-future-bottles` | `5 * * * *` | v2 schema (047, in prod DB) |
| `advance-kayaks` | `*/15 * * * *` | test (063); unscheduled by 066 (v3) |
| `admin-console-hourly` | `7 * * * *` | test (065) |
| `close-rooms` | `*/5 * * * *` | v3 (068): log `activity_runs`, clear goals after a day, expire taps; 070 closes empty tables; 072 snapshots drawings |
| `rescreen-drawings` | `*/5 * * * *` | v3 (072) |
| `remind-routines` | `*/5 * * * *` | v3 Wave 1 (073) |
| `erase-old-untangles` | `41 3 * * *` | v3 Wave 1 (073) |
| `match-penpals` | `0 6 * * 1` | v3 Wave 2 (075) |
| `send-digests` | `5 * * * *` | v3 Wave 2 (075) |
| `remind-notices` | `*/5 * * * *` | v3 Wave 2 (075) |
| `advance-echoes` | `*/15 * * * *` | v3 Wave 3b (077) |
| `erase-old-evidence` | `23 3 * * *` | test (065) |

### 7.6 Edge functions (`supabase/functions/`)
| Function | Purpose | Secrets |
|---|---|---|
| `check-message` | live filter while typing (052/054) | user JWT; OPENROUTER_* |
| `screen-bottle` | async safety screen of bottles (+ bios/social) | OPENROUTER_* |
| `notify-receiver` | "a bottle washed ashore" email | RESEND_API_KEY |
| `moderation-alert` | admin alert email | RESEND_API_KEY, ADMIN_ALERT_EMAIL |
| `push-notify` | Web Push (044) | VAPID keys |
| `spark` | Keeper AI writing prompt (046) | OPENROUTER_* |
| `notify-kayak`, `notify-account` | test only: Kayak + account-action emails (063/065). `notify-kayak` is deleted after 066 is live | RESEND_API_KEY |
| `screen-bottle` (v3 note) | also screens `cabin_notes` (067), `letters` and `driftwood_notes` (069), `room_lines` (070) via `{table, id}` | — |
| `screen-drawing` | v3 (072): vision screen for finished Sand Drawings and (077) Echoes drawings `{echo_turn_id}`; draws the stored strokes itself, never a browser picture. Not runnable locally (no Deno / edge runtime) | OPENROUTER_API_KEY, optional OPENROUTER_DRAWING_MODEL |
| `untangle` | v3 Wave 1 (073): task → 3–7 tiny steps for a member, saved privately. Untested end to end locally (no Deno) | user JWT; OPENROUTER_* |
| `send-digest` | v3 Wave 2 (075): the daily digest. `send_digests()` (hourly) picks who and what (fixed sentences from `digest_lines()`); the function pushes if the member has a device, else emails via Resend (paced, respects `profiles.email_notifications`). Link base `DIGEST_APP_URL` (default test). Untested end to end locally (no Deno) | RESEND_API_KEY, VAPID keys |
| `push-gathering` | v3 (068): wake pushes for "start one now"; the DB picks recipients. `push-notify` keeps its own push copy until its deploy freeze lifts (§6.4) | VAPID keys (`_shared/push.ts`) |

Shared: `_shared/openrouter.ts`, `_shared/classify.ts`. Pure screening logic is unit-tested from
`apps/web/lib/screen.test.ts` / `openrouter.test.ts` (no Deno locally). CI has no edge runtime:
e2e stubs `check-message` with `page.route`.

### 7.7 v2 on `test` (not on main)
Keeper membership (Dodo; $2.99/mo · $24/yr · 7-day trial; Founding $49 lifetime, first 100) — beauty
only (pricing and "beauty only" superseded by v3, §7.8; still what `test` runs today): Atelier (Shape / Glass / Seal; 26 Keeper shapes, 36 pastels), 8 "currents" themes (anyone joins,
only Keepers see colours), Shelf (inbox as a painted shelf; dressing visible to Keepers only; lapse turns
plain), sparks, future-self bottle, logbook, lighthouse. Free for all: weather, tides (gentle streak,
1 miss/month grace), ripples, keepsakes, **Moby Dick** (one day per ISO week, 90-min local window,
"Sighting no. N"). No coins, no vibes (removed 059).
**Harbour / Kayak voyages** (063–064) — **removed in v3** by `feat/v3-remove-harbour` (client `d120e6d`,
mig 066: cron off, client Kayak RPCs dropped, cities erased). Kayak tables stay dormant because 065's
admin functions read them; drop them with the vvs rework. `kayak_blocks` / `block_bottle_sender` /
`unblock_all_kayaks` stay live (bottle blocks use them). Until C1 ships, `test` still runs: paid members launch up to 3 Kayaks carrying an anonymous note;
each visits random live paid members' harbours (bottle-style ≥1 h delay per leg, 24 h visit, ≤3 visitors
per harbour), collects a unique procedural gem; public anonymous guestbook; city shown as
"somewhere near {city}" from Vercel IP header.
Client gate: `NEXT_PUBLIC_KEEPER=on`. Locked product decisions live in the user's memory/plan files —
don't re-ask settled questions.

### 7.8 v3 — members-only anonymous social (in build, `feat/v3-*`)
Decided 2026-12-12. Specs: `~/.claude/plans/i-want-to-make-rippling-reef-of-b947fb76-d571-4e6f-ae02-ecb464898456.md`
(core) and `~/.claude/plans/i-want-to-build-pure-riddle-of-fedd8119-a03c-4deb-bb36-161d67c1e21c.md`
(25 features, 5 waves). Memory: `v3-social-pivot-decisions.md`, `v3-25-features-decisions.md`.

**Free vs members.** Free forever: throw 1 / receive 1 bottle a day, plain Shelf, weather, tides, Moby
Dick, safety + crisis help, notifications, **Sensory Kit**, a calm peek at live activity counts.
Members ($4.99/mo · $39/yr · 7-day trial · Founding $79 lifetime, first 100; one tier, Dodo): Cabin,
crew, letters, all gatherings, gamification, the old Keeper beauty perks, anonymous gift membership.
Lapse: Cabin freezes read-only, letters/activities lock, crew kept. Never sell currency, boosts, reach,
more bottles, leaderboards.

**Design rules (every v3 feature):** no small talk required (every social moment has a prompt, task or
timer) · "drift away" leaves anything silently · social battery Full/Half/Low (Low hides you from invites
and matching) · one next thing on home + "pick for me" · sessions 10–50 min with a visible timer ·
no public counts, likes, followers, leaderboards, streak loss, "seen" · progress only goes up · sensory
control (low-stim, sound off by default, reduced motion, text size).

**Core pieces.**
- **Identity:** generated alias (word lists, one reroll, never typed → no screening), avatar = round badge
  of one of 8 sea creatures (otter, seal, heron, puffin, crab, octopus, turtle, walrus) from drawn parts —
  no uploads, ever.
- **Cabin:** ship's cabin below deck, **wall view**, teak default (driftwood + captain's brass = decor
  unlocks), porthole shows the member's current sea; about note (280 chars, screened); Crew wall (8);
  Driftwood wall (crew-only notes, from 063 guestbook logic). Visitors crew-only unless Open House.
- **Crew:** only from a shared activity — both tap "Keep in touch"; one-sided taps never revealed. Cap 30
  (5 in the first week). Remove silently.
- **Letters:** crew only, ≥1 h delivery, optional "send slow" = next morning their time; no receipts,
  no typing state; screened like bottles; contact info blocked.
- **Gatherings:** 2–6 people, time-boxed, structured; scheduled slots + "start one" that wakes opted-in
  members. Live chat only inside a running activity, each line screened before broadcast, dropped if
  undecided.

**Shared foundations.**
| Piece | What | Reuses |
|---|---|---|
| Member gate | `is_member(uid)` + `useMember()`; Keeper renamed Member (067 still calls `is_keeper`) | `lib/keeper.ts`, `lib/dodo.ts`, 041 |
| Profiles | `member_profiles` (alias, avatar, cabin jsonb, battery, interests, sensory prefs), `cabin_notes` (067). Never joins `bottles` | — |
| Gathering engine (068) | `rooms` (kind, length, starts/ends, cap 6), `room_members` (private goal, `done_at`, `left_at` = drift away), `activity_runs` (one per person per finished room, logged by `close_rooms()` cron — Wave 5 rewards backfill from it). People are `member_profiles.public_id`, never `user_id`. Realtime private `room:<id>`: server sends a `room_changed` hint only (policy via `hears_room()`); clients re-read `get_room`. No Presence yet. Later kinds add `room_turns` | `RealtimeBottleListener` |
| Slots + wake (068) | Quiet Shifts start every :00 and :30 UTC (`next_shift_start()`; joinable until +10 min) so half-hour zones get their own hour — no slot table. `start_shift_now` opens a room in 2 min and wakes `wake_me` members (≤ once / 3 h each, not busy ones) through edge fn `push-gathering` | pg_cron, `_shared/push.ts` |
| Crew (068) | `keep_in_touch` (one-sided, hidden, 7-day expiry) → `crew` (a < b). `keep_in_touch()` returns `kept`/`crew` only; `crew` broadcast to `user:<uuid>`. Cap 30, 5 in a member's first week | — |
| Letters (069) | `letters`: crew only, ≤1,000 chars, one a day per crewmate (writer's local day; held ones don't count), screened on insert (`screen-bottle` → `apply_text_screen`), arrive ≥1 h later or `slow` = 8 am reader's time. Writer sees only pending / held / "on its way" — never arrived or read. Crew ending (`end_crew`) drops floating letters; each keeps what they received. Report = hide + `end_crew` + `user_reports` kind `letter`. No push yet (digest is Wave 2); Cabin tab badge polls `letters_unread` | `check-message`, 051/065 |
| Tables (070) | Non-shift gatherings are tables: `find_table(kind)` joins the oldest waiting table of that kind or opens one (wakes members via `wake_members` → `push-gathering`, 1 opened per hour). A table waits ≤15 min (`starts_at` NULL), begins when full or on Begin with enough people (`table_spec`: deep_water 2/2/15 min, chain_story 5/3/6 min per person, sand_drawing 4/2/10). `stayed()` needs a real end, so nobody keeps in touch from a table that never began | — |
| Deep Water (070) | 1:1 cards from `deep_water_cards` (200, source `supabase/seed-data/deep_water.py`); drawer alternates by card; both answer or pass; next draw when both did or after 3 min. Answers are `room_lines`, screened on insert (`screen-bottle` → `apply_text_screen` → `room_ping`), shown to the other only when ok; unscreened lines held as `review` after 2 tries | `check-message` (client pre-check) |
| Chain Story (071) | 3–5 writers, turn = 1 min (`story_turn()` from `starts_at`), writer = `turn_order = turn % seats`, 6 rounds, line ≤140 (`post_story_line`, screened `room_lines` kind `story`); missed or held turns leave a gap. `begin_room` picks an opener (`story_openers`, 30) or a Sand prompt (`sand_prompts`, 40). Finished stories = `get_keepsakes()` from `activity_runs`. `join_room` is Quiet-Shift-only; tables are joined via `find_table` before they begin | — |
| Sand Drawing (072) | 2–4 people, 10 min, prompt from `sand_prompts`. `room_strokes` (points on a 0–1000 grid, ≤200 a stroke, colour 0–5, validated in `add_stroke`; `undo_stroke` = your own last). Realtime `stroke` hint → clients re-read `get_strokes`. `close_rooms` snapshots a `drawings` row → edge fn `screen-drawing` (stroke SVG → resvg PNG → vision model, fail-closed; `rescreen-drawings` cron, held `review` after 6). Only passed drawings show in `get_keepsakes()`. Live strokes are not screened; drawings carry no strike. SVG code duplicated in `apps/web/lib/sand.ts` and `supabase/functions/_shared/sand.ts`, kept equal by `lib/sand.test.ts` | `_shared/openrouter.ts` (`imagePng`) |
| Sensory Kit (Wave 1, free) | Browser only: `lib/sensory.ts` prefs in localStorage `gb:sensory`, painted on `<html>` before paint by `SENSORY_BOOT` in the root layout (`data-read-font` atkinson/lexend, `data-lowstim`, `--text-scale`); `globals.css` does the rest; `[data-decor]` layers hide under low-stim; `MotionConfig` goes `always` reduced. `lib/ambient.ts` = Web Audio sea sounds (no files), one player for the app, `AmbientPill` to stop. `ReadAloud` = `speechSynthesis`, shown when the member turns it on | — |
| Wave 3b (077) | Quiz: rooms kind `quiz` made by `join_quiz()` at `quiz_next_slot()` (20:00/21:00 member-local; doors 10 min before, close 1 min after), `room_quiz` = 10 questions from `quiz_questions` (seed: `supabase/seed-data/quiz/build.py`, answers shuffled by hash), `quiz_picks`, reactions = `room_lines` kind `preset` with `turn` = question; `quiz_team_choice` = most picked, tie → earliest. Echoes: NOT rooms (a chain lasts days; `take_seat` would end it) — `echo_chains`, `echo_members` (turn order), `echo_turns` (draw/describe, 24 h, `echo_next` hands the last passed item on); submissions go to `screen-drawing` `{echo_turn_id}` or `screen-bottle` `{table:'echo_turns'}`, both land in `apply_text_screen('echo_turns')`; `advance-echoes` skips late turns and re-asks the screen | `apply_text_screen`, `sand_prompts`, `lib/sand.ts` |
| Wave 3a (076) | New room kinds `night_watch` (not a table: `join_night_watch()` only when `night_watch_open()` = local hour 23–03; hour-long rooms ≤12; `post_watch_line` = preset index in `room_lines.card_seq` (kind `preset`, no text) or one free line (kind `watch`, screened)), tables `blackout_tide` (page id in `rooms.prompt`, `blackout_poems.words` = indices split on `\s+` exactly like `lib/wave3.ts pageWords`), `sea_shanty` (`shanty_rows`, one instrument per player, 16-bit `steps`; sound = `lib/shanty.ts`, D minor pentatonic), `constellation` (`constellations.stars` 0–39 of `starField(room id)`; name + myth = one screened `room_lines` kind `myth`, "name\nmyth"). Keepsakes `poems` / `loops` / `skies`. Pages seeded from `supabase/seed-data/blackout_pages.py` | `room_lines` screening, `table_spec`, `get_room`, `get_keepsakes` |
| Wave 2 (075) | The Deck (`check_in()` every 60 s while focused → `member_profiles.last_seen`; `get_deck` = crew seen ≤2 min, battery, shared weather, `current_room()`; `wave_to` / `invite_crew` broadcast `wave` / `invite` on `user:<uuid>`, re-emitted as window event `gb:deck` for `DeckPings`); Noticeboard (`notices` + `notice_seats`, structured only; now = your live room, later = a Quiet Shift room set aside at a :00/:30 slot ≤12 h; visibility crew → others after 3/30 min, never on Low; `push_crew_now` pings free crew; `remind-notices`); Interest Islands (`interest_tags`, ≤5, only ordering + matching); Open House (`wander()`, `pebbles` one per visitor per Cabin per day, `my_pebbles` has no visitor); Strangers at Sea (`penpal_optins` / `penpal_pairs` / `penpal_keeps`, pen-pal letters live in `letters` with `pair_id` and stay out of crew threads; mutual keep → crew); digest (`digest_hour` / `digest_types`, `send-digests` → edge fn `send-digest`). Untangler cap counts `untangle_uses` | `letters`, `crew`, `push-gathering`, `_shared/push.ts` |
| Wave 1 (073) | Barometer (`barometer`, 6 weathers, private, `shared_weather()` to crew; 2 stormy days → `CareCard`); Task Untangler (edge fn `untangle`: `can_untangle` → crisis check → model → `save_untangle`, 10/day, `erase-old-untangles` cron at 30 days); Tidy Tide (table kind `tidy_tide`, 1–6, 15 min, private `chores`, others see `room_members.tidy_icon`); Anchor Routines (`routines` ≤3 × ≤10 steps, `routine_days` ticks per local day, `remind-routines` cron → `push-gathering` kind `routine`). `find_table` re-opens within the hour without waking anyone ("one more") | `check-message`'s `findCrisis`, `push-gathering` |
| Battery (069) | `member_profiles.battery` + `battery_set_at`; `battery_of()` reads it as Half once the member's local 6 am has passed since it was set. Low skips wake pings | — |
| Walls (069) | `crew_wall` (owner picks ≤8 crew, shuffled on read) and `driftwood_notes` (crew, 140 chars, 1 a week, screened, owner hides/reports). `get_cabin(public_id)` = a crewmate's Cabin, crew only | 063 guestbook idea |
| Text screen | generalised `screen_item(kind, ref)` for aliases, notes, letters, chat lines, answers | `check-message`, `screen-bottle`, `_shared/classify.ts` |
| Drawing screen | edge fn `screen-drawing`: SVG → PNG → vision model via OpenRouter, held until ok, fail-closed | `_shared/openrouter.ts` |
| Reports | room / letter / drawing / answer reports → `moderation_queue` → vvs tabs | 051, 065 |
| Digest | `notify_queue` + hourly cron: one daily digest at the member's chosen hour; only crew "starting now" pings instantly; per-type toggles | `notify-account`, Resend pacing |
| Rewards | `grant_reward(run_id)` → seeded gem / fish / ship part per finished activity | `lib/gems/engine.ts` |

**Build order** (each phase → `test`, each prod step needs go-ahead; one migration per phase/wave, next
free number from PLAN):
- **C1** remove Harbour (066) · **C2** identity + Cabin (067) · **C3** Quiet Shift + engine + slots +
  crew · **C4** letters + battery · **C5** Deep Water, Sand Drawing, Chain Story (+ drawing/line screen).
- **Wave 1** get things done: Sensory Kit (free), Task Untangler (10/day, private, 30-day delete), Anchor
  Routines, Tidy Tide, Ship's Barometer.
- **Wave 2** meet people: Interest Islands, Noticeboard, Strangers at Sea, Open House, The Deck, digest
  settings.
- **Wave 3** play together: Echoes, Blackout Tide, Constellation Night, Sea Shanty, Quiz Against the Sea,
  Night Watch (23–04 local, helplines pinned).
- **Wave 4** crew life: Crew Ship, Lighthouse Pact, Crew Time Capsule, Ask the Sea, Isle Commons.
- **Wave 5** Cabin & seasons: Ship's Companion, Tide Pool, Ship in a Bottle, Festivals, voyage chart,
  collectibles, weekly quests.
- Then free peek + gift membership + landing rewrite → v2/v3 → main once Dodo is live.

**SQL test invariants (every v3 migration):** no RPC returns `user_id`; non-members blocked; one-sided
intents (Keep in touch, pebbles, thanks) never reveal who; caps enforced (crew 30, Untangler 10/day,
Ask 1/week); held drawings and lines never reach others.

---

## 8. Code conventions

- TypeScript strict; ESLint: no `any`, no unused vars (prefix `_` to ignore), `no-console` except
  warn/error, no-polling rule. `@/*` alias → `apps/web/*`.
- Prefer existing helpers (`lib/timezone.ts sameTimeZone()` handles Asia/Calcutta vs Asia/Kolkata;
  `lib/supabase/*` clients). Read before writing.
- Simplest thing that works; mark deliberate shortcuts with a `ponytail:` comment naming the ceiling
  and the upgrade path.
- Sheets/dialogs inside transformed (motion) parents must **portal to `document.body`** — a transform
  breaks `position: fixed`.
- CSS `rotate` applies before Tailwind translate — use one `transform` string.
- Reduced motion: decorative loops off, entrances instant. Focus-visible rings everywhere.
- Copy: calm, short, no exclamation marks, never hint at a sender.
- SQL: every function `SECURITY DEFINER` with `SET search_path`, explicit `GRANT`s (prod relied on legacy
  default grants; local CLI grants none — 040 made them explicit). Ship a `supabase/tests/NNN_*.test.sql`
  with each migration. In SQL tests: `ALTER … SET DEFAULT` only inside a transaction; clear
  `request.jwt.claims` before server-side inserts; STABLE functions don't see a VOLATILE call's writes in
  the same statement — split assertions. Prod read-only checks: `DO` block ending in `RAISE EXCEPTION`
  with the results (rolls back).
- Commits: Conventional Commits with scope — `feat(web)`, `fix(db)`, `feat(db,functions)`, `ci:`,
  `chore(db)`, `test(db)`, `perf(web)`, `fix(moderation)`. Subject says the user-visible effect.
  Plus the docs update from §1.

---

## 9. Testing & local-environment gotchas

- **Ports:** another project ("shindig") owns 54321/54322. The glassbottles local stack usually runs on
  **55321/55322** (ports shifted locally, never committed). `supabase migration up --local` can hit the
  wrong DB — use `--db-url 'postgresql://postgres:postgres@127.0.0.1:55322/postgres?sslmode=disable'`.
  When the shared stack is broken or behind, copy `supabase/` to a scratch dir with a new `project_id`
  and ports (563xx/573xx/583xx), `supabase start -x …`, seed Vault, and `supabase stop --project-id X
  --no-backup` after.
- **Port 3000** may belong to another project; Playwright's `webServer` would reuse/overwrite it. Use a
  temp config with `webServer: undefined` and `E2E_BASE_URL=http://localhost:3100` (or :3118).
- Run e2e against a **production build** (`next build && next start`), never `next dev` (full reloads
  mid-test). A concurrent `next dev` wipes `.next` mid-run (no `BUILD_ID`, `_error.js` missing).
  Don't `rm -rf .next` before a build (loses cached Google Fonts → flaky `next/font` failure
  "Cannot read properties of null (reading '1')"; build with a retry loop). Do clear stale `.next/types`
  after branch switches if `tsc` complains.
- Use `localhost`, not `127.0.0.1`. Fixture timezones must stamp `timezone_changed_at` or browser sync
  overrides them.
- Under machine load (>~40) local e2e produces bogus sign-in hangs and `57014` statement timeouts —
  rerun serially before believing failures. Keep the Mac awake (`caffeinate`) for long runs.
- Known flaky/env-only failures (not app bugs): `safety.spec:25` on phone profiles; `moderation.spec`
  stubbed check-message occasionally hangs; `sparks.spec:24` without edge-runtime; delivery/ripple on a
  drifted local DB (`PGRST204 profiles.timezone` → reset local DB, ask first).
- Headless Chromium: denies `Notification` (stub `Notification.permission`), loses WebGL on repeat
  launches, min window 500 px (use device emulation for phones). WebKit screenshots don't render
  `backdrop-filter`; judge glass in Chromium. Bobbing elements slow Playwright clicks — emulate reduced
  motion. Use exact names (`'Fish'` matches "Jellyfish").
- Shell: macOS `sed -E` ignores `\b` (use perl); zsh doesn't word-split `$VAR` commands.
- PL/pgSQL ends an `IF` condition at the first `THEN`, so wrap a `CASE` in parentheses there (070 failed
  on it; apostrophes in comments were a false lead). In validations, `jsonb_typeof(x -> 'k') <> 'number'`
  is NULL for a missing key and lets junk through: use `IS DISTINCT FROM`, or `COALESCE(…, FALSE)` (073
  fixed 067's `valid_avatar` / `valid_cabin` this way).
- SQL tests that depend on the clock (quiz slots) check the maths once, then `CREATE OR REPLACE` a stand-in inside the rolled-back transaction (077).
- SVG tap targets must not overlap: `starField` keeps stars ≥8 apart (076) because one star's hit circle swallowed its neighbour's clicks.
- `components/ui/Tabs` buttons are `type="button"` (075): without it a tab inside a `<form>` submitted it.
- Port 3123 may be held by another session's server; pick a free port for `next start` (Wave 2 used 3131).
- SQL tests: a client-role query on a closed table raises `insufficient_privilege` — the same error many
  RPCs raise on purpose. Read fixtures as the admin role (temp table `t`), and when catching
  `insufficient_privilege`, check `SQLERRM`.
- `supabase db push` prints "Remote database is up to date" **after** applying — verify with
  `supabase migration list --linked`.
- The GitHub "Deploy" workflow always fails (no `VERCEL_TOKEN` secret). Real deploys come from Vercel's
  Git integration. Ignore it or fix it (PLAN).

---

## 10. Release checklists

**Prod (main):** PR from feature branch → CI green (typecheck, lint, vitest, SQL tests, Playwright) →
user go-ahead → deploy edge functions that changed → `supabase db push --linked` (verify with
`migration list --linked`) → merge/fast-forward `main` → Vercel prod Ready → live smoke (sign in, throw,
screen verdicts) → `CHANGELOG.md` + `PLAN.md` updated.

**Test (v2):** branch off `origin/test` tip (re-check it didn't move) → local checks on an isolated stack
→ user go-ahead per step: functions → migrations (prod DB!) → fast-forward `origin/test` → preview Ready
→ check test + vvs load and prod unchanged → `PLAN.md` updated.

**Auth email templates:** §6.2 procedure. The wordmark PNG `/email/wordmark-sand@3x.png` must be live
before deploying emails that reference it.
