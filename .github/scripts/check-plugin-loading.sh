#!/usr/bin/env bash
# Install every plugin in this marketplace into a throwaway Claude Code config, then
# fail if any of them reports a load error.
#
# `claude plugin validate --strict` and `--plugin-dir` both miss errors that only
# appear on a real marketplace install. A plugin.json "hooks" entry naming the
# default hooks/hooks.json validates cleanly, then refuses every hook in the plugin.
#
# Usage: check-plugin-loading.sh [marketplace-root]   (needs `claude` on PATH; no login)
set -euo pipefail

root="${1:-$(git rev-parse --show-toplevel)}"
root="$(cd "$root" && pwd)"
mkt_file="$root/.claude-plugin/marketplace.json"
mkt="$(jq -r .name "$mkt_file")"

## Never touch the real config: always a fresh, disposable one.
CLAUDE_CONFIG_DIR="$(mktemp -d)"
export CLAUDE_CONFIG_DIR
trap 'rm -rf "$CLAUDE_CONFIG_DIR"' EXIT

claude plugin marketplace add "$root" >/dev/null

## A dependency in another marketplace resolves only if that marketplace is already
## known: nothing auto-adds it. Without this, r-package-dev reports r-lib as not
## installed and every bundle above it inherits the error.
## `allowCrossMarketplaceDependenciesOn` names marketplaces, not sources, so the
## source belongs here. A new entry there fails this check until it is listed.
## Give full HTTPS URLs: when HTTPS fails, an owner/repo shorthand falls back to SSH,
## which a CI runner has no key for, and the error then names only SSH.
source_for() {
  case "$1" in
    posit-dev-skills) echo "https://github.com/posit-dev/skills.git" ;;
    *) return 1 ;;
  esac
}
while IFS= read -r m; do
  [ -z "$m" ] && continue
  if src="$(source_for "$m")"; then
    ## A clone from GitHub fails now and then: try three times before failing.
    tries=0
    until claude plugin marketplace add "$src" >/dev/null; do
      tries=$((tries + 1))
      [ "$tries" -ge 3 ] && exit 1
      echo "Adding marketplace '$m' failed; retrying in 15 s." >&2
      sleep 15
    done
  else
    echo "No source known for cross-marketplace dependency marketplace '$m'." >&2
    echo "Add it to source_for() in ${0##*/}." >&2
    exit 1
  fi
done <<<"$(jq -r '.allowCrossMarketplaceDependenciesOn // [] | .[]' "$mkt_file")"

expected="$(jq -r '.plugins[].name' "$mkt_file")"
while IFS= read -r p; do
  claude plugin install "$p@$mkt" >/dev/null
done <<<"$expected"

list="$(claude plugin list --json | jq --arg m "@$mkt" '[.[] | select(.id | endswith($m))]')"
printf '%s\n' "$list" | jq -r '.[] | "\(.id)  \(if (.errors // []) == [] then "loaded" else "ERRORS" end)"'

status=0
installed="$(printf '%s\n' "$list" | jq -r '.[].id | sub("@.*$"; "")' | sort)"
if [ "$installed" != "$(printf '%s\n' "$expected" | sort)" ]; then
  echo "Installed plugins differ from the marketplace listing:"
  diff <(printf '%s\n' "$expected" | sort) <(printf '%s\n' "$installed") || true
  status=1
fi

bad="$(printf '%s\n' "$list" | jq -r '.[] | select((.errors // []) != []) | "\(.id): \(.errors | join("; "))"')"
if [ -n "$bad" ]; then
  while IFS= read -r line; do
    if [ "${GITHUB_ACTIONS:-}" = "true" ]; then echo "::error::$line"; else echo "ERROR $line"; fi
  done <<<"$bad"
  status=1
fi
exit "$status"
