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
landis_repo "$root" && is_landis=1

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

source_name="$(jq -r '.source // empty' <<<"$payload" 2>/dev/null)"
if hook_once "$payload" "session-shared-${source_name:-none}"; then
  session_shared_lines
  echo
fi

if [ "$is_landis" -eq 1 ]; then
  echo "LANDIS-II repo. Before a fix: search the repo's issues and PRs, open and closed, for it (skill: landis-ii-dev:upstream-pr). Where a fix is already open or merged, build and test it rather than writing a second. Changing code with no test for it: build the test first. No CI: add it as its own PR first (skill: landis-ii-dev:tests-and-ci-first). Finished change: /code-review high and an intent review (skill: landis-ii-dev:change-review). Posting upstream: skills landis-ii-dev:upstream-issue, landis-ii-dev:upstream-pr."
  findings="$(bash "$(dirname "$0")/portability-scan.sh" --max 5 "$root" 2>/dev/null)" || findings=""
  if [ -n "$findings" ]; then
    echo "Below the minimum standard (skill: landis-ii-dev:tests-and-ci-first):"
    printf '%s\n' "$findings"
  fi
else
  echo "A LANDIS-II run that looks wrong: skill landis-ii-dev:defect-analysis before any workaround."
fi
exit 0
