#!/usr/bin/env bash
# If this session changed roxygen comments in a package's R/ but man/ and
# NAMESPACE were not regenerated, say so before the turn ends.
#
# Roughly twenty standalone catch-up commits in the corpus exist only to run
# document() after the fact ("redoc", "rebuild documentation", "with prev").
#
# One script, two events:
#   PostToolUse(Edit|Write): when the edit changed a roxygen line in <pkg>/R/*.R,
#     record the file under the session's id, with a checksum of the package's
#     NAMESPACE and man/*.Rd as they are then.
#   Stop: for each recorded file whose roxygen still differs from HEAD, and whose
#     package's NAMESPACE and man/*.Rd still match that checksum (document() has
#     not been run since), exit 2: the stop is blocked and the model is told what
#     to run. Each set of roxygen changes is reported once, so a session that
#     should not run document() (roxygen2 version mismatch), or whose document()
#     changes nothing (@noRd), can say so and stop; a later roxygen edit to one of
#     the files reports them again.
# Only this session's edits count: sessions share worktrees, and another session's
# uncommitted roxygen is not this one's to document. <pkg> is the directory above
# the edited R/, wherever it is (a package nested in a project counts), and must be
# a package, not a project's DESCRIPTION (_package.sh). Edits made through Bash
# (sed, an R script) are not seen.
set -uo pipefail
. "$(dirname "$0")/_package.sh"

