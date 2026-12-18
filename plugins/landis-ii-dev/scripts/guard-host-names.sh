#!/usr/bin/env bash
# shellcheck disable=SC2317,SC2329  # check_command, and what it calls, run from walk_commands by name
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
#   forbiddenTerms  other projects' and other clients' names: this project must
#                   never publish them, anywhere.
#   privateTerms    this project's own names: the project, its study area, client,
#                   team, internal paths. Fine in the project's own repos -- its
#                   repo (the one holding the policy file, which a session in a
#                   module inside the project reads too; by any URL its origin
#                   pushes to), every worktree of it, every clone that pushes to
#                   it, and each repo in ownRepos (the packages and modules that
#                   belong to it); asked about only
#                   when the text would reach another repo -- an edit or commit in a
#                   shared package or a fork, or a gh issue, PR or release for
#                   another repository -- or a folder the guard cannot work out.
#   ownRepos (not patterns) names the project's own repos, as "owner/name", or as
#   "name" for that name under any owner, upstream included; compared without
#   regard to case with each URL the repo's origin pushes to (its folder's name
#   without an origin), or for gh with the repository it
#   acts on (--repo, -R, GH_REPO, else the remote gh picks; the repo gh repo create
#   or edit names; the repos/OWNER/NAME of a gh api endpoint). A gist, and a gh api
#   endpoint that names no repo (graphql), is never one.
#
# Only published text is scanned: the messages of git commit, tag, notes and merge
# (--message shortened too), a new tag's name, a commit's or tag's --trailer and
# --author values, and the author or committer set by git -c user.name= (or
# user.email=, author., committer.) or GIT_AUTHOR_NAME= and the like; the messages, titles, notes
# and descriptions of the gh pr, issue, release, gist and repo subcommands that
# write, the comment of a close or reopen, and a gh label's name and description;
# the fields of a gh api call that writes; the files those are read from, and the
# text files a gist or release publishes; for a message read from stdin (a gist
# given no file too), what a < file or a pipe feeds in; the path of each file a
# commit adds or renames, and the name of each file a gist or release publishes,
# without its folders; and what a commit records -- the index (unless it names
# paths without -i), and the text of the paths it names, of every tracked file with
# -a, and of the new files a git add earlier in the command stages (ignored ones too
# with -f). All as they are when the command starts; a $NAME in single quotes as
# written, and $(hostname), $HOSTNAME, $(uname -n) and $(uname -a) as this
# machine's name (its short name for hostname -s and ${HOSTNAME%%.*}; one after a
# backslash as written). Other paths on the command line -- pathspecs, a -C or cd
# folder -- are not published, and a project's own directory usually carries its
# name. A variable the command sets (W=...; cd $W) is followed, in paths and
# messages; a bash -c, eval, watch or flock -c script, and the system() or shell()
# of an Rscript -e or python -c, are walked like the commands around it; a commit
# handed to ssh is read as text. A commit in a folder that cannot
# be worked out is asked about whatever its message: what it records cannot be read.
#
# git runs here with fsmonitor, textconv and external diff turned off, and fetches
# no missing object (_policy.sh); it reads
# the working tree, which runs the clean filters a repo's config sets, only in the
# session's repo, the project's, and their submodules. In any other repo the files a
# commit names are read directly (256 KiB of each, 200 files at most), and -a checks
# only the index. A link is read as the path it points to; a FIFO, device or binary
# file is not read.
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
own="$(policy_list '.ownRepos' | tr '[:upper:]' '[:lower:]')"

# repo_key <dir>: the git directory every worktree of the repo holding <dir> shares,
# as a canonical path. A submodule or a separate clone has its own. A folder that is
# itself a git directory is not a repository here (git_top).
repo_key() {
  local top c
  top="$(git_top "$1")" || return 1
  c="$(git -C "$top" rev-parse --git-common-dir 2>/dev/null)" || return 1
  case "$c" in /*) ;; *) c="$top/$c" ;; esac
  (cd "$c" 2>/dev/null && pwd -P)
}

# url_slug <url>: "owner/name" of a repo's URL or [HOST/]OWNER/NAME, in lower case.
url_slug() {
  printf '%s' "$1" | sed -E 's#/+$##; s#\.git$##; s#^.*[:/]([^/:]+/[^/:]+)$#\1#' |
    tr '[:upper:]' '[:lower:]'
}

# origin_slugs <dir>: "owner/name" of each URL the origin remote pushes to (a
# mirror too), or of the one it fetches from when it has no push URL, one per
# line, in lower case. A fetch URL it does not push to (someone else's repo, with
# pushes going to a fork) is not counted.
origin_slugs() {
  local u
  git -C "$1" remote get-url --push --all origin 2>/dev/null | while IFS= read -r u; do
    url_slug "$u"
    printf '\n'
  done | awk 'NF && !s[$0]++'
}

# remote_slug <dir> <remote>: "owner/name" of a remote's URL, in lower case.
remote_slug() {
  local u
  u="$(git -C "$1" remote get-url "$2" 2>/dev/null)" || return 0
  url_slug "$u"
}

# repo_slug <dir>: "owner/name" of the origin remote of the repo holding <dir>;
# without one, the name of the repo's folder. In lower case.
repo_slug() {
  local u
  u="$(remote_slug "$1" origin)"
  if [ -n "$u" ]; then
    printf '%s' "$u"
  else
    basename "$(git_root "$1")" | tr '[:upper:]' '[:lower:]'
  fi
}

# gh_target <dir>: the repository a gh command run in <dir> without --repo acts on,
# as "owner/name" in lower case: the one `gh repo set-default` chose (recorded as
# remote.<name>.gh-resolved), else the first of the remotes upstream, github and
# origin, the order gh takes when it cannot prompt. Empty without a remote.
gh_target() {
  local k v r
  while read -r k v; do
    case "$v" in
      base)
        r="${k#remote.}"
        remote_slug "$1" "${r%.gh-resolved}"
        return 0
        ;;
      */*)
        printf '%s' "$v" | tr '[:upper:]' '[:lower:]'
        return 0
        ;;
    esac
  done < <(git -C "$1" config --get-regexp '^remote\..*\.gh-resolved$' 2>/dev/null)
  for r in upstream github origin; do
    if git -C "$1" remote get-url "$r" >/dev/null 2>&1; then
      remote_slug "$1" "$r"
      return 0
    fi
  done
}

