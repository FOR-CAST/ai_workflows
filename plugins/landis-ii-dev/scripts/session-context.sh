#!/usr/bin/env bash
# SessionStart: in a LANDIS-II repo, name the development rules and list the repo's
# portability findings; in an R project that runs LANDIS-II, print one pointer line;
# elsewhere print nothing. stdout on SessionStart is added to the model's context.
set -uo pipefail
. "$(dirname "$0")/_policy.sh"

payload="$(cat)"
root="$(repo_root)"

# A LANDIS-II repo tracks a *.csproj that mentions Landis.
is_landis=0
if git -C "$root" rev-parse --git-dir >/dev/null 2>&1; then
  while IFS= read -r -d '' f; do
    case "$f" in
      *.[Cc][Ss][Pp][Rr][Oo][Jj])
        if grep -q 'Landis\.' "$root/$f" 2>/dev/null; then is_landis=1; break; fi ;;
    esac
  done < <(git -C "$root" ls-files -z 2>/dev/null)
fi

# plugin_enabled KEY: the last of the three settings files that sets KEY decides.
plugin_enabled() {
  local f v r=""
  for f in "$HOME/.claude/settings.json" \
    "${CLAUDE_PROJECT_DIR:-$PWD}/.claude/settings.json" \
    "${CLAUDE_PROJECT_DIR:-$PWD}/.claude/settings.local.json"; do
    [ -f "$f" ] || continue
    v="$(jq -r --arg k "$1" 'if (.enabledPlugins | type) == "object" and (.enabledPlugins | has($k)) then (.enabledPlugins[$k] | tostring) else empty end' "$f" 2>/dev/null)" || v=""
    [ -n "$v" ] && r="$v"
  done
  [ "$r" = true ]
}

r_line=0
if [ "$is_landis" -eq 0 ] && command -v jq >/dev/null 2>&1; then
  if plugin_enabled 'r-landis-ii@ai-workflows' || plugin_enabled 'r-bundle-landis@ai-workflows'; then
    r_line=1
  fi
fi

[ "$is_landis" -eq 1 ] || [ "$r_line" -eq 1 ] || exit 0

# Name the project-policy skill by repo kind, not by which copy wins the lock: an R
# project needs r-project-core's, which writes the R keys too.
policy_skill="r-project-core:project-policy"
[ "$is_landis" -eq 1 ] && policy_skill="landis-ii-dev:project-policy"
source_name="$(jq -r '.source // empty' <<<"$payload" 2>/dev/null)"
minute="${HOOK_ONCE_NOW:-$(date -u +%Y%m%d%H%M)}"
if hook_once "$payload" "session-shared-${source_name:-none}-${minute}"; then
  session_shared_lines "$policy_skill"
  echo
fi

if [ "$is_landis" -eq 1 ]; then
  echo "LANDIS-II repo. Before a fix: search the repo's issues and PRs, open and closed, for it (skill: upstream-pr). Changing code with no test for it: build the test first. No CI: add it as its own PR first (skill: tests-and-ci-first). Finished change: /code-review high and an intent review (skill: change-review). Posting upstream: skills upstream-issue, upstream-pr."
  findings="$(bash "$(dirname "$0")/portability-scan.sh" --max 5 "$root" 2>/dev/null)" || findings=""
  if [ -n "$findings" ]; then
    echo "Below the minimum standard (skill: tests-and-ci-first):"
    printf '%s\n' "$findings"
  fi
else
  echo "A LANDIS-II run that looks wrong: skill defect-analysis before any workaround."
fi
exit 0
