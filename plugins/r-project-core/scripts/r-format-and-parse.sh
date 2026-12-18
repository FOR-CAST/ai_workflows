#!/usr/bin/env bash
# PostToolUse(Edit|Write) for R sources: give a deterministic pass/fail on the
# file just touched, so a syntax error surfaces in the same turn rather than at
# the next pipeline run, which may be hours later.
#
#   1. parse check  -- always; a file that doesn't parse is reported to Claude.
#   2. air format   -- only when the project opts in with an air.toml.
#
# Exit 2 => stderr is shown to Claude (PostToolUse cannot block, only inform).
set -uo pipefail
. "$(dirname "$0")/_policy.sh"

payload="$(cat)"
f="$(printf '%s' "$payload" | jq -r '.tool_input.file_path // empty' 2>/dev/null)"
[ -z "$f" ] || [ ! -f "$f" ] && exit 0

case "$f" in
  *.R|*.r) ;;
  *) exit 0 ;;
esac

# Walk up from the file to find the project root (whichever marker comes first).
root="$(cd "$(dirname "$f")" && pwd)"
while [ "$root" != "/" ]; do
  for m in air.toml .git DESCRIPTION; do
    [ -e "$root/$m" ] && break 2
  done
  root="$(dirname "$root")"
done

status=0

# --- 1. parse check ------------------------------------------------------
if command -v Rscript >/dev/null 2>&1; then
  if ! err="$(Rscript --vanilla -e 'q(status = tryCatch({parse(commandArgs(TRUE)[1]); 0L}, error = function(e) {cat(conditionMessage(e), file = stderr()); 1L}))' "$f" 2>&1)"; then
    printf 'R PARSE ERROR in %s\n%s\n' "$f" "$err" >&2
    status=2
  fi
fi

# --- 2. air format (opt-in per project) ----------------------------------
# Skipped where the nearest project policy sets noAirFormat. Also skipped for a
# tracked file that was not air-clean at HEAD: formatting it would bury a small
# edit in a whole-file diff, so Claude is told instead.

# air_allowed: fails when the nearest policy file above the edited file
# (.claude/r-project-policy.json, else .claude/landis-ii-policy.json, at each
# level; in a linked worktree without one, the main checkout's; outside the repo,
# only one you own: policy_for in _policy.sh) sets noAirFormat. The repo root is
# the session's when the file is inside it, so a package under packages/ reads the
# project's file as the session start does.
air_allowed() {
  local d r p
  d="$(cd "$(dirname "$f")" && pwd -P)" || return 0
  r="$(repo_root)"
  path_in "$d" "$r" || r="$(git_root "$d")"
  p="$(policy_for "$d" "$r")" || return 0
  [ "$(jq -r '.noAirFormat // false' "$p" 2>/dev/null)" != "true" ]
}

# was_clean: 0 when the file is untracked, outside git, new since HEAD, or
# air-clean at HEAD. fsmonitor off: this runs without the user's say-so.
was_clean() {
  local d rel
  d="$(dirname "$f")"
  rel="$(git -c core.fsmonitor=false -C "$d" ls-files --full-name -- "$(basename "$f")" 2>/dev/null)"
  [ -z "$rel" ] && return 0
  git -C "$d" cat-file -e "HEAD:$rel" 2>/dev/null || return 0
  [ "$(git -C "$d" show "HEAD:$rel" | cksum)" = \
    "$(git -C "$d" show "HEAD:$rel" | air format --stdin-file-path "$f" 2>/dev/null | cksum)" ]
}

if [ -f "$root/air.toml" ] && command -v air >/dev/null 2>&1 && [ "$status" -eq 0 ] && air_allowed; then
  if ! was_clean; then
    printf 'air left %s unformatted: it was not air-clean at HEAD, so formatting would rewrite the whole file around this edit. Match air style by hand in the lines you changed; reformat the file in its own commit only if asked.\n' "$f" >&2
    status=2
  else
    before="$(cksum < "$f")"
    air format "$f" >/dev/null 2>&1 || true
    after="$(cksum < "$f")"
    if [ "$before" != "$after" ]; then
      printf 'air reformatted %s to match %s/air.toml. Re-read the file before editing it again.\n' "$f" "$root" >&2
      status=2
    fi
  fi
fi

exit "$status"