# is_mine <slug>: the project's own repo: its origin, by any of the URLs it
# pushes to (origin_slugs), or its folder name when it has no origin.
is_mine() {
  [ -n "$1" ] || return 1
  if [ -z "$proj_slugs" ]; then
    [ "$1" = "$mine" ]
  else
    printf '%s\n' "$proj_slugs" | grep -qxF -- "$1"
  fi
}

# own_repo <slug>: the repo is listed in ownRepos, by name or as owner/name.
own_repo() {
  local e IFS="$nl"
  [ -n "$1" ] || return 1
  for e in $own; do
    case "$e" in
      */*) [ "$e" = "$1" ] && return 0 ;;
      *) [ "$e" = "${1##*/}" ] && return 0 ;;
    esac
  done
  return 1
}

# The project's repo: the one holding the policy file (policy_repo). A session
# opened in a repo inside the project -- a module, a package -- reads the project's
# policy from above its own root, and that repo is then one of the project's only
# if ownRepos lists it. With no policy file in a repo, the session's repo.
# proj_key, the URLs its origin pushes to (proj_slugs) and, without an origin, mine
# (its folder's name) identify it.
proj_key="$(repo_key "$proj" || true)"
proj_slugs="$(origin_slugs "$proj")"
mine="$(repo_slug "$proj")"
sess_key="$proj_key"
if pd="$(policy_repo)"; then
  k="$(repo_key "$pd" || true)"
  if [ -n "$k" ] && [ "$k" != "$proj_key" ]; then
    proj_key="$k"
    proj_slugs="$(origin_slugs "$pd")"
    mine="$(repo_slug "$pd")"
  fi
fi

# other_repo <dir>: prints "yes" unless <dir> lies in one of the project's own
# repos: its repo, a worktree of it, a clone that pushes to it (from GitHub or
# from its local checkout), or a repo listed in ownRepos (by a URL its origin pushes to, or its
# folder's name without an origin). So a shared package, a fork, a new repo, and
# a folder that is not there or could not be worked out all count as another.
other_repo() {
  local k o
  if ! k="$(repo_key "$1")"; then
    printf yes
    return 0
  fi
  [ "$k" = "$proj_key" ] && return 0
  local slugs
  slugs="$(origin_slugs "$1")"
  while IFS= read -r o; do
    [ -n "$o" ] || continue
    is_mine "$o" && return 0
    own_repo "$o" && return 0
  done <<<"$slugs"
  # a clone of the project's local checkout, by the paths its origin pushes to
  while IFS= read -r o; do
    o="${o#file://}"
    case "$o" in
      /*) [ -n "$proj_key" ] && [ "$(repo_key "$o")" = "$proj_key" ] && return 0 ;;
    esac
  done < <(git -C "$1" remote get-url --push --all origin 2>/dev/null)
  # without an origin, the name of its folder
  [ -z "$slugs" ] && own_repo "$(repo_slug "$1")" && return 0
  printf yes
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
  [ -n "$ff" ] && printf '%s\n\n' "forbiddenTerms lists the names of other projects and clients, which this project must never publish."
  [ -n "$fp" ] && printf '%s\n\n' "privateTerms lists this project's own names -- project, study area, client, team, internal paths. They are fine in its own repos (the repo holding the policy file, its worktrees, the clones that push to it, and the repos listed in ownRepos), but this text would reach another one, or a folder the guard could not work out."
  return 0
}

why="Names come from $(policy_name) (hostPatterns, forbiddenTerms, privateTerms, ownRepos)."
[ -n "${AI_WORKFLOWS_HOST_PATTERNS:-}" ] &&
  why="Machine names come from AI_WORKFLOWS_HOST_PATTERNS; other names from $(policy_name) (forbiddenTerms, privateTerms, ownRepos)."
approve="Approve only if the word is genuinely something else here -- a species, a place, a person. ${why}"

tool="$(printf '%s' "$payload" | jq -r '.tool_name // empty' 2>/dev/null)"

## ------------------------------------------------------------------ Bash --

# message_parts <files|text> <message>: the files a message is read from, one per
# line -- the argument of -F (-F<file> too), --file, --body-file or --notes-file,
# each file of a $(cat <file>...), $(head ...), $(tail ...) or $(< <file>), also
# after a cd <dir> && in the same $( ), and, as "<file", the file a <
# redirection feeds in; or the message
# with each of those taken out. A flag or a < counts on the command line only (up
# to its first unquoted line break; a heredoc's body follows it), and not inside
# quotes, so a quoted message that mentions one keeps its text. A $(cat <file>)
# (or head, tail) counts only where the shell would run it: not in single quotes, nor in the body
# of a heredoc whose delimiter is quoted.
message_parts() {
  printf '%s' "$2" | awk -v want="$1" '
    { s = s (NR > 1 ? "\n" : "") $0 }
    END {
      sq = "\047"; s = " " s
      word = "(([^[:space:]\"" sq ";&|<>()]|\"[^\"]*\"|" sq "[^" sq "]*" sq ")+)"
      flag = "[[:space:]]((-[a-zA-Z]*F|--fil|--file|--body-file|--notes-file)(=|[[:space:]]+)|-F)" word
      redir = "[[:space:]]<[[:space:]]*" word
      ## $(cat <file>...), $(head -1 <file>), $(tail -n +3 <file>) or $(< <file>),
      ## after a cd <dir> && or ; in the same $( )
      rd = "[[:space:]]*(cat|head|tail)([[:space:]]+-[-a-zA-Z0-9=+]+([[:space:]]+[+]?[0-9]+)?)*[[:space:]]+"
      cdp = "([[:space:]]*cd[[:space:]]+" word "[[:space:]]*(&&|;))?"
      cat = "[$][(]" cdp "(" rd word "([[:space:]]+" word ")*|[[:space:]]*<[[:space:]]*" word ")[[:space:]]*[)]"
      ## Two masks of s, place for place. m: the command line with what is inside
      ## quotes masked, and everything after it. mc: what the shell does not expand
      ## masked -- single-quoted text, and the body of a heredoc with a quoted delimiter.
      n = length(s); m = ""; mc = ""; q = ""; body = 0; hq = 0
      quoted = "<<-?[[:space:]]*[\"\\\\" sq "]"
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (body) { m = m "x"; mc = mc (hq ? "x" : c); continue }
        if (q == sq) {
          if (c == sq) q = ""; else c = "x"
          m = m c; mc = mc c; continue
        }
        if (q != "") {
          if (c == "\\") { m = m "xx"; mc = mc substr(s, i, 2); i++; continue }
          if (c == "\"") { q = ""; m = m c } else m = m "x"
          mc = mc c; continue
        }
        if (c == "\\") { m = m substr(s, i, 2); mc = mc substr(s, i, 2); i++; continue }
        if (c == "\"" || c == sq) q = c
        if (c == "\n") { body = 1; hq = (m ~ quoted); m = m "x"; mc = mc c; continue }
        m = m c; mc = mc c
      }
      while (1) {
        st = 0
        if (match(m, flag)) { st = RSTART; ln = RLENGTH; k = "f" }
        if (match(m, redir) && (!st || RSTART < st)) { st = RSTART; ln = RLENGTH; k = "r" }
        if (match(mc, cat) && (!st || RSTART < st)) { st = RSTART; ln = RLENGTH; k = "c" }
        if (!st) break
        t = substr(s, st, ln)
        if (k == "f") { if (!sub(/^[[:space:]]*-[-a-zA-Z]+(=|[[:space:]]+)/, "", t)) sub(/^[[:space:]]*-F/, "", t) }
        else if (k == "r") { sub(/^[[:space:]]*<[[:space:]]*/, "", t); t = "<" t }
        else {
          ## each file it reads, under the folder a cd before it names
          sub(/^[$][(]/, "", t); sub(/[[:space:]]*[)]$/, "", t); dir = ""
          if (match(t, "^[[:space:]]*cd[[:space:]]+" word)) {
            dir = substr(t, RSTART, RLENGTH); sub(/^[[:space:]]*cd[[:space:]]+/, "", dir)
            t = substr(t, RSTART + RLENGTH); sub(/^[[:space:]]*(&&|;)/, "", t)
          }
          sub("^(" rd "|[[:space:]]*<[[:space:]]*)", "", t)
          while (match(t, word)) {
            f = substr(t, RSTART, RLENGTH); t = substr(t, RSTART + RLENGTH)
            if (dir != "" && f !~ /^[\/~]/) f = dir "/" f
            if (want == "files") print f
          }
          t = ""
        }
        if (want == "files" && t != "") print t
        s = substr(s, 1, st - 1) " " substr(s, st + ln)
        m = substr(m, 1, st - 1) " " substr(m, st + ln)
        mc = substr(mc, 1, st - 1) " " substr(mc, st + ln)
      }
      if (want == "text") printf "%s", substr(s, 2)
    }'
}

