#!/usr/bin/env bash
# PreToolUse(Bash|Edit|Write|NotebookEdit): keep names that must stay private out
# of anything published.
#
# Three lists, each OFF unless the project opts in, because only the project knows
# its own names. Each holds ERE fragments, in the project policy file:
#   hostPatterns    machine and network names. Once one lands in a commit message,
#                   a PR body, an issue comment or a committed file, it is public
#                   and permanent, and it says nothing useful anyway -- where a
#                   command ran does not make a result reproducible; the R version,
#                   the lockfile and the toolchain do. Names belong in gitignored
#                   config (a _hosts.R and its shipped .example).
#                   AI_WORKFLOWS_HOST_PATTERNS (space-separated) overrides this list for
#                   one session.
#   An entry in the policy file may contain spaces ("Example Valley"): the lists are
#   kept one entry per line, so an entry is never split into words.
#   forbiddenTerms  names this project must never publish, anywhere: another
#                   client, a reference project.
#   privateTerms    this project's own names: the project, its study area, internal
#                   paths. Fine in this project's repo; asked about only when the
#                   text would reach another repo -- an edit or commit in a package
#                   or fork, or a gh issue, PR or release for another repository.
#
# ASK, never deny: these names are often ordinary words in the domain -- a genus,
# a place, a person -- so a match is a question for a human, not a verdict. A deny
# cannot be approved from the prompt, which would make a legitimate species name
# unwritable.
set -uo pipefail
set -f # the lists hold regex fragments: never expand them as file globs
. "$(dirname "$0")/_policy.sh"

payload="$(cat)"
[ -z "$payload" ] && exit 0
hook_once "$payload" "$(basename "$0")" || exit 0

nl='
'
hosts="$(printf '%s' "${AI_WORKFLOWS_HOST_PATTERNS:-}" | tr -s '[:space:]' '\n')"
[ -z "$hosts" ] && hosts="$(policy_list '.hostPatterns')"
forbidden="$(policy_list '.forbiddenTerms')"
private="$(policy_list '.privateTerms')"
[ -z "$(printf '%s' "$hosts$forbidden$private" | tr -d '[:space:]')" ] && exit 0

# A pattern matches as a whole word, and only letters join a word: a species code
# that starts with a genus used as a machine name passes, while `name2`,
# `name_cores`, `name.domain`, `user@name:` and `name-gpu` all match. Not `\b` or
# `grep -w`: both count digits and underscore as part of the word.
nb='[^[:alpha:]]'
bounded() { printf '(^|%s)(%s)(%s|$)' "$nb" "$1" "$nb"; }
alt_of() {
  local p a="" IFS="$nl"
  for p in $1; do a="${a:+$a|}$p"; done
  printf '%s' "$a"
}

# names_in <text> <list>: which names the text mentions, for the prompt. Each
# pattern is tested on its own because the boundary consumes a character: one pass
# with all of them would miss the second of two names separated by a single space.
names_in() {
  local p IFS="$nl"
  for p in $2; do
    printf '%s\n' "$1" | grep -Eio "$(bounded "$p")" 2>/dev/null | grep -Eio "$p" 2>/dev/null
  done | sort -fu | head -5 | tr '\n' ' '
}

# context_in <text> <list>: the text around each match, so the person approving can
# tell a machine from a species, place or person: up to 3 places, 40 characters
# either side, so a match deep in a long line still shows.
context_in() {
  local a
  a="$(alt_of "$2")"
  [ -z "$a" ] && return 0
  printf '%s\n' "$1" | grep -Eaio ".{0,40}$(bounded "$a").{0,40}" 2>/dev/null | head -3 |
    sed 's/^[[:space:]]*/    > /'
}

## --------------------------------------------------- where the text lands --
proj="$(repo_root)"

# other_repo <dir>: prints "yes" when <dir> lies in a git repo other than the
# project's (a package, a fork, a sibling clone).
other_repo() {
  git -C "$1" rev-parse --git-dir >/dev/null 2>&1 || return 0
  [ "$(git_root "$1")" != "$proj" ] && printf yes
  return 0
}

