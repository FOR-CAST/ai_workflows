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

## A file list is a function that prints one name per line (no namerefs: bash 3.2).
# shellcheck disable=SC2317  # called by name from PAIRS
guards() {
  printf '%s\n' \
    _policy.sh \
    guard-policy.sh \
    guard-host-names.sh \
    guard-staging.sh \
    guard-credentials.sh \
    guard-destructive.sh \
    guard-process-ownership.sh \
    guard-mcp.sh
}

## is_exec <file>: prints 1 or 0 (portable; stat flags differ between GNU and BSD).
is_exec() { if [ -x "$1" ]; then echo 1; else echo 0; fi; }

## One line per pair: <source dir> <dest dir> <name of the file-list function>.
PAIRS=(
  "plugins/r-project-core/scripts plugins/landis-ii-dev/scripts guards"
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
  read -r src dst listfn <<<"$pair"
  for f in $("$listfn"); do
    s="$root/$src/$f"
    d="$root/$dst/$f"
    [ -f "$s" ] || { echo "sync: missing source $src/$f" >&2; exit 2; }
    if [ -f "$d" ] && cmp -s "$s" "$d" && [ "$(is_exec "$s")" = "$(is_exec "$d")" ]; then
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
done

[ "$check" -eq 1 ] && [ "$differ" -eq 1 ] && exit 1
exit 0