# drop_paths [commit]: a message with the local paths on its command line taken
# out: an unquoted word that starts with / or ~, unless it is the value of a
# message flag (-m, --body, --notes ...), and every word after a bare --. With
# commit, every word that is neither an option nor such a value: a commit's other
# words are pathspecs. They are pathspecs, release assets and the like: files on
# this machine, not published text (the path of a file a commit adds is read
# separately). From the first unquoted line break on (a heredoc's body), it is
# kept whole.
drop_paths() {
  awk -v mode="${1:-}" "$AWK_SH"'
    { s = s (NR > 1 ? "\n" : "") $0 }
    END {
      sq = "\047"; n = length(s); i = 1; out = ""; dd = 0; pw = ""
      while (i <= n) {
        c = substr(s, i, 1)
        if (c == "\n") { out = out substr(s, i); break }
        if (c == " " || c == "\t") { out = out c; i++; continue }
        j = i; q = ""
        while (j <= n) {
          d = substr(s, j, 1)
          if (q != sq && d == "$" && substr(s, j + 1, 1) == "(") { j = close_at(s, j); continue }
          if (q != sq && d == "`") { j = tick_at(s, j); continue }
          if (q != "") { if (d == q) q = ""; else if (d == "\\" && q == "\"") j++; j++; continue }
          if (d == "\"" || d == sq) { q = d; j++; continue }
          if (d == "\\") { j += 2; continue }
          if (d == " " || d == "\t" || d == "\n") break
          j++
        }
        w = substr(s, i, j - i); i = j
        if (dd) continue
        if (w == "--") { dd = 1; continue }
        v = (pw ~ /^(-[a-zA-Z]*m|--m(e(s(s(a(ge?)?)?)?)?)?|--fil|--file|-[btndcF]|--body|--title|--notes|--description|--desc|--subject|--comment|--name|--trailer|--author)$/); pw = w
        if (!v && (w ~ /^[\/~]/ || (mode == "commit" && w !~ /^-/))) continue
        out = out w
      }
      printf "%s", out
    }'
}

# has_nul <file>: its first 8 KiB hold a NUL byte, as a binary file's do (od -c
# writes one as \0, and a backslash as \\).
has_nul() {
  head -c 8192 "$1" 2>/dev/null | od -An -c | grep -qF '\0'
}

# file_text <word> <dir>: a line break, then the first 256 KiB of the file a word
# names, when it is a regular file that can be read and holds text (no NUL byte in
# its first 8 KiB); nothing for a path that could not be worked out, or a file not
# there yet.
file_text() {
  local p
  p="$(path_of "$1" "$2")"
  case "$p" in *'$'* | *'`'*) return 0 ;; esac
  if [ -f "$p" ] && [ -r "$p" ]; then
    has_nul "$p" && return 0
    printf '\n'
    head -c 262144 "$p" 2>/dev/null
  fi
  return 0
}

# cat_files <command>: the files a `cat` command reads, one per line.
cat_files() {
  printf '%s' "$1" | awk '
    NR == 1 {
      sq = "\047"
      if (!match($0, /^[[:space:]]*cat[[:space:]]+/)) exit
      s = substr($0, RLENGTH + 1)
      word = "^(([^[:space:]\"" sq ";&|<>()]|\"[^\"]*\"|" sq "[^" sq "]*" sq ")+)"
      while (match(s, word)) {
        w = substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 1)
        if (w !~ /^-/) print w
        sub(/^[[:space:]]+/, "", s)
      }
    }'
}