# lists_for <other>: the lists that apply where the text lands.
lists_for() { printf '%s\n%s\n%s' "$hosts" "$forbidden" "${1:+$private}"; }

# scan <text> <other>: sets fh, ff, fp -- the host, forbidden and private names found.
scan() {
  fh="$(names_in "$1" "$hosts")"
  ff="$(names_in "$1" "$forbidden")"
  fp=""
  [ -n "$2" ] && fp="$(names_in "$1" "$private")"
}

label() {
  local s=""
  [ -n "$fh" ] && s="a machine -- $fh"
  [ -n "$ff" ] && s="${s:+$s; }a forbidden term -- $ff"
  [ -n "$fp" ] && s="${s:+$s; }a private term -- $fp"
  printf '%s' "$s"
}

explain() {
  [ -n "$fh" ] && printf '%s\n\n' "Machine names: say 'the control node' or 'a compute node' instead, and keep real names in gitignored config (_hosts.R, with a _hosts.R.example in the repo). Where a command ran is not evidence of anything; the R version, the lockfile and the toolchain are."
  [ -n "$ff" ] && printf '%s\n\n' "forbiddenTerms lists what this project must never publish, such as another client or a reference project."
  [ -n "$fp" ] && printf '%s\n\n' "privateTerms lists this project's own names -- project, study area, internal paths. They may stay in its own repo, but this text would reach another one."
  return 0
}

why="Names come from $(policy_name) (hostPatterns, forbiddenTerms, privateTerms)."
[ -n "${AI_WORKFLOWS_HOST_PATTERNS:-}" ] &&
  why="Machine names come from AI_WORKFLOWS_HOST_PATTERNS; other names from $(policy_name) (forbiddenTerms, privateTerms)."
approve="Approve only if the word is genuinely something else here -- a species, a place, a person. ${why}"

tool="$(printf '%s' "$payload" | jq -r '.tool_name // empty' 2>/dev/null)"