command -v jq >/dev/null 2>&1 || exit 0
payload="$(cat)"
[ -z "$payload" ] && exit 0
sid="$(jq -r '.session_id // empty' <<<"$payload" 2>/dev/null)"
# The id becomes a file name: refuse anything that could leave the state directory,
# or, with a dot, be taken for another session's side file.
case "$sid" in '' | */* | *.*) exit 0 ;; esac

# One file per session lists the R files whose roxygen it changed; beside it,
# <id>.m.<n> holds one file's docs checksum from its last roxygen edit, and
# <id>.warned what the last block reported. All are kept in the user's state directory, which
# outlives a logout, as a session can be resumed; a session idle for 30 days is
# deleted. A relative XDG_STATE_HOME is ignored, as the XDG spec
# says; with no usable HOME either, there is nowhere to keep them.
case "${XDG_STATE_HOME:-}" in
  /*) base="$XDG_STATE_HOME" ;;
  *)
    case "${HOME:-}" in
      /*) base="$HOME/.local/state" ;;
      *) exit 0 ;;
    esac
    ;;
esac
base="$base/ai-workflows/doc-sync"
mkdir -p "$base" 2>/dev/null || exit 0
{ [ -d "$base" ] && [ ! -L "$base" ] && [ -O "$base" ]; } || exit 0
chmod 700 "$base" 2>/dev/null || exit 0
record="$base/$sid"
warned="$record.warned"

# A stop rewrites the record while a background subagent, which shares the
# session's id, may be appending to it: both hold this lock. mkdir is atomic. A
# lock left by a killed hook is taken over after a minute; two hooks taking over
# the same stale lock at once can both hold it, and at worst one edit goes
# unrecorded.
locked=0
lock() {
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    mkdir "$record.lock" 2>/dev/null && { locked=1; return 0; }
    # Moved aside first: a rename succeeds for one taker only.
    [ -n "$(find "$record.lock" -maxdepth 0 -mmin +1 2>/dev/null)" ] &&
      mv "$record.lock" "$record.lock.$$" 2>/dev/null && rmdir "$record.lock.$$" 2>/dev/null
    sleep 0.1
  done
  return 1
}
unlock() {
  [ "$locked" -eq 1 ] && rmdir "$record.lock" 2>/dev/null
  locked=0
}
trap unlock EXIT

# Git reads objects only (rev-parse, cat-file), never the working tree or the
# index: those run commands the repository names (clean filters, fsmonitor), and
# this hook runs without the user's say-so. fsmonitor is off besides.
G=(git -c core.fsmonitor=false)

# mark_of <file>: where <file>'s docs checksum is kept
mark_of() {
  printf '%s.m.%s' "$record" "$(printf '%s' "$1" | cksum | cut -d ' ' -f 1)"
}

roxy_line="^[+-][[:space:]]*#'"

record_edit() {
  local f root lines
  f="$(jq -r '.tool_input.file_path // empty' <<<"$payload" 2>/dev/null)"
  case "$f" in */R/*.R | */R/*.r) ;; *) return 0 ;; esac
  case "$f" in /*) ;; *) return 0 ;; esac # Edit and Write take absolute paths
  case "$f" in *$'\n'*) return 0 ;; esac  # one path per line in the record
  [ "$(basename "$(dirname "$f")")" = R ] || return 0
  root="$(dirname "$(dirname "$f")")"
  is_r_package "$root" || return 0

  # Did this edit change a roxygen line? The tool's result lists the changed lines,
  # whole, in structuredPatch. The patch is empty for a new file, so read the
  # Write's content, and empty too when the diff timed out or was too large. With
  # nothing to read, record the file: the stop check reads its diff.
  lines="$(jq -r '.tool_response.structuredPatch[]?.lines[]?' <<<"$payload" 2>/dev/null)"
  [ -z "$lines" ] &&
    lines="$(jq -r '.tool_input.content // empty | split("\n")[] | "+" + .' <<<"$payload" 2>/dev/null)"
  if [ -n "$lines" ]; then
    grep -qE "$roxy_line" <<<"$lines" || return 0
  fi

  # A session whose record has not changed in 30 days is dropped, with the files
  # beside it; one of those left behind by a killed hook goes once it is that old.
  find "$base" -mindepth 1 -maxdepth 1 -type f -mtime +30 2>/dev/null |
    while IFS= read -r r; do
      b="$(basename "$r")"
      case "$b" in
        *.*) [ -e "$base/${b%%.*}" ] || rm -f "$r" ;;
        *) rm -f "$r" "$r".* ;;
      esac
    done
  lock # appends anyway if the lock cannot be had
  grep -qxF -- "$f" "$record" 2>/dev/null || printf '%s\n' "$f" >>"$record"
  touch "$record"
  docs_sum "$root" >"$(mark_of "$f")" 2>/dev/null
  unlock
}

# roxygen_change <root> <R/file.R>: the roxygen lines of the file's change against
# HEAD, marked + or - (a deleted file's as removed lines), or of a file not in
# HEAD, marked +. Empty when its roxygen is unchanged. The file is compared with
# its blob by diff, not git, and carriage returns are dropped from both, as git's
# line-ending conversion is a filter and is not run.
roxygen_change() {
  if "${G[@]}" -C "$1" cat-file -e "HEAD:./$2" 2>/dev/null; then
    diff -U0 <("${G[@]}" -C "$1" cat-file blob "HEAD:./$2" 2>/dev/null | tr -d '\r') \
      <(tr -d '\r' 2>/dev/null <"$1/$2") | grep -E "$roxy_line"
  else
    sed 's/^/+/' "$1/$2" 2>/dev/null | grep -E "$roxy_line"
  fi
}

# docs_sum <root>: a checksum of the package's NAMESPACE and man/*.Rd, names and
# content. Content, not times: the state directory and the package can sit on
# filesystems with different clocks, and a README render writes into man/figures.
docs_sum() {
  (cd "$1" 2>/dev/null && { ls NAMESPACE man/*.Rd; cat NAMESPACE man/*.Rd; } 2>/dev/null | cksum)
}

check_stop() {
  local f root rel change sum keep="" pending="" report="" fresh=0 prev=""
  [ -f "$record" ] || return 0
  command -v diff >/dev/null 2>&1 || return 0
  lock # without it, check but do not rewrite the record
  while IFS= read -r f; do
    root="$(dirname "$(dirname "$f")")"
    rel="R/$(basename "$f")"
    # Not a package at the moment (a NAMESPACE deleted to be regenerated): keep
    # the file, check it at a later stop. Not in a repository: nothing to compare.
    if ! is_r_package "$root"; then
      keep="$keep$f"$'\n'
      continue
    fi
    "${G[@]}" -C "$root" rev-parse --git-dir >/dev/null 2>&1 || continue
    change="$(roxygen_change "$root" "$rel")"
    if [ -z "$change" ]; then
      [ "$locked" -eq 1 ] && rm -f "$(mark_of "$f")"
      continue
    fi
    keep="$keep$f"$'\n'
    # document() has run since this session's last roxygen edit to the file
    [ -f "$(mark_of "$f")" ] && [ "$(cat "$(mark_of "$f")")" != "$(docs_sum "$root")" ] && continue
    pending="$pending$root"$'\t'"$rel"$'\n'
    sum="$(printf '%s\n' "$change" | cksum | tr ' ' '-')"
    report="$report$f"$'\t'"$sum"$'\n'
    grep -qxF -- "$f"$'\t'"$sum" "$warned" 2>/dev/null || fresh=1
  done <"$record"

  # Forget files whose roxygen is committed or reverted: a later edit to one of
  # them is not this session's.
  # <id>.warned keeps only what is still pending, so a state reported, then
  # documented, then returned to is reported again.
  if [ "$locked" -eq 1 ]; then
    if [ -z "$keep" ]; then
      rm -f "$record" "$warned" "$record".m.*
    else
      printf '%s' "$keep" >"$record.$$" && mv -f "$record.$$" "$record"
      if [ -z "$report" ]; then
        rm -f "$warned"
      else
        printf '%s' "$report" >"$warned.$$" && mv -f "$warned.$$" "$warned"
      fi
    fi
  elif [ "$fresh" -eq 1 ]; then
    printf '%s' "$report" >"$warned.$$" && mv -f "$warned.$$" "$warned"
  fi
  unlock
  [ -z "$pending" ] && return 0
  # Reported already, and unchanged since: let the stop through.
  [ "$fresh" -eq 1 ] || return 0

  {
    echo "Roxygen comments this session changed in R/ are not yet in man/ and"
    echo "NAMESPACE, which have not changed since the edit:"
    while IFS=$'\t' read -r root rel; do
      [ "$root" != "$prev" ] && { echo; echo "$root:"; prev="$root"; }
      echo "  $rel"
    done < <(printf '%s' "$pending" | sort -u)
    echo
    echo "In each package directory above, first confirm the installed roxygen2 matches"
    echo "what its DESCRIPTION pins -- a newer roxygen2 rewrites the entire NAMESPACE and"
    echo "buries the real change:"
    echo "  grep -E 'RoxygenNote|Config/roxygen2' DESCRIPTION"
    echo "  Rscript -e 'packageVersion(\"roxygen2\")'"
    echo "then run:"
    echo "  Rscript -e 'devtools::document()'"
    echo "If they disagree, say so rather than committing the churn. These changes are"
    echo "not reported again unless their roxygen changes."
  } >&2
  exit 2
}

case "$(jq -r '.hook_event_name // empty' <<<"$payload" 2>/dev/null)" in
  PostToolUse) record_edit ;;
  Stop) check_stop ;;
esac
exit 0