# unq <word>: the word with its quotes taken out.
unq() {
  local q1="'" t="${1//\"/}"
  printf '%s' "${t//$q1/}"
}

# piped_text <dir>: what the commands piping into this one (in $ups) write, as near
# as can be told: their words other than paths, with variables expanded, a
# heredoc's body, and the text of the files cat or a < redirection reads.
ups=()
piped_text() {
  local s p IFS="$nl"
  for s in ${ups[@]+"${ups[@]}"}; do
    printf '\n'
    expand_vars "$(printf '%s' "$s" | drop_paths)"
    for p in $(cat_files "$s"; message_parts files "$s" | sed -n 's/^<//p'); do
      file_text "$p" "$1"
    done
  done
}

# published <message> <dir> [commit]: the text a message publishes, with the
# variables the command set expanded and its paths left out (drop_paths; a
# commit's pathspecs too). A file it is read from
# counts by its text (file_text). A message read from stdin (- or /dev/stdin) is
# the file a < redirection feeds in, else what the commands piping into it write.
published() {
  local p t r="" sin="" IFS="$nl"
  t="$(expand_vars -m "$(message_parts text "$1")")"
  printf '%s' "$t" | drop_paths "${3:-}"
  for p in $(message_parts files "$1"); do
    case "$p" in
      '<'*) r="${p#<}" ;;
      - | \"-\" | \'-\' | /dev/stdin) sin=1 ;;
      *) file_text "$p" "$2" ;;
    esac
  done
  [ -n "$sin" ] || return 0
  if [ -n "$r" ]; then file_text "$r" "$2"; else piped_text "$2"; fi
}

