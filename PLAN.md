# PLAN.md — glassbottles.app live status

What is where, what's in flight, what's next. Rules and architecture live in `AGENTS.md`.

**Update on every commit** (AGENTS.md §1): add a Commit log line, then fix any line below the commit made
stale. A Claude Code hook blocks `git commit` until this file has changes. **Every product decision** goes
into §6 Decisions the same session, even before code exists.

> Snapshot as of **2026-12-12**. Lines: main (prod), test (v2), v3 (`feat/v3-*`, in build).

---

## 1. Environments right now

| Env | Branch / tip | DB migrations applied | What users get |
|---|---|---|---|
| Prod `glassbottles.app` | `origin/main` = `0417b66` (PR #8 email redesign) | prod DB has **001–073** (v2 + v3 schema present, dormant for main) | v1 ritual: Sea, Inbox, Settings; live filter + crisis hold + rate limit (PR #5–#7); 18+ gate; email v2 |
| Test `test.glassbottles.app` | `origin/test` = `72a7581` (v3 C1–C5 + Waves 1–2 + 3a, released 2026-12-12) | same prod DB | v2 (Keeper, Shelf, currents, Atelier, Moby Dick) + v3 Cabin, Gather (Quiet Shift, Deep Water, Chain Story, Sand Drawing), crew, letters, battery, walls, keepsakes, Sensory Kit, Barometer, Untangler, Tidy Tide, Routines, the Deck, Noticeboard, interests, Open House, Strangers at Sea, daily digest, Night Watch, Blackout Tide, Sea Shanty, Constellation Night. Harbour removed |
| Admin `vvs.glassbottles.app` | `origin/test` | same prod DB | vvs console (065). DNS CNAME resolves (seen 2026-12-12); login page redirects as expected |

- Next free migration number: **078** (055–073, 075, 076 on `test` + prod DB; **074** = `feat/v3-landing` founding interest, unreleased; **077** = `feat/v3-wave3b`, unreleased; never reuse a number). 075 landed before 074, so `db push` of 074 needs `--include-all`.
- Edge functions deployed to prod project: check-message, screen-bottle (v3: + Cabin notes, 2026-12-12),
  notify-receiver, moderation-alert, push-notify (old version on purpose), spark, notify-kayak,
  notify-account, push-gathering (v3, 2026-12-12), screen-drawing (v3 C5, 2026-12-12), untangle (v3 Wave 1, redeployed with Wave 2), send-digest (v3 Wave 2, 2026-12-12). `notify-kayak` is dormant: delete on go-ahead.
- `app_settings.auto_suspend_on_strikes` = ON (until vvs cutover).

---

## 2. In flight

| Worktree | Branch | State | Next step |
|---|---|---|---|
| `~/Documents/glassbottlesapp` | `feat/check-rate-limit` | `origin/main` is 3 ahead (PR #8). Branch has `5a861ac` consent button full width, `8aad5af` held-draft edit restores Seal & Throw (on test as `16bd1ff`/`0cde9b4`) + docs commit | Rebase onto `origin/main`, PR → main (needs go-ahead) |
| `~/Documents/glassbottles-v3` | `feat/v3-remove-harbour` | v3 **C1**, local only, off `origin/test` `0cde9b4`: `d120e6d` client drops Harbour/Kayak, `b6afe92` mig 066, + docs commit. Verified on isolated stack gbv3 (593xx): tsc, lint, 143 vitest, 21 SQL tests, 36 Playwright desktop | Go-ahead → push test (client) → `db push` 066 → delete `notify-kayak` |
| `~/Documents/glassbottles-cabin` | `feat/v3-cabin` | v3 **C2**, rebased on `feat/v3-remove-harbour` docs: `ce41a82` (was `082be39`) Cabin with alias, avatar, pinned note — `/cabin`, `components/cabin`, `lib/avatar`, `lib/cabin`, mig 067 + test, `e2e/cabin.spec.ts`, screen-bottle screens Cabin notes | Release after C1 |
| `~/Documents/glassbottles-wave3b` | `feat/v3-wave3b` | v3 **Wave 3b**, off `f333d59`: mig 077 — Quiz Against the Sea (rooms at 20:00 and 21:00 member-local, doors 10 min early; 10 questions × 30 s from a 496-question bank; live picks + 4 preset reactions; team = majority, tie to earliest; beat the sea's 7) and Echoes (own tables `echo_chains` / `echo_members` / `echo_turns`; 4–6 players, 24 h a turn, draw ↔ describe, each turn screened before the next sees it, skipped turns pass on the last passed item, reel to Cabins; `advance-echoes` cron). `screen-drawing` + `screen-bottle` learn echo turns, `push-gathering` learns `echo_turn`. Verified on scratch `gbwave2` (reset to 001–077): 31 SQL files, 168 vitest, tsc, lint, wave3a+3b on 3 devices (18), full desktop 76 + 3 load flakes that pass serially | Your review of the bank (page below) → go-ahead → deploy `screen-drawing`, `screen-bottle`, `push-gathering` → `db push` 077 (prod DB) → fast-forward test |
| `~/Documents/glassbottles-wave3` | `feat/v3-wave3a` | v3 **Wave 3a**, off `146e50f`: mig 076 — Night Watch (Gather card only 23:00–04:00 local, room ≤12 for an hour, 10 preset lines + one screened free line a visit, helplines pinned, crisis → held), Blackout Tide (table 2–6, 10 min, 36 public-domain pages in `blackout_pages`, poem = word indices, gallery at the end), Sea Shanty (table ≤4, 10 min, 5 Web Audio instruments in D minor pentatonic, 16-step rows as bitmasks), Constellation Night (table 3–5, 15 min, 40-star field seeded from the room id, shapes + one screened "name\nmyth" line); all kept in Cabins. `push-gathering` learns the new tables. Verified on scratch `gbwave2` (643xx, reset to 001–076): 30 SQL files, 168 vitest, tsc, lint, wave3a on 3 devices (12), full desktop e2e 77 | **Released to test 2026-12-12** (push-gathering deployed, 076 in prod DB, test = `72a7581`). Live check: Gather shows the three Play together tables, Night Watch card hidden by day, Cabin loads, no console errors, anon calls refused. Not joined live (opening a table wakes real members) |
| `~/Documents/glassbottles-wave2` | `feat/v3-wave2` | v3 **Wave 2**, off `0afc39c`: mig 075 — the Deck (crew seen ≤2 min via a 60 s focused check-in, weather, battery, current activity; wave, walk in, ask to join), Noticeboard (structured; now = the room you're in, later = Quiet Shift at a :00/:30 slot ≤12 h; crew see it first, others after 3/30 min, Low sees none; crew pinged for "now"; reminder cron), Interest Islands (≤5 fixed tags), Open House (wander + one pebble a day, owner never sees who), Strangers at Sea (Monday matching, 3 letters each over 2 weeks, mutual keep → crew), daily digest (hour default 18:00, push else email; new edge fn `send-digest`), Untangler cap now counts uses. Verified on scratch `gbwave2` (643xx): 29 SQL files, 161 vitest, tsc, lint, wave2 + gatherings on 3 devices (21), full desktop e2e 73 | **Released to test 2026-12-12** (send-digest, push-gathering, untangle deployed; 075 in prod DB; test = `78d0f40`). Live check passed: Gather shows Deck + Noticeboard, Strangers at Sea, Wander (no open Cabins yet), Settings section saves; anon calls refused. Local: Settings card padding fix + these docs, not pushed |
| `~/Documents/glassbottles-wave1` | `feat/v3-wave1` | v3 **Wave 1**, off `778b3a4`: Sensory Kit (free, browser-only: reading font, text size, low stimulus, read-aloud, sea sounds), mig 073 (Barometer, Task Untangler + edge fn `untangle`, Tidy Tide, Anchor Routines with reminders; NULL-safe 067 checks). Verified on scratch `gbwave1` (653xx, `~/Documents/.gb-scratch`): 28 SQL files, 157 vitest, tsc, lint, wave1/deep/gatherings on 3 devices, full desktop e2e 68 + gatherings re-run | **Released to test 2026-12-12** (untangle + push-gathering deployed, 073 in prod DB, test = `13b0054`). Live check passed: a real untangle (7 steps), tick saved, delete |
| `~/Documents/glassbottles-play` | `feat/v3-play` | v3 **C5a**, off `e851c5f`: mig 070 tables (find/open, wait ≤15 min, begin when full or on Begin), Deep Water (200-card deck, turns, answers screened via `room_lines`), `wake_members` shared, `stayed()` needs a real end; lobby card, waiting table, Deep Water room, `KeepInTouch` component; push-gathering + screen-bottle updated. Verified on scratch gbplay (643xx): 25 SQL files, 147 vitest, tsc, lint, full desktop e2e 62 passed, deep-water/gatherings/letters/cabin on 3 devices + **C5b** mig 071 Chain Story (turns, openers, keepsakes in Cabin) + Sand prompts; 26 SQL files, full desktop e2e 63 passed, chain/deep/gatherings on 3 devices + **C5c** mig 072 Sand Drawing (live strokes, undo, drawings vision-screened by new edge fn `screen-drawing`, keepsakes); 27 SQL files, 151 vitest, full desktop e2e 64 passed, sand/chain/deep on 3 devices | **Released to test 2026-12-12** (3 functions deployed, 070–072 in prod DB, test = `4416127`). Next: Wave 1 |
| `~/Documents/glassbottles-letters` | `feat/v3-letters` | v3 **C4**, off `2de5b74`: mig 069 letters (crew-only, ≤1,000 chars, 1/day per crewmate, ≥1 h or slow = their 8 am, no receipts), social battery (Half again at local 6 am), Crew wall (pick ≤8), Driftwood wall (1 line/week), crew Cabin visits, reports → `user_reports`; `/letters`, `/letters/[member]`, `/cabin/[member]`, Cabin tab badge. Verified on scratch stack gbletters (633xx): 24 SQL test files, 147 vitest, tsc, lint, letters/gatherings/cabin specs on 3 devices, full desktop e2e (2 load/race failures fixed and re-run green) | **Released to test 2026-12-12** (screen-bottle redeployed, 069 in prod DB, test = `94c4086`) |
| `~/Documents/glassbottles-crew` | `feat/v3-quiet-shift` | v3 **C3**, off `ce41a82`: mig 068 gatherings (rooms, Quiet Shift every :00/:30 UTC + start now, private goals + lanterns, drift away, Keep in touch → crew, `activity_runs`, `close-rooms` cron, `room:<id>` Realtime hint), edge fn `push-gathering`, `/gatherings` + `/gatherings/[room]`, crew list on `/cabin`, Gather tab. Verified on scratch stack gbcrew (623xx): 23 SQL test files, 147 vitest, tsc, lint, full desktop e2e + gatherings/cabin on 3 devices | Release after C2: deploy `push-gathering` → `db push` 068 → push client |
| `~/Documents/glassbottles-harbour` | `fix/currents-polish` | `b7a9914`, local only: current picker under the text box, full-screen picker, theme survives tab/browser switch. Based on `a9bcf5a` | Rebase on `origin/test`, go-ahead, fast-forward test |
| `~/Documents/glassbottles-shelf` | `fix/shelf-art` | **Uncommitted**, off `282d597`: Shelf renders real SailingSea + flat inline SVG shore, CSS planks | Verdict on look → rebase over currents-polish → release to test |
| `~/Documents/glassbottles-ui` | `feat/harbour-ui` | `a9bcf5a`, released to test | Worktree can be removed |
| `~/Documents/gb-email` | `feat/email-redesign` | merged as PR #8 | Worktree can be removed |

Local `main` is stale (`12ed71f`); always branch from `origin/main`. v3 branches stack off `origin/test`.

---

## 3. Waiting on the user

- [ ] **Review:** Quiz bank (496 questions) — https://claude.ai/artifact/CfLbh7hoH76sCLznZ2ZWUW ; say numbers to drop or fix.
- [ ] **Go-ahead:** release v3 Wave 3b (`feat/v3-wave3b`): deploy `screen-drawing`, `screen-bottle`, `push-gathering` → `db push` 077 on the prod DB → fast-forward test.
- [ ] **Go-ahead:** delete the dormant `notify-kayak` edge function (066 is live; nothing calls it).
- [ ] **Admin password:** the admin account is Google-only; vvs is password-only. Set one via
      "Forgot password" on the main site (agents never set or handle it).
- [ ] **Go-ahead:** PR `feat/check-rate-limit` → main (two moderation UI fixes to prod).
- [ ] **Go-ahead:** release `fix/currents-polish` to test.
- [ ] **Verdict:** Shelf art on `fix/shelf-art`.
- [ ] **Go-ahead:** vvs live cutover (see Next #3).
- [ ] **Dodo:** account is test-mode only; new v3 products ($4.99 / $39 / $79) not created; v2/v3 → main deferred.
- [ ] **Decide:** fix or delete `.github/workflows/deploy.yml` (always fails, no `VERCEL_TOKEN`).

---

## 4. Next (ordered)

**Main / v2 line**
1. Ship the two moderation fixes to prod (rebase `feat/check-rate-limit` on `origin/main`, CI, PR, merge).
2. Release `fix/currents-polish` to test; then `fix/shelf-art` on top.
3. **vvs cutover to live**: port report UI + policies to main → move domain → set
   `app_settings.auto_suspend_on_strikes = FALSE` → only then change the auto-suspend sentence in
   guidelines and terms. Fold v3 report tabs (rooms, letters, drawings) into the same rework, and drop the
   dormant Kayak tables then.
4. Redeploy `push-notify` only after main has `/shelf` (new URL 404s on prod today).
5. Optional: Supabase custom domain (e.g. `auth.glassbottles.app`) so Google consent stops showing
   `supabase.co`; add the new redirect URI to GCP OAuth client.

**v3 line** (AGENTS.md §7.8; one worktree per phase/wave, each prod step needs go-ahead)
7. Member gate rename (`is_keeper` → `is_member`) + new Dodo products ($4.99 / $39 / $79).
8. **C1–C5 released to test 2026-12-12** (`4416127`; 066–072 in prod DB; screen-bottle, push-gathering, screen-drawing deployed). Live two-account check on test still to do (Cabin, Quiet Shift, letters, the three tables, one real Sand Drawing through screen-drawing).
11. **Waves 1–5** — Wave 1 released; Waves 1–2 released to test; Wave 3a released to test; 3b built on `feat/v3-wave3b` (local); Wave 4 next (Echoes, Quiz) (get things done → meet people → play together → crew life → Cabin & seasons).
12. Free peek + anonymous gift membership + landing rewrite → v2/v3 → main merge once Dodo is live
    (expected conflicts: terms, privacy, sign-up, ReceivedBottle, bottleApi, home; HeldNotice copy for
    `minor` / `review`; prod needs Member + Dodo + VAPID env in Production scope).

---

## 5. Known issues / debt

- `deploy.yml` GitHub workflow fails on every push (no secret); Vercel Git integration does the real deploy.
- CI runs only on PRs to `main`; releases to `test` (and v3) get no CI — run checks locally.
- `README.md` is from June 2026: mentions Framer Motion, WhatsApp, `/api/bottles/*` routes, migrations to 023.
- Agent defs `bella.md`, `felix.md` (and others) still mention Framer Motion / WhatsApp.
- `get_logbook` still returns `style` (unused by client) and hands it to ex-Keepers, against "lapse turns plain".
- `.env.example` defaults `NEXT_PUBLIC_APP_URL` to the test URL.
- Kayak tables stay dormant after 066 (065 admin functions read them); drop with the vvs rework.
- e2e env-only flakes: `safety.spec:25` (phones), `moderation.spec` stub hang, `sparks.spec:24` without
  edge-runtime, delivery/ripple on drifted local DB; `keeper.spec` needs Realtime in the scratch stack.
- vvs "remove" doesn't know `letter` / `driftwood_note` reports yet (warn / suspend / ban work); fold into the vvs rework.
- `screen-drawing` (resvg + vision model) is untested end to end: no Deno or edge runtime locally. Check one real drawing on test after release.
- Cabin page is long (battery, weather, letters, crew, walls, keepsakes): group into a "Today" card later.
- Sensory Kit prefs are per device (localStorage); sync via `member_profiles` if asked.
- Untangler delete-resets-cap and first-step size: fixed on `feat/v3-wave2` (075 counts uses; prompt asks for a one-hand first step), live once Wave 2 ships.
- Wave 2 unverified (local and live): `send-digest` delivery and the crew "now" push (no edge runtime in the scratch stack); the wave toast over Realtime passed e2e.
- Wave 3a shortcuts: Constellation Night is live-only (spec allowed async); constellations show in Cabin keepsakes, not yet in the Sea's `NightSky`; Shanty tempo fixed at 92 BPM and loops play from keepsakes (no "now playing" Cabin setting yet); Gather is now a long page (consider grouping).
- Wave 3b shortcuts: finished Echoes chains are not in `activity_runs` (it needs a room) — Wave 5 rewards must read `echo_chains` too; Echoes items can't be reported (each is screened first); no wake/reminder push for quiz slots; Echoes has no live mode yet (spec: live when all present); quiz e2e seats players in a seeded room because slots follow the real evening clock.
- e2e under 2 workers: `dressing.spec:73`, `sand-drawing.spec:30`, `wave1.spec:68` flaked once (pass serially).
- Blackout pages are typed from memory of public-domain texts; spot-check wording against a source edition before prod.
- Letters have no instant push or email; the Wave 2 daily digest (075) mentions them once a day.
- SQL tests after an e2e run on the same DB: `042_bottle_dressing` trips the 24 h timezone guard on e2e users — `supabase db reset` first.
- Shared local Supabase stack can lag — use an isolated scratch stack (v3 used `gbv3`, ports 593xx).
- `.rtk/filters.toml` is untrusted (`rtk trust` to review) — RTK prints a warning on some commands.

---

## 6. Decisions (newest first)

Format: `- YYYY-MM-DD · topic · decision — where it's recorded`. Settled: don't re-ask.

- 2026-12-12 · v3 Wave 3b · Quiz slots 20:00 and 21:00 in each member's own time; 10 multiple-choice questions, 30 s each, team answer = majority, preset reactions only, beat the sea's 7 of 10; bank topics sea & nature, words & books, world & history (no wars/politics), food/music/art — memory `v3-25-features-decisions.md`
- 2026-12-12 · v3 Wave 3 · Split in two: 3a = Night Watch, Blackout Tide, Sea Shanty, Constellation Night; 3b = Echoes,
  Quiz; each half released on its own go-ahead. Quiz bank ~500 written by Claude, reviewed by the user on a page; AI
  drafts + vvs queue later. Blackout pages: Melville, Thoreau, Whitman, Conrad, Stevenson, Chopin, Jewett (Woolf's The
  Waves after 2027-01-01). Night Watch: Gather card only 23:00–04:00 local, members only, room ≤12, helplines pinned —
  memory `v3-25-features-decisions.md`
- 2026-12-12 · v3 Wave 2 · The Deck at the top of Gather; "on deck" = seen in the last 2 min; digest at 18:00
  local by default, push then email; notices "now" or a :00/:30 time later today. Defaults taken: later notices
  are Quiet Shifts only (tables need everyone at once); strangers see a "now" notice after 3 min, a later one
  after 30; 30 fixed interest tags, never shown on a Cabin; pebbles shell/star/wave/feather/lantern; pen pals
  matched Mondays 06:00 UTC, 3 letters each, 1 a day, over 2 weeks; reporting a pen-pal letter ends the pairing
  — memory `v3-25-features-decisions.md`
- 2026-12-12 · v3 Wave 1 · Defaults taken (no question asked, plan was settled): reading fonts Atkinson
  Hyperlegible + Lexend (OpenDyslexic isn't on Google Fonts); Sensory prefs per device; Tidy Tide = table of
  1–6 that one person can begin; "one more" re-opens without waking anyone; Routines "with company" = start a
  Quiet Shift with the routine as goal; migration numbers 073 = Wave 1, 074 = landing (agreed with that session)
- 2026-12-12 · v3 C5 · Deep Water deck (200 cards) approved as written; C5 released to test — memory `v3-25-features-decisions.md`
- 2026-12-12 · v3 C5 · Deep Water = curated ~200 cards in 3 levels, reviewed by the user, no runtime AI;
  Sand Drawing = one sand pen, 6 colours, undo, vision-screened before saving; Chain Story = live, 3–5
  people, 60 s a line, 6 rounds — memory `v3-25-features-decisions.md`
- 2026-12-12 · v3 C4 · Battery eases back to Half at local 6 am; Crew wall = owner picks ≤8, unannounced,
  shuffled; Driftwood = 1 line a week per crewmate, 140 chars, screened, hideable, newest 12; crew removal
  keeps received letters, drops floating ones — memory `v3-25-features-decisions.md`
- 2026-12-12 · v3 C3/C4 · Shifts every :00 and :30 UTC (half-hour zones get their own hour); letters
  ≤1,000 chars, 1 a day to each crewmate — memory `v3-25-features-decisions.md`
- 2026-12-12 · v3 C3 · Quiet Shift goals private (room sees a lantern only); shifts every hour on the
  hour + "start one now" waking opted-in members; rooms up to 6; Keep in touch offered at the end of
  every shared activity to those who stayed, one-sided taps hidden, expire in 7 days —
  memory `v3-25-features-decisions.md`
- 2026-12-12 · docs · Docs live on both lines (main + v3); updated on every commit and every product
  decision; §0 non-negotiables #1/#5/#6 rewritten for v3; v2 leftovers kept, Kayak items dropped —
  memory `docs-on-every-commit.md`
- 2026-12-12 · v3 C2 art · Cabin = wall view, teak default (driftwood + captain's brass = unlocks);
  avatar = round badge, 8 species kept — memory `v3-25-features-decisions.md`
- 2026-12-12 · v3 features · All 25 extra features approved, built in 5 waves after C1–C5; Founding $79;
  crew cap 30 (5 first week); letters ≥1 h + "send slow"; one daily digest; drawings vision-screened,
  fail-closed; Sensory Kit free — memory `v3-25-features-decisions.md`, spec `i-want-to-build-pure-riddle-…`
- 2026-12-12 · v3 pivot · Members-only anonymous social for introverts/ADHD; bottle ritual stays free;
  pseudonym + avatar + Cabin; crew via shared activity; slow letters; $4.99/mo · $39/yr; Harbour removed —
  memory `v3-social-pivot-decisions.md`, spec `i-want-to-make-rippling-reef-…`

Older decisions: see memory files listed in `MEMORY.md` (v2 Keeper, Shelf, no coins, seas & shapes, vvs).

---

## 7. Commit log (newest first)

Format: `- YYYY-MM-DD · branch · type(scope): subject — why/effect`

- 2026-12-12 · feat/v3-wave3b · feat(web,db,functions): Wave 3b — Quiz Against the Sea (evening slots, 10 × 30 s, team majority vs the sea's 7) and Echoes (slow draw/describe chains, screened per turn, reels to Cabins) (mig 077)
- 2026-12-12 · feat/v3-wave3b · chore(data): Quiz Against the Sea bank, 496 questions in 4 topics (seed data only, no migration yet)
- 2026-12-12 · feat/v3-wave3a · docs(plan): Wave 3a released to test (72a7581), 076 in prod DB, live-checked
- 2026-12-12 · feat/v3-wave3a · feat(web,db,functions): Wave 3a, play together — Night Watch, Blackout Tide, Sea Shanty, Constellation Night (mig 076); push-gathering wakes for the new tables; stars spaced so each is tappable
- 2026-12-12 · feat/v3-wave2 · fix(web): pad the Settings "Meeting people" card; docs(plan): Wave 2 released to test (78d0f40), 075 in prod DB, live-checked
- 2026-12-12 · feat/v3-wave2 · feat(web,db,functions): Wave 2, meet people — the Deck, Noticeboard, Interest Islands, Open House, Strangers at Sea, daily digest (mig 075; new edge fn send-digest); Untangler counts uses; Tabs no longer submit forms
- 2026-12-12 · feat/v3-wave1 · docs(plan): Wave 1 released to test (13b0054), 073 in prod DB, untangle live-checked; found the delete-resets-cap flaw
- 2026-12-12 · feat/v3-wave1 · feat(web,db,functions): Wave 1, get things done — Sensory Kit (free), Barometer, Task Untangler, Tidy Tide, Anchor Routines (mig 073; new edge fn untangle)
- 2026-12-12 · feat/v3-play · docs(plan): v3 C5 released to test (4416127), 070–072 in prod DB, screen-drawing deployed; deck approved as written
- 2026-12-12 · feat/v3-play · feat(gatherings,db,functions): Sand Drawing with a vision screen for kept drawings — C5c (mig 072; new edge fn screen-drawing; OpenRouter image input)
- 2026-12-12 · feat/v3-play · feat(gatherings,db): Chain Story tables and story keepsakes — C5b: a minute a turn, six rounds, screened lines, stories kept in Cabins (mig 071)
- 2026-12-12 · feat/v3-play · chore: drop a committed __pycache__ file, ignore __pycache__/
- 2026-12-12 · feat/v3-play · feat(gatherings,db,functions): activity tables and Deep Water — C5a: find/open tables, waiting + Begin, 1:1 card turns, screened answers (mig 070; screen-bottle + push-gathering)
- 2026-12-12 · feat/v3-letters · docs(plan): v3 C4 released to test (94c4086), 069 in prod DB, screen-bottle redeployed; C5 decisions
- 2026-12-12 · feat/v3-letters · feat(letters,db,functions): crew letters, social battery, Crew wall and Driftwood wall — C4 (mig 069; screen-bottle screens letters + driftwood)
- 2026-12-12 · feat/v3-quiet-shift · docs(plan): v3 C1–C3 released to test (08d2554), 066–068 in prod DB, screen-bottle + push-gathering deployed
- 2026-12-12 · feat/v3-quiet-shift · fix(gatherings): shifts start every half hour — half-hour timezones (India) get a shift on their own hour (068, unreleased)
- 2026-12-12 · feat/v3-quiet-shift · feat(gatherings,db,functions): Quiet Shift rooms, lanterns and crew — C3: hourly + start-now rooms, private goals, drift away, Keep in touch → crew, activity_runs (mig 068; push-gathering)
- 2026-12-12 · feat/v3-cabin · rebased onto the v3 docs: C2 is now ce41a82
- 2026-12-12 · feat/check-rate-limit + feat/v3-remove-harbour · docs(plan): record v3 C2 commit 082be39 and its release order — status follows the Cabin session
- 2026-12-12 · feat/v3-cabin · feat(cabin,db,functions): members get a Cabin with alias, avatar and pinned note (082be39, local; mig 067)
- 2026-12-12 · feat/v3-remove-harbour · docs: add living docs and commit hook to the v3 line — v3 commits now hook-enforced
- 2026-12-12 · feat/check-rate-limit · docs: v3 pivot in AGENTS/PLAN/CLAUDE, decisions log, commit hook — §0 rewritten, §7.8 v3, PLAN Decisions section
- 2026-12-12 · feat/v3-remove-harbour · feat(db): 066 brings the Harbour ashore — Kayak cron off, client RPCs dropped, cities erased (b6afe92, local)
- 2026-12-12 · feat/v3-remove-harbour · feat(web): remove the Harbour and Kayak voyages from the app (d120e6d, local)
- 2026-11-03 · feat/check-rate-limit · docs: add PLAN.md and AGENTS.md, rewrite CLAUDE.md, enforce docs-on-every-commit hook — one source of truth for agents; kitty retargeted to root docs
- 2026-11-02 · feat/check-rate-limit · fix(moderation): editing a held draft restores Seal & Throw at once — verdicts keyed to judged text (test: 0cde9b4)
- 2026-11-02 · feat/check-rate-limit · fix(consent): make the age-confirm button full width (test: 16bd1ff)
- 2026-11-02 · test · feat(ui): centred page titles, full-screen Kayak screens, mast by the Build button (a9bcf5a)
- 2026-11-02 · test · feat(vvs): log out + tab bar in view; password-only login; admin console for reports and blocks (282d597, 280b573, 86a42c9; mig 065)
- 2026-11-02 · test · fix(harbour): address code review of Kayak voyages (4fab79f; mig 064)
- 2026-11-01 · test · feat(harbour): Kayak voyages replace the daily twelve (252468c; mig 063)
- 2026-10-25 · main · feat(moderation): rate-limit check-message to 60 checks per 10 min per user (PR #7; mig 054)
- 2026-10-25 · main · fix(db): move audit additions from 052 into 053 (PR #6)
- 2026-10-24/25 · main · live check-message filter, crisis held not delivered, audit fixes (PR #5; mig 052)
- 2026-10-24 · main · fail-closed moderation, blocklist, queue, strikes, 18+ gate (PR #4; mig 051)
