#!/usr/bin/env bash
# Keep the shared guard scripts in landis-ii-dev byte-identical to r-project-core's.
# r-project-core is the source; each plugin must run on its own, so it carries copies.
#
#   sync-shared-hooks.sh [--check] [--root DIR]
#
# Without --check, copies each listed file (keeping its mode). With --check, copies
# nothing, prints each differing file, and exits 1 if any differ. --root DIR treats
# DIR as the repo root (default: the git top level). Nothing is ever deleted.
set -euo pipefail

## Files shared by every pair below.
# shellcheck disable=SC2034  # read through a nameref in the loop below
GUARDS=(
  _policy.sh
  guard-policy.sh
  guard-host-names.sh
  guard-staging.sh
  guard-credentials.sh
  guard-destructive.sh
  guard-process-ownership.sh
  guard-mcp.sh
)

## One line per pair: <source dir> <dest dir> <name of the file-list array>.
PAIRS=(
  "plugins/r-project-core/scripts plugins/landis-ii-dev/scripts GUARDS"
)

check=0
root=""
while [ $# -gt 0 ]; do
  case "$1" in
    --check) check=1 ;;
    --root)
      [ $# -ge 2 ] || { echo "sync: --root needs a directory" >&2; exit 2; }
      root="$2"
      shift
      ;;
    *) echo "usage: sync-shared-hooks.sh [--check] [--root DIR]" >&2; exit 2 ;;
  esac
  shift
done
[ -n "$root" ] || root="$(git rev-parse --show-toplevel)"
[ -d "$root" ] || { echo "sync: no such directory: $root" >&2; exit 2; }

differ=0
for pair in "${PAIRS[@]}"; do
  read -r src dst listname <<<"$pair"
  declare -n list="$listname"
  for f in "${list[@]}"; do
    s="$root/$src/$f"
    d="$root/$dst/$f"
    [ -f "$s" ] || { echo "sync: missing source $src/$f" >&2; exit 2; }
    if [ -f "$d" ] && cmp -s "$s" "$d" && [ "$(stat -c %a "$s")" = "$(stat -c %a "$d")" ]; then
      continue
    fi
    differ=1
    if [ "$check" -eq 1 ]; then
      echo "$dst/$f"
    else
      mkdir -p "$root/$dst"
      cp -p "$s" "$d"
      echo "synced $dst/$f"
    fi
  done
  unset -n list
done

[ "$check" -eq 1 ] && [ "$differ" -eq 1 ] && exit 1
exit 0