if [ "$tool" = "Bash" ]; then
  cmd="$(printf '%s' "$payload" | jq -r '.tool_input.command // empty' 2>/dev/null)"
  [ -z "$cmd" ] && exit 0

  # Where a command runs: the session's cwd (else the project), moved by each cd,
  # pushd or popd before it (walk_commands); a git command's own -C, --work-tree
  # or --git-dir wins.
  # git, with fsmonitor off: an index read runs a repository's fsmonitor command,
  # and this runs before the user's prompt
  G=(git -c core.fsmonitor=false)
  cwd0="$(printf '%s' "$payload" | jq -r '.cwd // empty' 2>/dev/null)"
  [ -n "$cwd0" ] || cwd0="${CLAUDE_PROJECT_DIR:-$PWD}"

  # a word: unquoted and quoted runs and $( ), in any mix
  word="$WK_WORD"
  # git's global options, which may sit between `git` and its subcommand
  gopt="(-[Cc] +$word|--(git-dir|work-tree|namespace|config-env|super-prefix)(=| +)$word|--[a-z][a-z-]*(=$word)?|-[pP])"
  re_pub="[ (\"'/\`\\\\](git( +$gopt)* +(commit|tag|notes|merge|add|stage)|gh( +((-R|--repo)(=| +)|-R)$word)* +(pr|issue|release|gist|repo|api|label))([^[:alnum:]_]|$)"

  # var_of <name>: the value the command last gave a variable.
  var_of() { printf '%s' "$vars" | sed -n "s/^$1=//p" | tail -n 1; }

  # redirect <word>: 0 for a redirection; it also prints "next" when the operator
  # stands alone, so the next word is its target.
  redirect() {
    case "$1" in
      [0-9]*'>'* | '>'* | '<'* | '&>'*) ;;
      *) return 1 ;;
    esac
    case "$1" in *[\<\>] | *'>&') printf next ;; esac
    return 0
  }

  # gh_repo <command> <dir>: "owner/name" of the repository a gh command acts on:
  # its --repo or -R, else GH_REPO (before the command, set earlier in it, or in the
  # environment), else the one gh picks from the folder's remotes. Words, not text:
  # a --repo inside a quoted message does not count.
  gh_repo() {
    local w nx="" fr="" er=""
    while IFS= read -r w; do
      if [ -n "$nx" ]; then
        fr="$w"
        nx=""
        continue
      fi
      case "$w" in
        --repo | -R) nx=1 ;;
        -R?*) fr="${w#-R}" ;;
        --repo=*) fr="${w#--repo=}" ;;
        GH_REPO=*) er="${w#GH_REPO=}" ;;
      esac
    done < <(words_of "$1")
    fr="$(unq "${fr:-$er}")"
    [ -n "$fr" ] || fr="$(var_of GH_REPO)"
    [ -n "$fr" ] || fr="${GH_REPO:-}"
    if [ -n "$fr" ]; then url_slug "$fr"; else gh_target "$2"; fi
  }

  # gh_repo_arg <rest>: for `gh repo create` or `gh repo edit` (the first word of
  # <rest>), the repository named by its first word that is neither an option nor
  # an option's value.
  gh_repo_arg() {
    local w sub="" skip=""
    while IFS= read -r w; do
      if [ -z "$sub" ]; then
        sub="$w"
        continue
      fi
      if [ -n "$skip" ]; then
        skip=""
        continue
      fi
      case "$sub:$w" in
        edit:--template) ;;
        *:-d | *:--description | *:-h | *:--homepage | *:-t | *:--team | *:-p | *:--template | \
          *:-g | *:--gitignore | *:-l | *:--license | *:-s | *:--source | *:-r | *:--remote | \
          *:--default-branch | *:--add-topic | *:--remove-topic | *:--visibility) skip=1 ;;
        *:-*) ;;
        *)
          unq "$w"
          return 0
          ;;
      esac
    done < <(words_of "$1")
  }

  # gist_files <rest>: the local files a `gh gist create` or `gh gist edit` (the
  # first word of <rest>) publishes, as --body-file options: create's arguments
  # (- for stdin), edit's --add files.
  # gist_file <word>: a file a gist or release publishes: its text, and its name
  # (not its folders) as a --title.
  gist_file() {
    local u
    u="$(unq "$1")"
    printf ' --title "%s" --body-file "%s"' "$(printf '%s' "${u##*/}" | tr -d '"')" "$u"
  }
  gist_files() {
    local w sub="" skip="" nf=""
    while IFS= read -r w; do
      if [ -z "$sub" ]; then
        sub="$w"
        continue
      fi
      if [ -n "$skip" ]; then
        case "$skip" in
          add) gist_file "$w" ;;
          name) printf ' --title "%s"' "$(unq "$w" | tr -d '"')" ;;
        esac
        skip=""
        continue
      fi
      case "$sub:$w" in
        *:-f | *:--filename) skip=name ;;
        *:-d | *:--desc) skip=1 ;;
        edit:-a | edit:--add) skip=add ;;
        edit:--add=*) gist_file "${w#--add=}" ;;
        create:-) printf ' --body-file -' && nf=1 ;;
        *:-*) ;;
        create:*) gist_file "$w" && nf=1 ;;
      esac
    done < <(words_of "$1")
    # given no file, gh gist create reads stdin
    if [ "$sub" = create ] && [ -z "$nf" ]; then printf ' --body-file -'; fi
  }

  # release_files <rest>: for gh release create and upload, a --body-file for each
  # asset, the paths after the tag, and a --title for an asset's #label.
  release_files() {
    local w u sub="" tag="" skip=""
    while IFS= read -r w; do
      if [ -z "$sub" ]; then
        sub="$w"
        case "$sub" in create | upload) ;; *) return 0 ;; esac
        continue
      fi
      if [ -n "$skip" ]; then
        skip=""
        continue
      fi
      case "$w" in
        -n | --notes | -F | --notes-file | -t | --title | --target | --discussion-category | \
          --notes-start-tag | -R | --repo)
          skip=1
          continue
          ;;
        -*) continue ;;
      esac
      if [ -z "$tag" ]; then
        tag="$w"
        continue
      fi
      u="$(unq "$w")"
      case "$u" in *'#'*) printf ' --title "%s"' "$(printf '%s' "${u#*#}" | tr -d '"')" ;; esac
      gist_file "${u%%#*}"
    done < <(words_of "$1")
  }

  # gh_api <rest> <command>: for `gh api`, sets msg to what its fields publish --
  # each -f, -F or --raw-field value as text, an @file and an --input file as a
  # --body-file -- and api_repo to the repository its endpoint names: "owner/name",
  # "{}" for the current one, or "" for none. A GET, and a graphql query on the
  # command line that is not a mutation, publish nothing: msg is left empty.
  api_take() {
    local u v
    u="$(unq "$2")"
    case "$1" in
      X) meth="$(printf '%s' "$u" | tr '[:lower:]' '[:upper:]')" ;;
      f) vals="$vals$nl${u#*=}" ;;
      F)
        v="${u#*=}"
        case "$v" in @*) files="$files --body-file \"${v#@}\"" ;; *) vals="$vals$nl$v" ;; esac
        ;;
      i) files="$files --body-file \"$u\"" ;;
      r) files="$files < \"$u\"" ;;
    esac
  }
  gh_api() {
    local w nx="" ep="" meth="" files="" vals="" t o r
    msg=""
    api_repo=""
    while IFS= read -r w; do
      if [ -n "$nx" ]; then
        api_take "$nx" "$w"
        nx=""
        continue
      fi
      case "$w" in
        -X | --method) nx=X ;;
        --method=*) api_take X "${w#*=}" ;;
        -f | --raw-field) nx=f ;;
        --raw-field=*) api_take f "${w#*=}" ;;
        -F | --field) nx=F ;;
        --field=*) api_take F "${w#*=}" ;;
        --input) nx=i ;;
        --input=*) api_take i "${w#*=}" ;;
        -H | --header | -q | --jq | -t | --template | --hostname | --cache | -p | --preview) nx=s ;;
        '<<'*) ;;
        '<') nx=r ;;
        '<'*) api_take r "${w#<}" ;;
        -*) ;;
        *) [ -n "$ep" ] || ep="$(unq "$w")" ;;
      esac
    done < <(words_of "$1")
    case "$meth" in GET | HEAD) return 0 ;; esac
    ep="${ep#/}"
    case "$ep" in
      graphql)
        # a query read from a file could be a mutation: scanned
        [ -z "$files" ] && ! printf '%s' "$vals" | grep -Eq '(^|[^[:alnum:]_])mutation([^[:alnum:]_]|$)' && return 0
        ;;
      repos/*/*)
        t="${ep#repos/}"
        o="${t%%/*}"
        t="${t#*/}"
        r="${t%%/*}"
        r="${r%%\?*}"
        case "$o$r" in *'{'*) api_repo="{}" ;; *) api_repo="$o/$r" ;; esac
        ;;
    esac
    msg="$files$vals"
    # a heredoc feeding the stdin it reads
    case "$files" in *'"-"'*) case "$2" in *"$nl"*) msg="$msg$nl${2#*"$nl"}" ;; esac ;; esac
    return 0
  }

  # commit_paths <rest> <dir>: for a git commit (its words as written, without
  # redirections: words_of -r), sets all to 1 for -a or --all,
  # cpaths to the paths it names, as absolute paths with their folders resolved, and
  # only to 1 when it names paths without -i or --include: it then records those
  # paths alone, and leaves the rest of the index staged.
  commit_paths() {
    local w c skip="" dd="" inc=""
    all=""
    only=""
    cpaths=()
    while IFS= read -r w; do
      if [ -n "$skip" ]; then
        skip=""
        continue
      fi
      if [ -n "$dd" ]; then
        cpaths+=("$(canon "$(path_of "$w" "$2")")")
        continue
      fi
      if c="$(redirect "$w")"; then
        [ -n "$c" ] && skip=1
        continue
      fi
      case "$w" in
        --) dd=1 ;;
        --all) all=1 ;;
        --include) inc=1 ;;
        --message | --file | --author | --date | --template | --reuse-message | --reedit-message | \
          --fixup | --squash | --cleanup | --trailer | --pathspec-from-file) skip=1 ;;
        # --message and --file shortened as git takes them (--mess, --fil)
        --*) [[ $w =~ ^--(m(e(s(s(a(ge?)?)?)?)?)?|fil)$ ]] && skip=1 ;;
        -?*)
          # short options run together: -a among them; the first that takes a value
          # (m F C c t) takes the rest of the word, or the next word; -u and -S
          # take only the rest of the word
          c="${w#-}"
          while [ -n "$c" ]; do
            case "${c:0:1}" in
              a) all=1 ;;
              i) inc=1 ;;
              m | F | C | c | t)
                [ "${#c}" -eq 1 ] && skip=1
                break
                ;;
              u | S) break ;;
            esac
            c="${c:1}"
          done
          ;;
        *) cpaths+=("$(canon "$(path_of "$w" "$2")")") ;;
      esac
    done < <(words_of -r "$1")
    [ "${#cpaths[@]}" -gt 0 ] && [ -z "$inc" ] && only=1
    return 0
  }

  # add_paths <rest> <dir>: adds to addp the paths a git add stages, as absolute
  # paths with their folders resolved; the root of the repo at <dir> for -A or -u
  # with no path, which act on the whole tree. Sets addf to 1 for -f or --force,
  # which stages ignored files too.
  addp=()
  addf=""
  add_paths() {
    local w c skip="" dd="" any="" n=0
    while IFS= read -r w; do
      if [ -n "$skip" ]; then
        skip=""
        continue
      fi
      if [ -z "$dd" ]; then
        if c="$(redirect "$w")"; then
          [ -n "$c" ] && skip=1
          continue
        fi
        case "$w" in
          --)
            dd=1
            continue
            ;;
          -A | --all | -u | --update) any=1 ;;
          -f | --force) addf=1 ;;
          --*) ;;
          -*)
            # a group of short options, in any order: -fA, -Av, -fv
            case "$w" in *[Au]*) any=1 ;; esac
            case "$w" in *f*) addf=1 ;; esac
            ;;
        esac
        case "$w" in -*) continue ;; esac
      fi
      addp+=("$(canon "$(path_of "$w" "$2")")")
      n=$((n + 1))
    done < <(words_of -r "$1")
    [ "$n" -eq 0 ] && [ -n "$any" ] && addp+=("$(canon "$(git_root "$2")")")
    return 0
  }

  # check_command: for each command of the line (walk_commands), one that
  # publishes: git commit, tag, notes, merge or add, or a gh command.
  check_command() {
    # a quoted "git" or 'git' that starts the command runs git (lead_git)
    local s0="$seg" o0="$one"
    local seg="$s0" one="$o0"
    case "$s0" in
      *[\"\']git[\"\']* | *[\"\']gh[\"\']*)
        seg="$(lead_git "$s0")"
        one="$(lead_git "$o0")"
        ;;
    esac
    [[ $one =~ $re_pub ]] || return 0
    # The command: its kind (the git subcommand, or gh), git's global options or
    # gh's command group, the words after the subcommand, and its message: from
    # the first message flag after the subcommand, so what comes before it -- an
    # `ssh -t <node>` prefix, a destination and not a published name -- stays out,
    # while every later flag stays in. Fields separated by \036.
    out="$(printf '%s' "$seg" | awk '
      { s = s (NR > 1 ? "\n" : "") $0 }
      END {
        sq = "\047"; w = "(([^[:space:]\"" sq "]|\"[^\"]*\"|" sq "[^" sq "]*" sq "|[$][(][^()]*[)])+)"
        go = "(-[Cc][[:space:]]+" w "|--(git-dir|work-tree|namespace|config-env|super-prefix)(=|[[:space:]]+)" w "|--[a-z][a-z-]*(=" w ")?|-[pP])"
        pub = "[[:space:](\"" sq "/`\\\\](git([[:space:]]+" go ")*[[:space:]]+(commit|tag|notes|merge|add|stage)|gh([[:space:]]+((-R|--repo)(=|[[:space:]]+)|-R)" w ")*[[:space:]]+(pr|issue|release|gist|repo|api|label))"
        t = " " s
        if (!match(t, pub)) exit
        if (substr(t, RSTART + RLENGTH, 1) ~ /[[:alnum:]_]/) exit
        hit = substr(t, RSTART + 1, RLENGTH - 1); rest = substr(t, RSTART + RLENGTH)
        ## inside double quotes (ssh node "cd x && git commit -m \"...\""), or
        ## handed to ssh (ssh node git commit -m \"...\", also after a prefix such
        ## as timeout 60), its quotes are escaped: read them as the shell that runs
        ## it will
        qq = ""
        for (p = 1; p <= RSTART; p++) {
          d = substr(t, p, 1)
          if (qq == sq) { if (d == sq) qq = ""; continue }
          if (d == "\\") { p++; continue }
          if (qq == "\"") { if (d == "\"") qq = ""; continue }
          if (d == sq || d == "\"") qq = d
        }
        if (qq == "\"" || substr(t, 1, RSTART) ~ /(^|[[:space:]\/])ssh[[:space:]]/) { gsub(/\\"/, "\"", rest); gsub(/\\\\/, "\\", rest) }
        last = hit; sub(/.*[[:space:]]/, "", last)
        if (substr(hit, 1, 3) == "git") {
          kind = last; if (kind == "stage") kind = "add"
          g = substr(hit, 4); sub(/[[:space:]]+[a-z]+$/, "", g); gsub(/[[:space:]]+/, " ", g)
          ## --message and --file as git takes them, shortened too (--mess)
          fl = "[[:space:]](-[a-zA-Z]*[mF]|--(m(e(s(s(a(ge?)?)?)?)?)?|fil|file)([=[:space:]]|$))"
        } else {
          # gh: only the subcommands that write take message flags; list, view
          # and checkout use -d, -b and -t for other things. The subcommand is
          # the first word that is neither an option nor the value of -R.
          kind = "gh"; g = last; sc = ""; nw = split(rest, ws, /[[:space:]]+/)
          for (j = 1; j <= nw; j++) {
            if (ws[j] == "") continue
            if (ws[j] == "-R" || ws[j] == "--repo") { j++; continue }
            if (ws[j] ~ /^-/) continue
            sc = ws[j]; break
          }
          fl = ""
          if (sc ~ /^(create|edit|comment|review|merge)$/)
            fl = "[[:space:]](-[a-zA-Z]*F|--body-file|--notes-file|-b|--body|-t|--title|-n|--notes|--subject|-d|--description|--desc)"
          if (sc ~ /^(close|reopen)$/) fl = "[[:space:]](-c|--comment)"
        }
        i = (fl != "") ? match(" " rest, fl) : 0
        # the name of a label is published too: all of it, from its subcommand on
        if (kind == "gh" && g == "label") i = (sc ~ /^(create|edit)$/) ? 1 : 0
        m = (i > 0) ? substr(rest, i) : ""
        # a trailer or author is recorded wherever it sits, so one that comes
        # before the message flag (or with none) is added to the front
        ## the name of a new tag (the words before the message, other than options) is
        ## published too; not one that is listed, deleted or verified
        if (kind == "tag") {
          nw = split((i > 0) ? substr(rest, 1, i - 1) : rest, tw, /[[:space:]]+/); tn = ""; sk = 0
          for (j = 1; j <= nw; j++) {
            if (tw[j] == "") continue
            if (sk) { sk = 0; continue }
            if (tw[j] ~ /^(-[a-zA-Z]*[dlvn][a-zA-Z0-9]*|--(delete|list|verify|contains|no-contains|points-at|merged|no-merged|sort|format|column))([=].*)?$/) { tn = ""; break }
            if (tw[j] ~ /^(-u|--local-user|--cleanup)$/) { sk = 1; continue }
            if (tw[j] ~ /^-/) continue
            tn = tn " " tw[j]
          }
          if (tn != "") m = substr(tn, 2) (m != "" ? " " m : "")
        }
        if (kind ~ /^(commit|tag)$/) {
          p = " " ((i > 0) ? substr(rest, 1, i - 1) : rest); ta = ""
          tr = "[[:space:]]--(trailer|author)(=|[[:space:]]+)" w
          while (match(p, tr)) { ta = ta " " substr(p, RSTART + 1, RLENGTH - 1); p = substr(p, RSTART + RLENGTH) }
          if (ta != "") m = substr(ta, 2) (m != "" ? " " m : "")
        }
        printf "%s\036%s\036%s\036:%s", kind, g, rest, m
      }')"
    kind="${out%%$'\036'*}"
    out="${out#*$'\036'}"
    g="${out%%$'\036'*}"
    out="${out#*$'\036'}"
    rest="${out%%$'\036'*}"
    msg="${out#*$'\036'}"
    msg="${msg#:}"
    # the author and committer a commit or tag records, from git -c user.name= or
    # user.email= (author. and committer. too, in any case, quoted or not), or GIT_AUTHOR_NAME= and the like,
    # on the command or set earlier in it: read as an --author value
    case "$kind" in
      commit | tag | merge | notes)
        while IFS= read -r t; do
          [ -n "$t" ] && msg="--author $t $msg"
        done < <(printf '%s' "$seg" |
          grep -Eio -e "-c +(user|author|committer)\.(name|email)=$GIT_W|-c +\"(user|author|committer)\.(name|email)=[^\"]*|-c +'(user|author|committer)\.(name|email)=[^']*|GIT_(AUTHOR|COMMITTER)_(NAME|EMAIL)=$GIT_W" |
          sed -E 's/^(-c +)?[^=]+=//')
        for t in GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL; do
          v="$(var_of "$t")"
          v="${v//\'/}"
          [ -n "$v" ] && msg="--author '$v' $msg"
        done
        ;;
    esac
    sdir="$cdir"
    [ -n "$kind" ] && [ "$kind" != gh ] && sdir="$(git_dir_of "$g" "$cdir")"
    [ "$kind" = add ] && add_paths "$rest" "$sdir"

    # 1. The message, and where it lands. A gh command acts on the repository
    # gh_repo finds, or the one it names itself: gh repo create and edit by their
    # argument, gh api by its endpoint. A gist is none of the project's repos.
    if [ "$kind" = gh ]; then
      case "$g" in
        api) gh_api "$rest" "$seg" ;;
        gist | release)
          if [ "$g" = gist ]; then t="$(gist_files "$rest")"; else t="$(release_files "$rest")"; fi
          case "$msg" in
            *"$nl"*) msg="${msg%%"$nl"*}$t$nl${msg#*"$nl"}" ;;
            *) msg="$msg$t" ;;
          esac
          ;;
      esac
    fi
    if [ -n "$kind" ] && [ "$kind" != add ] && [ -n "$msg" ]; then
      text="$(published "$msg" "$sdir" "$([ "$kind" = commit ] && printf commit)")"
      other="$(other_repo "$sdir")"
      if [ "$kind" = gh ]; then
        slug=""
        case "$g" in
          gist) other="yes" ;;
          api)
            case "$api_repo" in
              '') other="yes" ;;
              '{}') slug="$(gh_repo "$seg" "$sdir")" ;;
              *) slug="$(url_slug "$api_repo")" ;;
            esac
            ;;
          repo)
            t="$(words_of "$rest" | head -n 1)"
            case "$t" in
              create | edit)
                slug="$(gh_repo_arg "$rest")"
                if [ -n "$slug" ]; then
                  slug="$(url_slug "$slug")"
                elif [ "$t" = create ]; then
                  other="yes"
                else
                  slug="$(gh_repo "$seg" "$sdir")"
                fi
                ;;
              *) slug="$(gh_repo "$seg" "$sdir")" ;;
            esac
            ;;
          *) slug="$(gh_repo "$seg" "$sdir")" ;;
        esac
        if [ -n "$slug" ]; then
          other=""
          ! is_mine "$slug" && ! own_repo "$slug" && other="yes"
        fi
      fi
      scan "$text" "$other"
      if [ -n "$fh$ff$fp" ]; then
        ask_user "ASK: this message names $(label)