## ------------------------------------------------------------------ Bash --
if [ "$tool" = "Bash" ]; then
  cmd="$(printf '%s' "$payload" | jq -r '.tool_input.command // empty' 2>/dev/null)"
  [ -z "$cmd" ] && exit 0
  n=" $(printf '%s' "$cmd" | tr '\n' ';' | tr -s '[:space:]' ' ') "

  # The directory a git command acts on: `git -C <dir>`, else a leading
  # `cd <dir> &&`, else the session's cwd, else the project.
  cdir="$(printf '%s' "$payload" | jq -r '.cwd // empty' 2>/dev/null)"
  [ -n "$cdir" ] || cdir="${CLAUDE_PROJECT_DIR:-$PWD}"
  t=""
  re_gc='git[[:space:]]+-C[[:space:]]+([^;&|[:space:]]+)'
  re_cd='^[[:space:]]*cd[[:space:]]+([^;&|[:space:]]+)'
  if [[ $cmd =~ $re_gc ]]; then t="${BASH_REMATCH[1]}"; elif [[ $cmd =~ $re_cd ]]; then t="${BASH_REMATCH[1]}"; fi
  if [ -n "$t" ]; then
    t="${t#[\"\']}"
    t="${t%[\"\']}"
    case "$t" in \~) t="$HOME" ;; \~/*) t="$HOME/${t#\~/}" ;; esac
    case "$t" in /*) cdir="$t" ;; *) cdir="$cdir/$t" ;; esac
  fi

  # git's global options may sit between `git` and its subcommand.
  gopts='( +-[Cc] +[^ ]+)*'

  # 1. Message or body text carried on the command line. Read from the FIRST such
  # flag onward, so an `ssh <node> ...` prefix -- a destination, not a published
  # name -- stays out of the comparison, while every later flag stays in.
  if grep -Eq " (git$gopts +(commit|tag|notes)|gh +(pr|issue|release|gist|repo))$B" <<<"$n"; then
    msg="$(printf '%s' "$n" | awk '{
      i = match($0, /(-m|--message|-F|--file|--body|--body-file|--notes|--notes-file|--title)/)
      if (i > 0) print substr($0, i)
    }')"
    if [ -n "$msg" ]; then
      other="$(other_repo "$cdir")"
      # A gh command names its repository with --repo/-R; compare it with origin.
      re_repo="(--repo[=[:space:]]|[[:space:]]-R[[:space:]])[[:space:]]*[\"']?([[:alnum:]_.-]+/[[:alnum:]_.-]+)"
      if grep -Eq " gh +" <<<"$n" && [[ $cmd =~ $re_repo ]]; then
        slug="$(printf '%s' "${BASH_REMATCH[2]%.git}" | tr '[:upper:]' '[:lower:]')"
        mine="$(git -C "$proj" remote get-url origin 2>/dev/null |
          sed -E 's#^.*github\.com[:/]##; s#\.git$##' | tr '[:upper:]' '[:lower:]')"
        other=""
        [ "$slug" != "$mine" ] && other="yes"
      fi
      scan "$msg" "$other"
      if [ -n "$fh$ff$fp" ]; then
        ask_user "ASK: this message names $(label)

$(context_in "$msg" "$(lists_for "$other")")

Commit messages, PR and issue bodies, release notes and tag messages are
published and permanent.

$(explain)

${approve}"
      fi
    fi
  fi

  # 2. What a commit would actually record. Catches content that arrived by any
  # route, including an editor or a file the model never wrote itself. Gitignored
  # files are absent from the staged diff by construction.
  if grep -Eq " git$gopts +commit$B" <<<"$n" &&
    git -C "$cdir" rev-parse --git-dir >/dev/null 2>&1; then
    root="$(git_root "$cdir")"
    other="$(other_repo "$cdir")"
    lists="$(lists_for "$other")"
    added="$(git -C "$root" diff --cached -U0 2>/dev/null | grep -E '^\+' | grep -v '^+++')"
    scan "$added" "$other"
    if [ -n "$fh$ff$fp" ]; then
      word="$(bounded "$(alt_of "$lists")")"
      files=""
      while IFS= read -r f; do
        [ -z "$f" ] && continue
        fa="$(git -C "$root" diff --cached -U0 -- "$f" 2>/dev/null |
          grep -E '^\+' | grep -v '^+++' | sed 's/^+//')"
        if grep -Eiq "$word" <<<"$fa"; then
          files="${files}  ${f}
$(context_in "$fa" "$lists")
"
        fi
      done < <(git -C "$root" diff --cached --name-only 2>/dev/null | head -200)

      ask_user "ASK: the staged changes name $(label)

In:
${files}
A commit is permanent and public; detect a role by capability rather than by
matching a name.

$(explain)

Unstage or reword those lines, or approve if the word is genuinely something
else here -- a species, a place, a person. ${why}"
    fi
  fi
  exit 0
fi

## ------------------------------------------- Edit | Write | NotebookEdit --
f="$(printf '%s' "$payload" | jq -r '.tool_input.file_path // .tool_input.notebook_path // empty' 2>/dev/null)"
[ -z "$f" ] && exit 0

text="$(printf '%s' "$payload" | jq -r '
  [.tool_input.content?, .tool_input.new_string?, .tool_input.new_source?,
   (.tool_input.edits? // [] | .[].new_string?)]
  | map(select(. != null)) | join("\n")' 2>/dev/null)"
[ -z "$text" ] && exit 0

# A file outside a repository, or one git already ignores, is never published.
d="$(dirname "$f")"
while [ ! -d "$d" ] && [ "$d" != "/" ] && [ -n "$d" ]; do d="$(dirname "$d")"; done
git -C "$d" rev-parse --git-dir >/dev/null 2>&1 || exit 0
## fsmonitor off: check-ignore reads the index, and this runs before the user's prompt
git -c core.fsmonitor=false -C "$d" check-ignore -q -- "$f" 2>/dev/null && exit 0

other="$(other_repo "$d")"
scan "$text" "$other"
[ -z "$fh$ff$fp" ] && exit 0

ask_user "ASK: this writes $(label) into a file git tracks

  ${f}

$(context_in "$text" "$(lists_for "$other")")

Tracked files are published. Have code find its role by capability rather than by
matching a name -- a hostname match is also fragile when a node is renamed or added.

$(explain)

${approve}"
