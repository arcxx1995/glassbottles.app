# CLAUDE.md — glassbottles.app (Claude Code layer)

The full project manual is **AGENTS.md** and live status is **PLAN.md**; both are imported below and
apply in full. This file adds only what is specific to Claude Code on this machine.

@AGENTS.md
@PLAN.md

---

## 1. Docs on every commit — enforced

- Follow AGENTS.md §1 on **every** commit: Commit log line + stale lines in `PLAN.md`, plus `AGENTS.md` /
  `CLAUDE.md` when the change touches what they describe. Same commit as the code.
- `.claude/settings.json` registers a PreToolUse(Bash) hook → `.claude/hooks/require-plan-update.sh`.
  It exits 2 (blocks) on any `git commit` (incl. `rtk git commit`, `git -C dir commit`,
  `cd dir && git commit`) when `PLAN.md` has no changes in that checkout. If blocked: update the docs,
  stage them, commit again. Don't work around the hook.
- The `kitty` subagent owns doc upkeep for bigger syncs (after releases, or when several commits landed
  without good log lines).

<!-- rtk-instructions v2 -->
## 2. RTK — always prefix shell commands with `rtk`

RTK filters command output to save tokens (60–90%). If RTK has no filter for a command it passes
through unchanged, so prefixing is always safe — including inside chains:
`rtk git add . && rtk git commit -m "…" && rtk git push`.

| Area | Commands |
|---|---|
| Git / GitHub | `rtk git status / diff / log / show / add / commit / push / pull / branch / fetch / stash / worktree`; `rtk gh pr view`, `rtk gh pr checks`, `rtk gh run list`, `rtk gh issue list`, `rtk gh api` |
| Build / lint | `rtk tsc`, `rtk lint`, `rtk next build`, `rtk prettier --check` |
| Tests | `rtk vitest`, `rtk playwright test`, `rtk test <cmd>` (failures only) |
| JS tooling | `rtk pnpm install / list / outdated`, `rtk npm run <script>`, `rtk npx <cmd>` |
| Files | `rtk ls`, `rtk read`, `rtk grep` (format flags `-c -l -L -o -Z` run raw), `rtk find` |
| Debug | `rtk err <cmd>`, `rtk log <file>`, `rtk json <file>`, `rtk summary <cmd>`, `rtk env`, `rtk diff` |
| Network | `rtk curl <url>`, `rtk wget <url>` |
| Meta | `rtk gain`, `rtk gain --history`, `rtk discover`, `rtk proxy <cmd>` (raw, unfiltered) |

Gotchas: `rtk next build` hides useful build output — use `rtk proxy pnpm --filter web build` when
checking a build. `.rtk/filters.toml` is untrusted (warning on some commands) until `rtk trust`.
If `rtk gain` fails, the wrong `rtk` (Rust Type Kit) is on PATH.
<!-- /rtk-instructions -->

## 3. Permissions, auto mode, sandbox

- The auto-mode classifier blocks `supabase db push --linked`, `supabase functions deploy` and prod
  reads/dumps unless the user approves **in the current turn**. Ask with AskUserQuestion naming the prod
  DB (`fsjgccmtthbwvcqodmsx`) and the exact step; a vague "deploy test" isn't enough. Test shares that DB.
- Never run `supabase config push` (AGENTS.md §6.2).
- Supabase CLI token lives in the macOS keychain (service "Supabase CLI"). `security find-generic-password`
  hangs inside the Bash sandbox; run it with the sandbox disabled, never print the token.
- Long-running servers (`next start`, local stacks): start with Bash `run_in_background`, not
  `nohup … &` (those died mid-run and caused 18 bogus `ERR_CONNECTION_REFUSED` failures).
- `.claude/settings.local.json` holds personal allow rules (not committed).

## 4. Sessions and worktrees

- Several Claude sessions work on this repo at once. **One worktree per session.** Check
  `rtk git worktree list` and `git branch --show-current` before scripted edits; never commit in another
  session's worktree. Create new ones under `~/Documents/glassbottles-<topic>`.
