#!/usr/bin/env bash
# PreToolUse(Bash) guard: refuse `git commit` unless PLAN.md has changes in
# that checkout. Rule lives in AGENTS.md → "Docs on every commit".
# ponytail: string match on the command, not a git parser. Catches
# `git commit`, `rtk git commit`, `git -C dir commit`, `cd dir && git commit`.
input=$(cat)
cmd=$(jq -r '.tool_input.command // ""' <<<"$input")
grep -Eq '(^|[^[:alnum:]_-])git( -C [^ ]+)? commit([^[:alnum:]-]|$)' <<<"$cmd" || exit 0

dir=$(jq -r '.cwd // empty' <<<"$input")
c=$(grep -Eo 'git -C [^ ;&|]+' <<<"$cmd" | head -1 | cut -d' ' -f3)
[ -z "$c" ] && c=$(grep -Eo '(^|&& *|; *)cd [^ ;&|]+' <<<"$cmd" | head -1 | sed -E 's/.*cd //')
[ -n "$c" ] && dir="${c/#\~/$HOME}"
top=$(git -C "${dir:-.}" rev-parse --show-toplevel 2>/dev/null) || exit 0

# Branches cut before the docs existed have no PLAN.md: nothing to enforce.
[ -f "$top/PLAN.md" ] || exit 0
[ -n "$(git -C "$top" status --porcelain -- PLAN.md)" ] && exit 0

echo "Blocked: every commit must update PLAN.md (add a Commit log line, refresh Status/Next). Also update AGENTS.md / CLAUDE.md if the commit changes anything they describe. Then stage them and commit again." >&2
exit 2
