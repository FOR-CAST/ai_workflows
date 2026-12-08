#!/usr/bin/env bash
# Keep shared files in landis-ii-dev byte-identical to their sources:
#  - the guard scripts, copied from r-project-core: each plugin must run on its
#    own, so it carries copies;
#  - portability-scan.sh, embedded in tests-and-ci-first's references/
#    portability-scan.md between the lines "# >>> portability-scan.sh" and
#    "# <<< portability-scan.sh".
#
#   sync-shared-hooks.sh [--check] [--root DIR]
#
# Without --check, copies each listed file (keeping its mode) and rewrites each
# block. With --check, changes nothing, prints each differing file, and exits 1
# if any differ. --root DIR treats DIR as the repo root (default: the git top
# level). Exit 2 if a source, a target or a block's marker lines are missing.
# Nothing is ever deleted.
set -euo pipefail

## A file list is a function that prints one name per line (no namerefs: bash 3.2).
# shellcheck disable=SC2317,SC2329  # called by name from PAIRS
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

## One line per block: <source file> <target file>. The target holds the source,
## byte for byte, between the lines "# >>> <source name>" and "# <<< <source name>".
BLOCKS=(
  "plugins/landis-ii-dev/scripts/portability-scan.sh plugins/landis-ii-dev/skills/tests-and-ci-first/references/portability-scan.md"
)

## marker_line <file> <line>: the number of the one line in <file> that is exactly
## <line>; fails if there is none, or more than one.
marker_line() {
  local n
  n="$(grep -nxF -- "$2" "$1" | cut -d: -f1)" || true
  case "$n" in
    '' | *[!0-9]*) return 1 ;;
  esac
  echo "$n"
}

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

## The block is written to a file before cmp reads it: cmp stops at the first
## difference, and a writer still in a pipe may then report a broken pipe (uutils).
blk="$(mktemp)"
trap 'rm -f "$blk"' EXIT
for block in "${BLOCKS[@]}"; do
  read -r src dst <<<"$block"
  s="$root/$src"
  d="$root/$dst"
  name="${src##*/}"
  [ -f "$s" ] || { echo "sync: missing source $src" >&2; exit 2; }
  [ -z "$(tail -c 1 "$s")" ] || { echo "sync: $src does not end with a newline" >&2; exit 2; }
  [ -f "$d" ] || { echo "sync: missing target $dst" >&2; exit 2; }
  if ! a="$(marker_line "$d" "# >>> $name")" || ! b="$(marker_line "$d" "# <<< $name")" ||
    [ "$a" -ge "$b" ]; then
    echo "sync: $dst needs one '# >>> $name' line, then one '# <<< $name' line" >&2
    exit 2
  fi
  ## the lines strictly between the markers, compared with the source byte for byte
  head -n "$((b - 1))" "$d" | tail -n "+$((a + 1))" >"$blk"
  if cmp -s "$s" "$blk"; then
    continue
  fi
  differ=1
  if [ "$check" -eq 1 ]; then
    echo "$dst"
  else
    new="$(mktemp)"
    { head -n "$a" "$d"; cat "$s"; tail -n "+$b" "$d"; } >"$new"
    cat "$new" >"$d"
    rm -f "$new"
    echo "synced $dst ($name block)"
  fi
done

[ "$check" -eq 1 ] && [ "$differ" -eq 1 ] && exit 1
exit 0