- The main checkout `~/Documents/glassbottlesapp` has had other sessions' uncommitted work on it before —
  look before you touch, and beware `git commit -a`.
- Local Supabase port shifts in `supabase/config.toml` are never committed.

## 5. Tools & integrations

- **Supabase MCP** (`mcp__claude_ai_Supabase__*`): `execute_sql`, `list_migrations`, `get_advisors`,
  logs. Treat writes as prod changes (§3). Prefer a local `supabase start` stack for experiments.
- **Vercel MCP** lacks team scope for this project → use the CLI:
  `vercel api '/v6/deployments?projectId=…&teamId=team_VtkJeEDxlzBNvw17fWWwdx4M'`. Deploys come from
  the Git integration; confirm preview/prod "Ready" after pushes. Local Vercel CLI is outdated (59.x).
- **Supabase Management API** for auth config (templates, `uri_allow_list`): GET → PATCH only the needed
  keys → read back; the GoTrue restart takes >2 min.
- **Browser checks:** Claude-in-Chrome for look-only checks (the user's Chrome may be signed in on test
  as a Keeper); Playwright device emulation for phone sizes (headless Chrome min window 500 px).
- **Don't use Spline/Hana** for art (user instruction). Paint in code.
- **Plans** live in `~/.claude/plans/*.md`, one per feature round. Current specs (v3):
  core pivot → `i-want-to-make-rippling-reef-of-b947fb76-d571-4e6f-ae02-ecb464898456.md`;
  25 features in 5 waves + C2 art decisions → `i-want-to-build-pure-riddle-of-fedd8119-a03c-4deb-bb36-161d67c1e21c.md`.
  Still relevant v2: vvs console + UI titles → `lets-create-how-the-cosmic-tiger.md`; Keeper/v2 →
  `i-want-you-to-glimmering-lollipop.md`; no coins → `resilient-pondering-feather.md`; seas & shapes →
  `some-changes-i-want-fluffy-ember.md`; shelf art → `we-will-fix-the-velvety-swan.md`.
  Superseded by v3: Harbour (`harbour-v2.md`) and the Kayak voyage parts of `lets-create-how-the-cosmic-tiger.md`.
- **Memory:** `~/.claude/projects/-Users-macbookpro-Documents-glassbottlesapp/memory/` holds locked
  product decisions ("don't re-ask"). Check it before asking the user a product question.

## 6. Project subagents (`.claude/agents/`)

| Agent | Use for |
|---|---|
| `bella` | frontend: React/Next pages, motion, RTK Query, Tailwind (`apps/web`) |
| `cherry` | UI/UX design decisions, visual specs, motion design |
| `felix` | backend: migrations, RLS, RPCs, edge functions, API routes |
| `shiv` | CI/CD, Vercel, GitHub Actions, env, Supabase CLI |
| `khasi` | code review before merge (security, correctness) |
| `nagoya` | product: priorities, acceptance criteria, edge cases |
| `kitty` | docs: PLAN / AGENTS / CLAUDE / CHANGELOG upkeep |

Some agent prompts predate v2 (mention Framer Motion / WhatsApp); AGENTS.md wins on conflict.
Spawn subagents only when the user asks or the task clearly warrants it.
Design skill: `.claude/skills/impeccable/` (+ `.impeccable/` state) for UI critique and polish.

## 7. Working style the user expects

- Ask product questions with AskUserQuestion, in rounds; record every answer the same session in memory,
  the plan file **and `PLAN.md → Decisions`** (AGENTS.md §1); never re-ask a settled decision.
- Docs live on both lines: the main line (`feat/check-rate-limit` → main) and the v3 line
  (`feat/v3-remove-harbour` and branches stacked on it). A change to the docs on one line is copied to
  the other line's next commit.
- Report outcomes plainly: what was released where, what was not verified, what still needs the user.
- Every release step that touches prod (DB, functions, `main`, `test`, DNS, env) waits for an explicit
  go-ahead for that step.