$(context_in "$text" "$(lists_for "$other")")

Commit messages, PR and issue bodies, release notes and tag messages are
published and permanent.

$(explain)

${approve}"
      fi
    fi

    # 2. What a commit would actually record: the index (unless it names paths
    # without -i), the working-tree text of the paths it names (or, with -a, of
    # every tracked file), and the new files a git add earlier in the command
    # stages (with named paths, those among them). Catches content that
    # arrived by any route, including an editor or a file the model never wrote
    # itself. Gitignored files are left out by construction. Only for a commit the
    # shell would run (git_calls), not one quoted text mentions (git log --grep
    # "git commit"); a commit in a bash -c script is reached when walk_commands
    # walks the script. A commit in a folder that cannot be worked out (a
    # variable set nowhere, a $( ) not expanded) cannot be checked, so it is
    # asked about.
    runs=""
    [ "$kind" = commit ] && runs="$(git_calls "$seg")"
    if [ -n "$runs" ] && ! git -C "$sdir" rev-parse --git-dir >/dev/null 2>&1; then
      ask_user "ASK: this commit runs in a folder the guard cannot work out:
  ${sdir}
so it cannot check what the commit records for the names this project keeps out
of published text.

Approve if you know which repo this is and what it records. ${why}"
    fi
    if [ -n "$runs" ] && git -C "$sdir" rev-parse --git-dir >/dev/null 2>&1; then
      root="$(git_root "$sdir")"
      other="$(other_repo "$sdir")"
      lists="$(lists_for "$other")"
      commit_paths "$rest" "$sdir"
      newp=()
      for p in ${addp[@]+"${addp[@]}"}; do
        path_in "$p" "$root" && newp+=("$p")
      done
      if [ "${#newp[@]}" -gt 0 ]; then
        if [ -n "$only" ]; then newp=("${cpaths[@]}"); else cpaths+=("${newp[@]}"); fi
      fi
      # untracked: the new files a git add in the command stages; with -f, the
      # ignored ones too
      untracked() {
        [ "${#newp[@]}" -gt 0 ] || return 0
        "${G[@]}" -C "$root" ls-files -z --others --exclude-standard --full-name -- "${newp[@]}" 2>/dev/null
        [ -n "$addf" ] && "${G[@]}" -C "$root" ls-files -z --others --ignored --exclude-standard --full-name -- "${newp[@]}" 2>/dev/null
        return 0
      }
      # Git runs a repository's clean filters on a working-tree diff, before the
      # user's prompt, so the working tree goes through git only in the session's
      # repo, the project's, and their submodules; in any
      # other repo the files a commit names are read directly (256 KiB of each, 200
      # files at most), and -a checks only the index. fsmonitor and textconv are off
      # throughout.
      k="$(repo_key "$root" || true)"
      trusted=""
      for t in "$sess_key" "$proj_key"; do
        [ -n "$t" ] && { [ "$k" = "$t" ] || module_of "$k" "$t"; } && trusted=1
      done
      # base: HEAD, or on a branch with no commit yet the empty tree
      base=HEAD
      git -C "$root" rev-parse --verify -q HEAD >/dev/null 2>&1 ||
        base="$(git -C "$root" hash-object -t tree /dev/null 2>/dev/null)"
      gd=("${G[@]}" -C "$root" diff --no-color --no-ext-diff --no-textconv -U0)
      # raw: what the commit would record, each file's lines after a line holding
      # \001 and its path: the lines each diff adds; the text of the files it names,
      # outside the trusted repos, and of each new file (200 at most each); and the
      # name of each file it adds, which is published too. One git call per source,
      # however many files.
      raw="$({
          [ -z "$only" ] && "${gd[@]}" --cached
          if [ -n "$trusted" ]; then
            [ -n "$all" ] && "${gd[@]}" "$base"
            [ "${#cpaths[@]}" -gt 0 ] && "${gd[@]}" "$base" -- "${cpaths[@]}"
          fi
        } 2>/dev/null | awk '
          /^diff --git / { hdr = 1; next }
          hdr && /^[+][+][+] / { f = substr($0, 5); sub(/^b\//, "", f); print "\001" f; next }
          /^@@/ { hdr = 0; next }
          hdr { next }
          /^[+]/ { print substr($0, 2) }'
        n=0
        while IFS= read -r -d '' f; do
          n=$((n + 1))
          [ "$n" -gt 200 ] && break
          printf '\001%s\n' "$f"
          # a link is recorded as the path it points to; a FIFO, device or binary
          # file is not read
          if [ -L "$root/$f" ]; then
            readlink "$root/$f"
          elif [ -f "$root/$f" ] && ! has_nul "$root/$f"; then
            head -c 262144 "$root/$f" 2>/dev/null
          fi
          printf '\n'
        done < <(
          [ -z "$trusted" ] && [ "${#cpaths[@]}" -gt 0 ] &&
            "${G[@]}" -C "$root" ls-files -z --full-name -- "${cpaths[@]}" 2>/dev/null
          untracked
        )
        {
          if [ -n "$only" ]; then
            "${G[@]}" -C "$root" diff --cached --name-only --diff-filter=AR -z -- "${cpaths[@]}"
          else
            "${G[@]}" -C "$root" diff --cached --name-only --diff-filter=AR -z
          fi
          untracked
        } 2>/dev/null | tr '\0' '\n' | awk 'NF { print "\001" $0; print $0 }'
      )"
      added="$(printf '%s\n' "$raw" | awk 'substr($0, 1, 1) != "\001"')"
      scan "$added" "$other"
      if [ -n "$fh$ff$fp" ]; then
        # each file with a match, and up to 3 places in it, 40 characters either
        # side, in one pass; the pattern goes in through the environment, which
        # leaves its backslashes as they are
        files="$(printf '%s\n' "$raw" | AIWF_RE="$(bounded "$(alt_of "$lists")")" awk '
          BEGIN { re = tolower(ENVIRON["AIWF_RE"]) }
          substr($0, 1, 1) == "\001" { f = substr($0, 2); next }
          {
            if (!match(tolower($0), re)) next
            if (!(f in cnt)) { if (nf >= 200) next; cnt[f] = 0; order[++nf] = f }
            if (cnt[f] >= 3) next
            st = RSTART - 40; if (st < 1) st = 1
            c = substr($0, st, RSTART - st + RLENGTH + 40); sub(/^[[:space:]]+/, "", c)
            if ((f SUBSEP c) in got) next
            got[f, c] = 1; ctx[f, ++cnt[f]] = c
          }
          END {
            for (k = 1; k <= nf; k++) {
              f = order[k]; print "  " f
              for (j = 1; j <= cnt[f]; j++) print "    > " ctx[f, j]
            }
          }')"
        # a pattern awk reads differently from grep: the text, without its files
        [ -n "$files" ] || files="$(context_in "$added" "$lists")"
        files="$files
"

        ask_user "ASK: the changes this commit would record name $(label)

In:
${files}
A commit is permanent and public; detect a role by capability rather than by
matching a name.

$(explain)

Unstage or reword those lines, or approve if the word is genuinely something
else here -- a species, a place, a person. ${why}"
      fi
    fi
  }

  walk_commands "$cmd" "$cwd0" check_command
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
