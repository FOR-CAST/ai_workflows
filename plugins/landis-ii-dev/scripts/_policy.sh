#!/usr/bin/env bash
# Shared helper: locate and read the per-project policy file.
#
# These guardrails ship the MECHANISM; each repo declares its own POLICY, because
# projects deliberately contradict each other (air
# format is mandatory in most repos and forbidden in a few; R is pinned to
# different versions; some projects use renv exclusively and others do not).
# Hardcoding either side would be wrong somewhere.
#
# Policy file, searched upward from the repo root of $CLAUDE_PROJECT_DIR (or cwd);
# a linked worktree without one reads its main checkout's first; outside the repo,
# a file, link or .claude folder you do not own is skipped:
#   .claude/r-project-policy.json, or .claude/landis-ii-policy.json
# (the r-project name wins when a directory holds both).
# Every key is optional; an absent file means "no opinion", and only the
# universally-safe guards stay active.

# No git call a guard makes fetches a missing object: in a partial clone, a fetch
# runs the remote's upload-pack command, which a repo's config can set, before
# the user's prompt. git before 2.44 ignores this.
export GIT_NO_LAZY_FETCH=1

# No git call a guard makes takes a folder that is itself a git directory, found by
# searching up from a folder, for a repository: a clone can write a folder's HEAD,
# config and index as plain files, and that config could run commands (a clean
# filter, fsmonitor) before the user's prompt. A repo's .git, and the git directory
# a worktree's or submodule's .git file names, are still found. Set through
# GIT_CONFIG_COUNT, which git reads as command-line config, as safe.bareRepository
# requires; git before 2.38 ignores it.
_gcc="${GIT_CONFIG_COUNT:-0}"
case "$_gcc" in '' | *[!0-9]*) _gcc=0 ;; esac
export "GIT_CONFIG_KEY_$_gcc=safe.bareRepository" "GIT_CONFIG_VALUE_$_gcc=explicit"
export GIT_CONFIG_COUNT=$((_gcc + 1))
unset _gcc

# Canonical repo root. Repos here are reachable under more than one path (parts of
# ~/GitHub are symlinks into other directories), so identifying a repo by the raw
# cwd string gives different answers depending on which path the session was opened
# from -- and a policy lookup, an air opt-out, or a control-node check would then
# silently disagree with itself. Always resolve through git, then readlink -f.
repo_root() {
  git_root "${CLAUDE_PROJECT_DIR:-$PWD}"
}

# git_top <dir>: the top of the repo holding <dir>; fails for a folder inside one
# that is itself a git directory (safe.bareRepository, above).
git_top() {
  git -C "$1" rev-parse --show-toplevel 2>/dev/null
}

# git_root <dir>: canonical root of the repo holding <dir> (or <dir> itself).
git_root() {
  local top
  top="$(git_top "$1")" || top="$1"
  readlink -f "$top" 2>/dev/null || printf '%s' "$top"
}

# renv_project <root>: the repo keeps its own renv library.
renv_project() {
  [ -f "$1/renv.lock" ] && [ -f "$1/renv/activate.R" ]
}

# proc_in_repo <pid> <root>: 0 when the process belongs to the repo at <root> -- its
# working directory resolves inside it, or it inherited RENV_PROJECT pointing inside
# it (renv exports that on activation, so callr children and crew workers carry it
# even after a setwd() elsewhere). 1 when it does not, or /proc is unreadable (another
# user's process). 2 without /proc (macOS): unknown.
proc_in_repo() {
  local d
  [ -d /proc ] || return 2
  d="$(readlink -f "/proc/$1/cwd" 2>/dev/null)" && path_in "$d" "$2" && return 0
  d="$(tr '\0' '\n' 2>/dev/null < "/proc/$1/environ" | sed -n 's/^RENV_PROJECT=//p' | head -1)"
  [ -n "$d" ] && d="$(readlink -f "$d" 2>/dev/null)" && path_in "$d" "$2"
}

# path_in <path> <root>: <path> is <root> or below it (not a sibling sharing its prefix).
path_in() {
  case "$1/" in "$2"/*) return 0 ;; esac
  return 1
}

# module_of <git dir> <project git dir>: <git dir> is a submodule's, in the main
# checkout (<project>/modules/...) or in a linked worktree of it
# (<project>/worktrees/<name>/modules/...).
module_of() {
  path_in "$1" "$2/modules" && return 0
  case "$1" in "$2"/worktrees/*/modules/*) return 0 ;; esac
  return 1
}

# owned_by_me <path>: <path> and the .claude folder holding it are yours, each both
# as an entry (the link, if it is one; find does not follow it) and as what it names
# (-O follows). Another user cannot make a file yours, so a policy file planted above
# the repo (in /tmp or /var/tmp, say) fails this, and they cannot swap either entry
# between this check and the read.
owned_by_me() {
  local c me
  c="$(dirname "$1")" me="$(id -u)"
  [ -O "$1" ] && [ -O "$c" ] &&
    [ -n "$(find "$1" -maxdepth 0 -user "$me" 2>/dev/null)" ] &&
    [ -n "$(find "$c" -maxdepth 0 -user "$me" 2>/dev/null)" ]
}

# policy_search <dir> [<top>]: the first policy file in <dir> or a directory above
# it. From <dir> up to <top> (the repo root; default <dir>) any policy file is
# read, as the repo's own; above <top>, only one you own (owned_by_me).
policy_search() {
  local d="$1" top="${2:-$1}" n inside=0
  case "$d" in "$top" | "$top"/*) inside=1 ;; esac
  while [ "$d" != "/" ] && [ "$d" != "." ] && [ -n "$d" ]; do
    for n in r-project-policy.json landis-ii-policy.json; do
      if [ -f "$d/.claude/$n" ] && { [ "$inside" -eq 1 ] || owned_by_me "$d/.claude/$n"; }; then
        printf '%s' "$d/.claude/$n"
        return 0
      fi
    done
    [ "$d" = "$top" ] && inside=0
    d="$(dirname "$d")"
  done
  return 1
}

# main_checkout <root>: the main checkout of the repo when <root> is a linked
# worktree of it -- for a submodule, the checkout inside its superproject, which
# the git dir under .git/modules names in core.worktree; nothing for the main
# checkout itself or a bare repo.
main_checkout() {
  local c w
  c="$(git -C "$1" rev-parse --git-common-dir 2>/dev/null)" || return 0
  case "$c" in /*) ;; *) c="$1/$c" ;; esac
  c="$(cd "$c" 2>/dev/null && pwd -P)" || return 0
  if [ "$(basename "$c")" = .git ]; then
    c="$(dirname "$c")"
  else
    w="$(git --git-dir="$c" config --get core.worktree 2>/dev/null)" || return 0
    case "$w" in /*) ;; *) w="$c/$w" ;; esac
    c="$(cd "$w" 2>/dev/null && pwd -P)" || return 0
  fi
  [ "$c" != "$(cd "$1" 2>/dev/null && pwd -P)" ] && printf '%s' "$c"
  return 0
}

# policy_in <dir>: the policy file in <dir>/.claude, if there is one.
policy_in() {
  local n
  for n in r-project-policy.json landis-ii-policy.json; do
    if [ -f "$1/.claude/$n" ]; then
      printf '%s' "$1/.claude/$n"
      return 0
    fi
  done
  return 1
}

# policy_for <dir> <top>: the policy file that applies at <dir>, in the repo whose
# root is <top>. From <dir> up to <top> any policy file is read, as the repo's own.
# Then, in a linked worktree, what its main checkout reads: the main checkout's
# own file, then the first above it, each if it is yours -- a gitignored file
# exists only in the checkout it was written in, so one repo keeps one policy.
# For a submodule of a linked worktree, what that worktree reads. Then the first
# you own above <top>.
policy_for() {
  local d="$1" top="$2" p main super
  case "$d" in "$top" | "$top"/*) ;; *) d="$top" ;; esac
  while :; do
    policy_in "$d" && return 0
    [ "$d" = "$top" ] || [ "$d" = / ] && break
    d="$(dirname "$d")"
  done
  main="$(main_checkout "$top")"
  if [ -n "$main" ]; then
    if p="$(policy_in "$main")" && owned_by_me "$p"; then
      printf '%s' "$p"
      return 0
    fi
    policy_search "$(dirname "$main")" "$main" && return 0
  fi
  # a submodule of a linked worktree: what that worktree reads, which is the main
  # checkout's file, if it is yours
  # fsmonitor off: this lists the superproject's index, which would run its
  # fsmonitor command before the user's prompt
  super="$(git -c core.fsmonitor=false -C "$top" rev-parse --show-superproject-working-tree 2>/dev/null)"
  if [ -n "$super" ] && [ -n "$(main_checkout "$super")" ]; then
    d="$(dirname "$top")"
    while [ "$d" != "$super" ] && path_in "$d" "$super"; do
      if p="$(policy_in "$d")" && owned_by_me "$p"; then
        printf '%s' "$p"
        return 0
      fi
      d="$(dirname "$d")"
    done
    if p="$(policy_for "$super" "$super")" && owned_by_me "$p"; then
      printf '%s' "$p"
      return 0
    fi
  fi
  policy_search "$(dirname "$top")" "$top"
}

policy_file() {
  local top
  top="$(repo_root)"
  policy_for "$top" "$top"
}

# policy_repo: the top of the repo holding the policy file's folder (git_top): the
# project's repo, whose working tree the guards may read.
policy_repo() {
  local pf
  pf="$(policy_file)" || return 1
  git_top "$(dirname "$(dirname "$pf")")"
}

# owner_of [-L] <path>: the user that owns <path> (with -L, the file it links to).
# shellcheck disable=SC2012  # only the owner column is read; find -printf and stat flags are not portable
owner_of() { ls -ld "$@" 2>/dev/null | awk '{print $3}'; }

# not_mine <path>: "<path> (owner <user>)", naming the first of the file, the file
# it links to, its folder and the folder that one links to that is not yours.
not_mine() {
  local o
  for o in "$(owner_of "$1")" "$(owner_of -L "$1")" \
    "$(owner_of "$(dirname "$1")")" "$(owner_of -L "$(dirname "$1")")"; do
    [ "$o" != "$(id -un)" ] && break
  done
  printf '%s (owner %s)\n' "$1" "${o:-unknown}"
}

# ignored_above <dir> [<main>]: not_mine for each policy file in <dir> and above
# it, up to the first that is yours (status 0), or to <main> or a folder above it,
# listed already (status 1).
ignored_above() {
  local d="$1" p n
  while [ "$d" != "/" ] && [ "$d" != "." ] && [ -n "$d" ]; do
    [ -n "${2:-}" ] && path_in "$2" "$d" && return 1
    for n in r-project-policy.json landis-ii-policy.json; do
      p="$d/.claude/$n"
      [ -f "$p" ] || continue
      owned_by_me "$p" && return 0
      not_mine "$p"
    done
    d="$(dirname "$d")"
  done
  return 1
}

# policy_ignored: each policy file outside the repo passed over because it is not
# yours -- for a linked worktree, the main checkout's and those above it; then
# those above the repo root -- one per line as "<path> (owner <user>)", up to the
# file that is read.
policy_ignored() {
  local d p main super
  d="$(repo_root)"
  policy_in "$d" >/dev/null && return 0
  main="$(main_checkout "$d")"
  if [ -n "$main" ]; then
    if p="$(policy_in "$main")"; then
      owned_by_me "$p" && return 0
      not_mine "$p"
    fi
    ignored_above "$(dirname "$main")" && return 0
  fi
  # a submodule of a linked worktree: the folders up to that worktree, then what
  # the worktree lists
  super="$(git -c core.fsmonitor=false -C "$d" rev-parse --show-superproject-working-tree 2>/dev/null)"
  if [ -n "$super" ] && [ -n "$(main_checkout "$super")" ]; then
    ignored_above "$(dirname "$d")" "$super" && return 0
    (CLAUDE_PROJECT_DIR="$super" policy_ignored)
    return 0
  fi
  ignored_above "$(dirname "$d")" "$main"
  return 0
}

# policy_name: the policy file to name in a message: .claude/<name> when the
# session's repo holds it, else its full path (a worktree's main checkout, a folder
# above); without one, both accepted names.
policy_name() {
  local f
  if f="$(policy_file)"; then
    if [ "$f" = "$(repo_root)/.claude/$(basename "$f")" ]; then
      printf '.claude/%s' "$(basename "$f")"
    else
      printf '%s' "$f"
    fi
  else
    printf "the project's policy file (.claude/r-project-policy.json or .claude/landis-ii-policy.json)"
  fi
}

# policy_get <jq-path> [default]
policy_get() {
  local f; f="$(policy_file)" || { printf '%s' "${2-}"; return 0; }
  local v; v="$(jq -r "$1 // empty" "$f" 2>/dev/null)"
  [ -z "$v" ] && v="${2-}"
  printf '%s' "$v"
}

# policy_list <jq-path>  -> newline-separated
policy_list() {
  local f; f="$(policy_file)" || return 0
  jq -r "$1 // [] | .[]" "$f" 2>/dev/null
}

# Word boundary for `grep -E`. `\b` is a GNU extension; BSD grep on macOS does not
# promise it. Unlike `\b` this consumes a character, so put it only at the END of a
# pattern (or before an alternative that does not start with a space).
# shellcheck disable=SC2034  # used by the scripts that source this file
B='([^[:alnum:]_]|$)'

# EREs for a git command on a command line. GIT_AT (git_calls, which masks quoted
# text first, so a message that mentions a command is not one): what may stand
# right before `git` -- a space, ; & or | (the end of the command before it), a (
# or ` (a subshell or a command substitution), / (a full path) or \ (\git).
# GIT_GOPTS (git_calls, git_text): the global options git takes before its
# subcommand -- -C and -c with a value; --git-dir, --work-tree, --namespace and
# --config-env with one, after = or a space; any other --option[=value]; -p and -P.
# GIT_W: a value, which may mix quoted and unquoted runs (user.name="A B"), escaped
# characters (my\ repo) and a $( ) holding one more ($(dirname $(pwd))).
# GIT_LEAD (git_text, lead_git): the words that may come before a command's name,
# each followed by spaces -- a reserved word ({ ! if then do else elif while
# until), a prefix (sudo, env, nice, nohup, time, timeout, exec, command,
# stdbuf), an option and its value, a duration and NAME=value. A quoted "git"
# after them still runs git.
# shellcheck disable=SC2034  # used by the scripts that source this file
GIT_AT="[ ;&|(/\`\\\\]"
GIT_W='(("[^"]*"|'"'"'[^'"'"']*'"'"'|[$][(]([^()]|[(][^()]*[)])*[)]|\\.|[^ ;|&()"'"'"'\\])+)'
# shellcheck disable=SC2034  # used by the scripts that source this file
# shellcheck disable=SC2034  # used by the scripts that source this file
GIT_LEAD="((([{!]|if|then|do|else|elif|while|until|sudo|env|nice|nohup|time|timeout|exec|command|stdbuf|-[a-zA-Z][[:space:]]+[^-[:space:];&|'\"(\`][^[:space:];&|'\"(\`]*|-[^[:space:];&|'\"(\`]*|[0-9.]+[smhd]?|[A-Za-z_][A-Za-z0-9_]*=[^[:space:];&|'\"(\`]*)[[:space:]]+)*)"
GIT_GOPTS="( +(-[Cc] +$GIT_W|--(git-dir|work-tree|namespace|config-env|super-prefix)( +|=)$GIT_W|--[a-z][a-z-]*(=$GIT_W)?|-[pP]))*"

# list_procs <regex> [user]  ->  "PID ARGS" per matching process.
# `pgrep -a` is Linux-only (on BSD/macOS -a means "include ancestors" and prints
# no command line), so collect PIDs with pgrep and read the command line with ps.
# Left out: processes that only mention a run -- Claude Code's shell wrapper, whose
# command line holds the whole command it was given, and read-only tools (gh, git,
# grep, rg, tail, less, ssh) that carry the name as an argument. A run started
# through either still shows as its own R or model process.
list_procs() {
  local pids
  if [ -n "${2-}" ]; then
    pids="$(pgrep -d, -u "$2" -f "$1" 2>/dev/null)"
  else
    pids="$(pgrep -d, -f "$1" 2>/dev/null)"
  fi
  [ -z "$pids" ] && return 0
  ps -o pid=,args= -p "$pids" 2>/dev/null | sed 's/^ *//' | awk '
    /pgrep|shell-snapshots\/snapshot-/ { next }
    { n = split($2, a, "/") }
    a[n] ~ /^(gh|git|e?grep|fgrep|ugrep|rg|tail|less|ssh)$/ { next }
    { print }'
}

deny() {
  jq -n --arg r "$1" '{hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: "deny",
    permissionDecisionReason: $r}}'
  exit 0
}

advise() {
  jq -n --arg c "$1" '{hookSpecificOutput: {
    hookEventName: "PreToolUse",
    additionalContext: $c}}'
  exit 0
}

# Force a permission prompt for the USER (not the model). Used for actions that are
# legitimate once a person has looked -- a hook "deny" cannot be approved from the
# prompt, so a gate that should end in "yes, go ahead" must ask rather than deny.
# The reason text is shown to the user; it is not shown to the model.
ask_user() {
  jq -n --arg r "$1" '{hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: "ask",
    permissionDecisionReason: $r}}'
  exit 0
}

# hook_once <payload> <key>: 0 when this caller should act, 1 when another copy of
# the same hook already has for this tool call.
# When two plugins that ship the same guard are both enabled, Claude Code runs both
# copies in parallel for one tool call. Each copy tries to create a lock directory
# named for the session, the tool call, the guard and a checksum of the calling
# script; only the first mkdir wins. The checksum makes two copies that differ (they
# are released separately, or one was edited) both act, while identical copies act
# once. A SessionStart payload has no tool_use_id, so a key starting
# "session-shared-" goes to hook_once_shared below.
# No lock, so act, when jq is missing, the payload is empty or not JSON, or it has
# no session_id, or neither a tool_use_id nor a session-shared key, or the script
# cannot be read for its checksum. Act too when the lock mkdir fails and the lock
# does not exist (a full or read-only disk): only a lock another copy holds makes
# this copy stand down.
hook_once() {
  local payload="$1" key="$2" sid tid base name sum
  command -v jq >/dev/null 2>&1 || return 0
  sid="$(jq -r '.session_id // empty' <<<"$payload" 2>/dev/null)" || return 0
  [ -n "$sid" ] || return 0
  case "$key" in
    session-shared-*) name="$key" ;;
    *)
      tid="$(jq -r '.tool_use_id // empty' <<<"$payload" 2>/dev/null)" || return 0
      [ -n "$tid" ] || return 0
      sum="$(cksum <"$0" 2>/dev/null | tr ' ' '-')"
      [ -n "$sum" ] || return 0
      name="${tid}-${key}-${sum}"
      ;;
  esac
  # ids become path parts: refuse anything that could leave the lock directory
  case "$sid$name" in */* | *..*) return 0 ;; esac
  base="${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/claude-hook-once-$(id -u)"
  mkdir -p "$base" 2>/dev/null && chmod 700 "$base" 2>/dev/null || return 0
  find "$base" -mindepth 1 -maxdepth 1 -type d -mmin +1440 -exec rm -rf {} + 2>/dev/null
  mkdir -p "$base/$sid" 2>/dev/null || return 0
  case "$name" in session-shared-*) hook_once_shared "$base/$sid" "$name"; return ;; esac
  mkdir "$base/$sid/$name" 2>/dev/null || [ ! -d "$base/$sid/$name" ]
}

# hook_once_shared <dir> <key>: hook_once for a SessionStart event. The event has no
# id of its own, and a later compact or resume in the same session must print again,
# so the locks are numbered: <key>.1, <key>.2, ... A copy finds the highest number n
# taken. If lock n was made within the last minute (two, with GNU find), it belongs
# to this event: another copy started beside this one, so stand down. Otherwise try
# mkdir <key>.<n+1>, and act only if it succeeds. Every copy of one event reads the
# same n and tries the same next lock, whatever the clock says, so a minute boundary
# cannot split them, and only one mkdir can win. A later event finds lock n old and
# takes n+1. Two events of one source within a minute print once.
hook_once_shared() {
  local dir="$1" key="$2" n=0 m f
  for f in "$dir/$key".*; do
    [ -d "$f" ] || continue
    m="${f##*.}"
    case "$m" in '' | *[!0-9]*) continue ;; esac
    [ "$m" -gt "$n" ] && n="$m"
  done
  if [ "$n" -gt 0 ] && [ -n "$(find "$dir/$key.$n" -maxdepth 0 -mmin -2 2>/dev/null)" ]; then
    return 1
  fi
  n=$((n + 1))
  mkdir "$dir/$key.$n" 2>/dev/null || [ ! -d "$dir/$key.$n" ]
}

# landis_repo <root>: 0 when the repo at <root> tracks a *.csproj that mentions
# Landis. -- a LANDIS-II extension or library.
landis_repo() {
  local f
  git -C "$1" rev-parse --git-dir >/dev/null 2>&1 || return 1
  while IFS= read -r -d '' f; do
    grep -q 'Landis\.' "$1/$f" 2>/dev/null && return 0
  done < <(git -c core.fsmonitor=false -C "$1" ls-files -z -- ':(icase)*.csproj' 2>/dev/null)
  return 1
}

# plugin_enabled KEY: the last of the three settings files that sets KEY decides.
plugin_enabled() {
  local f v r=""
  for f in "${HOME:+$HOME/.claude/settings.json}" \
    "${CLAUDE_PROJECT_DIR:-$PWD}/.claude/settings.json" \
    "${CLAUDE_PROJECT_DIR:-$PWD}/.claude/settings.local.json"; do
    [ -f "$f" ] || continue
    v="$(jq -r --arg k "$1" 'if (.enabledPlugins | type) == "object" and (.enabledPlugins | has($k)) then (.enabledPlugins[$k] | tostring) else empty end' "$f" 2>/dev/null)" || v=""
    [ -n "$v" ] && r="$v"
  done
  [ "$r" = true ]
}

# session_shared_lines [PLUGIN]: the SessionStart lines every plugin that ships a
# session script would otherwise print twice: host, jq warning, renamed variables,
# role, policy status. The project-policy skill it names depends on the repo, not on
# which plugin's copy runs, so every copy prints the same line. PLUGIN is the caller,
# when it is the plugin that skill comes with.
session_shared_lines() {
  local self="${1:-}" host root pf role c old skill note ign
  root="$(repo_root)"
  host="$(hostname -s 2>/dev/null || echo unknown)"

  echo "## Machine and project state (read before running anything)"
  echo
  echo "Host: ${host}"

  # The guards read their input and write their decisions with jq. Without it they
  # find nothing to check and allow every call, with no sign that they are off.
  if ! command -v jq >/dev/null 2>&1; then
    echo
    echo "**WARNING: jq not found** -- the guards read their input with jq, so without it"
    echo "they allow everything. Install jq and restart."
  fi

  # r-project-core 0.7.0 renamed these overrides. The old names are not read, so an
  # override still set under one would stop working with no sign; name it.
  for old in FORCAST_HOST_PATTERNS FORCAST_LONGRUN_PATTERNS FORCAST_ASCII_EXT; do
    if [ -n "${!old:-}" ]; then
      echo "WARNING: $old is set but no longer read; set AI_WORKFLOWS_${old#FORCAST_} instead."
    fi
  done

  role="unspecified"
  while read -r c; do [ "$c" = "$host" ] && role="CONTROL NODE"; done < <(policy_list '.controllerHosts')
  if [ "$role" = "CONTROL NODE" ]; then
    echo "Role: **CONTROL NODE** -- do NOT run builds, renders, simulations or checks here."
    echo "      Dispatch heavy work to a compute node (ssh) or via the project's launcher."
  else
    pf="$(policy_file 2>/dev/null || true)"
    [ -n "$pf" ] && echo "Role: compute/dev node (not listed in controllerHosts)."
  fi

  pf="$(policy_file 2>/dev/null || true)"
  ign="$(policy_ignored 2>/dev/null || true)"
  if [ -n "$ign" ]; then
    echo
    echo "Ignored policy files outside the repo (not yours, so another user may have written them):"
    printf '%s\n' "$ign" | sed 's/^/  - /'
  fi
  if [ -n "$pf" ]; then
    echo
    echo "Project policy (${pf#"$root"/}):"
    jq -r 'to_entries[] | "  - \(.key): \(.value|tostring)"' "$pf" 2>/dev/null
  else
    # A LANDIS-II clone is upstream's repo: landis-ii-dev's skill keeps the file out
    # of git through .git/info/exclude, where r-project-core's would edit .gitignore.
    skill=r-project-core:project-policy note=""
    if landis_repo "$root"; then
      skill=landis-ii-dev:project-policy
      if [ "$self" != landis-ii-dev ] && ! plugin_enabled 'landis-ii-dev@ai-workflows' &&
        ! plugin_enabled 'r-bundle-landis@ai-workflows'; then
        note=" It comes with the landis-ii-dev plugin, which is not enabled here."
      fi
    fi
    echo
    echo "No policy file (.claude/r-project-policy.json or .claude/landis-ii-policy.json) found -- policy-driven guards are inactive."
    echo "Run /$skill to create one.$note"
  fi
}

## ------------------------------------------------- walking a command line --
## For the guards that must know where each command of a command line runs.

# split_commands <command>: each simple command of a shell command line on a line
# of its own, as "<depth>\036<depth after>\036<piped>\036<command>", its line
# breaks written as \037 and a backslash-newline joined into a space. The depths
# count the ( ) subshells the command starts in and those still open after it, so a
# cd inside a subshell ends with it; the parentheses themselves are left out of the
# command. <piped> is 1 when a | feeds it. A command ends
# at an unquoted ;, &, &&, | or || or line break; not inside quotes or $( ), and not
# at a redirection such as 2>&1. A heredoc's body stays with the command that opened
# it, wherever the line ends. Comments are dropped. A quote left open keeps the rest
# of the line in one command, which errs toward scanning too much.
split_commands() {
  printf '%s\n' "$1" | awk '
    function close_run(e) { if (e >= rs) seg[ns] = seg[ns] substr(s, rs, e - rs + 1) }
    function next_seg(at) { ed[ns] = dep; ns++; seg[ns] = ""; rs = at }
    function pop() { st = substr(st, 1, length(st) - 1) }
    { s = s (NR > 1 ? "\n" : "") $0 }
    END {
      sq = "\047"; n = length(s); ns = 1; seg[1] = ""; rs = 1; st = ""; nh = 0; i = 1; dep = 0
      while (i <= n) {
        c = substr(s, i, 1); top = substr(st, length(st), 1)
        if (top == "S") { if (c == sq) pop(); i++; continue }
        if (top == "B") { if (c == "\\") i++; else if (c == "`") pop(); i++; continue }
        if (top == "D") {
          if (c == "\\") i++
          else if (c == "\"") pop()
          else if (c == "`") st = st "B"
          else if (c == "$" && substr(s, i + 1, 1) == "(") { st = st "C"; i++ }
          i++; continue
        }
        ## unquoted: the top level (""), inside $( ) ("C"), or a ( ) within it ("P")
        if (top == "" && !(ns in sd) && index(" \t\n()", c) == 0) sd[ns] = dep
        if (c == "\\") { i += 2; continue }
        if (c == sq) { st = st "S"; i++; continue }
        if (c == "\"") { st = st "D"; i++; continue }
        if (c == "`") { st = st "B"; i++; continue }
        if (c == "$" && substr(s, i + 1, 1) == "(") { st = st "C"; i += 2; continue }
        if (top != "" && c == "(") { st = st "P"; i++; continue }
        if (top != "" && c == ")") { pop(); i++; continue }
        if ((c == "<" || c == ">") && substr(s, i + 1, 1) == "(") { st = st "C"; i += 2; continue }
        ## (( )) is arithmetic: its << and >> are shifts, not a heredoc
        if (c == "(" && substr(s, i + 1, 1) == "(") { st = st "PP"; i += 2; continue }
        ## a ( ) subshell: counted, and left out of the text of its commands
        if (c == "(") { close_run(i - 1); rs = i + 1; dep++; i++; continue }
        if (c == ")") { close_run(i - 1); rs = i + 1; if (dep > 0) dep--; i++; continue }
        if (top != "P" && c == "<" && substr(s, i - 1, 1) != "<" && substr(s, i + 1, 2) ~ /^<[^<]/) {
          j = i + 2; strip = 0
          if (substr(s, j, 1) == "-") { strip = 1; j++ }
          while (substr(s, j, 1) == " " || substr(s, j, 1) == "\t") j++
          q = substr(s, j, 1); w = ""
          if (q == sq || q == "\"") {
            k = index(substr(s, j + 1), q)
            if (k > 0) { w = substr(s, j + 1, k - 1); j = j + k + 1 }
          } else {
            while (j <= n) {
              ch = substr(s, j, 1)
              if (index(" \t\n;&|<>()", ch) > 0) break
              if (ch != "\\") w = w ch
              j++
            }
          }
          if (w != "") { nh++; hw[nh] = w; hs[nh] = strip; hg[nh] = ns; hc[nh] = top }
          i = j; continue
        }
        if (c == "\n") {
          if (nh == 0) {
            if (top == "") { close_run(i - 1); next_seg(i + 1) }
            i++; continue
          }
          ## The line that opened the heredocs ends here; their bodies follow, each up
          ## to its delimiter line.
          if (top == "") close_run(i - 1)
          p = i + 1
          for (h = 1; h <= nh; h++) {
            bs = p; be = n
            while (p <= n) {
              le = p
              while (le <= n && substr(s, le, 1) != "\n") le++
              le--
              line = substr(s, p, le - p + 1)
              if (hs[h]) sub(/^\t+/, "", line)
              if (line == hw[h]) { be = p - 1; p = le + 2; break }
              p = le + 2
            }
            if (hc[h] == "") seg[hg[h]] = seg[hg[h]] "\n" substr(s, bs, be - bs + 1)
          }
          nh = 0
          if (top == "") next_seg(p)
          i = p; continue
        }
        if (top == "") {
          pc = substr(s, i - 1, 1); d = substr(s, i + 1, 1)
          if (c == "#" && (i == 1 || index(" \t\n;&|()", pc) > 0)) {
            close_run(i - 1)
            while (i <= n && substr(s, i, 1) != "\n") i++
            rs = i; continue
          }
          if (c == ";") { close_run(i - 1); next_seg(i + 1); i++; continue }
          if (c == "&") {
            if (d == "&") { close_run(i - 1); next_seg(i + 2); i += 2; continue }
            if (pc == ">" || pc == "<" || d == ">") { i++; continue }
            close_run(i - 1); next_seg(i + 1); i++; continue
          }
          if (c == "|") {
            if (pc == ">") { i++; continue }
            w = (d == "|" || d == "&") ? 2 : 1
            close_run(i - 1); next_seg(i + w); if (d != "|") pin[ns] = 1
            i += w; continue
          }
        }
        i++
      }
      close_run(n); ed[ns] = dep
      for (k = 1; k <= ns; k++) {
        t = seg[k]; gsub(/\\\n/, " ", t); gsub(/\n/, "\037", t)
        if (t ~ /[^ \t\037]/) print ((k in sd) ? sd[k] : ed[k]) "\036" ed[k] "\036" ((k in pin) ? 1 : 0) "\036" t
      }
    }'
}

# expand_vars [-m] <text> [<dir> [<top>]]: <text> with each $NAME or ${NAME}
# replaced by its value: a variable the command set earlier (in $vars, as
# NAME=value lines), HOME or CLAUDE_PROJECT_DIR, and this machine's name for
# $HOSTNAME, $(hostname ...), `hostname`, $(uname -n) and $(uname -a) (the short
# name for hostname -s and ${HOSTNAME%%.*}; up to the last dot for
# ${HOSTNAME%.*}), not after a backslash. With <dir>, for a path: also $PWD,
# $(pwd) and `pwd` as <dir>, $(git rev-parse --show-toplevel) as <top>, and any
# other variable from the environment. An escaped \$NAME, and any other variable,
# is left as written. With
# -m, for a message: not inside single quotes on the command line, nor in the body
# of a heredoc whose delimiter is quoted.
vars=""
expand_vars() {
  local m=""
  if [ "${1:-}" = -m ]; then
    m=1
    shift
  fi
  AIWF_VARS="$(printf 'HOME=%s\nCLAUDE_PROJECT_DIR=%s\n%s' "${HOME:-}" "${CLAUDE_PROJECT_DIR:-}" "$vars")" \
    AIWF_PWD="${2:-}" AIWF_TOP="${3:-}" AIWF_HOST="${HOSTNAME:-}" awk -v env="${2:+1}" -v msg="$m" '
    function rep(s, a, b,   o, k) {
      o = ""
      while ((k = index(s, a)) > 0) { o = o substr(s, 1, k - 1) b; s = substr(s, k + length(a)) }
      return o s
    }
    function short(h) { sub(/[.].*/, "", h); return h }
    ## esc(t): t ends in an odd number of backslashes, so the $ after it is escaped
    function esc(t,   n) { n = 0; while (substr(t, length(t) - n, 1) == "\\") n++; return n % 2 }
    ## this machine: $(hostname ...) and `hostname ...` (the short name with -s or
    ## --short), $(uname -n) and $(uname -a) (-n or -a among its options), and
    ## ${HOSTNAME%%.*} (the short name) or ${HOSTNAME%.*} (up to the last dot); one
    ## after a backslash (\$(hostname)) as written
    function host(s,   o, t, hn, h) {
      hn = ENVIRON["AIWF_HOST"]; o = ""
      while (match(s, /[$][(][ \t]*(hostname|uname([ \t]+-[-a-z]*)*[ \t]+(-[a-z]*[na][a-z]*|--nodename|--all))[^()]*[)]|`[ \t]*(hostname|uname([ \t]+-[-a-z]*)*[ \t]+(-[a-z]*[na][a-z]*|--nodename|--all))[^`]*`|[$][{]HOSTNAME%%?[.][*][}]/)) {
        t = substr(s, RSTART, RLENGTH); o = o substr(s, 1, RSTART - 1)
        s = substr(s, RSTART + RLENGTH)
        if (esc(o)) { o = o t; continue }
        if (substr(t, 1, 2) == "${") {
          if (!("HOSTNAME" in val)) { o = o t; continue }
          h = val["HOSTNAME"]
          if (t ~ /%%/) h = short(h); else sub(/[.][^.]*$/, "", h)
          o = o h; continue
        }
        if (hn == "") { o = o t; continue }
        o = o (t ~ /hostname[ \t]+(-[a-z]*s|--short)/ ? short(hn) : hn)
      }
      return o s
    }
    function expand(s,   out, name, v) {
      s = host(s)
      out = ""
      while (match(s, /[$]([{][A-Za-z_][A-Za-z0-9_]*[}]|[A-Za-z_][A-Za-z0-9_]*)/)) {
        name = substr(s, RSTART + 1, RLENGTH - 1); gsub(/[{}]/, "", name)
        v = substr(s, RSTART, RLENGTH)
        ## an escaped $ (\$HOME) is not a variable
        if (esc(substr(s, 1, RSTART - 1))) v = v
        else if (name in val) v = val[name]
        else if (env && name == "PWD") v = ENVIRON["AIWF_PWD"]
        else if (env && name != "OLDPWD" && (name in ENVIRON)) v = ENVIRON[name]
        out = out substr(s, 1, RSTART - 1) v
        s = substr(s, RSTART + RLENGTH)
      }
      return out s
    }
    BEGIN {
      n = split(ENVIRON["AIWF_VARS"], L, "\n")
      for (k = 1; k <= n; k++) { e = index(L[k], "="); if (e > 1) val[substr(L[k], 1, e - 1)] = substr(L[k], e + 1) }
      if (!("HOSTNAME" in val) && ENVIRON["AIWF_HOST"] != "") val["HOSTNAME"] = ENVIRON["AIWF_HOST"]
    }
    { s = s (NR > 1 ? "\n" : "") $0 }
    END {
      if (msg) {
        # the command line, up to its first line break, a piece at a time: single
        # quotes kept as written, the rest expanded; then the heredoc body
        sq = "\047"; head = s; body = ""; k = index(s, "\n")
        if (k) { head = substr(s, 1, k - 1); body = substr(s, k) }
        o = ""; seg = ""; q = ""; n = length(head)
        for (i = 1; i <= n; i++) {
          c = substr(head, i, 1)
          if (q == sq) { seg = seg c; if (c == sq) { o = o seg; seg = ""; q = "" }; continue }
          if (c == "\\") { seg = seg c substr(head, i + 1, 1); i++; continue }
          if (c == sq && q == "") { o = o expand(seg); seg = c; q = sq; continue }
          if (c == "\"") q = (q == "\"") ? "" : "\""
          seg = seg c
        }
        o = o (q == sq ? seg : expand(seg))
        s = o (head ~ ("<<-?[[:space:]]*[\"\\\\" sq "]") ? body : expand(body))
      } else s = expand(s)
      if (env) {
        s = rep(s, "$(pwd)", ENVIRON["AIWF_PWD"]); s = rep(s, "`pwd`", ENVIRON["AIWF_PWD"])
        if (ENVIRON["AIWF_TOP"] != "") s = rep(s, "$(git rev-parse --show-toplevel)", ENVIRON["AIWF_TOP"])
      }
      printf "%s", s
    }' <<<"$1"
}

# path_of <word> <dir>: a path as the shell would read it: quotes off, variables
# expanded (expand_vars, for a path) unless part of it is in single quotes, ~
# expanded, relative to <dir>. A path that still holds a $ or a ` could not be
# worked out.
path_of() {
  local t="$1" q1="'" q2='"'
  case "$t" in
    *"$q1"*) t="${t//$q1/}" t="${t//$q2/}" ;;
    *)
      t="${t//$q2/}"
      t="$(expand_vars "$t" "$2")"
      case "$t" in
        *"\$(git rev-parse --show-toplevel)"*) t="$(expand_vars "$t" "$2" "$(git_root "$2")")" ;;
      esac
      # an escaped character stands for itself (my\ dir)
      case "$t" in *\\*) t="$(printf '%s' "$t" | sed -E 's/\\(.)/\1/g')" ;; esac
      ;;
  esac
  case "$t" in \~) t="$HOME" ;; \~/*) t="$HOME/${t#\~/}" ;; esac
  case "$t" in /*) ;; *) t="$2/$t" ;; esac
  printf '%s' "$t"
}

# canon <path>: <path> with its folder resolved -- links followed, . and .. taken
# out -- so it compares with git_root and git accepts it as a pathspec; the last
# part is kept as it is (git add of a link adds the link). <path> unchanged when
# its folder does not exist.
canon() {
  local d="${1%/*}" b="${1##*/}"
  if [ -d "$1" ]; then
    (cd -P "$1" 2>/dev/null && pwd -P) || printf '%s' "$1"
    return 0
  fi
  d="$(cd -P "${d:-/}" 2>/dev/null && pwd -P)" || {
    printf '%s' "$1"
    return 0
  }
  printf '%s/%s' "${d%/}" "$b"
}

# WK_*: EREs for one simple command, its spaces squeezed. WK_WORD: a shell word,
# unquoted and quoted runs and $( ) in any mix. A cd may follow a keyword: if cd x; then
# cd y; do cd z; { cd w; ! cd v.
WK_SQ="'"
WK_WORD="(([^ ;&|()\"${WK_SQ}\\\\]|\\\\.|\"[^\"]*\"|${WK_SQ}[^${WK_SQ}]*${WK_SQ}|[\$][(][^()]*[)])+)"
WK_REDIR="( *[0-9&]*[<>][>&]? *[^ ]+)*"
WK_KW="(([{]|!|if|then|else|elif|do|while|until) +)*"
WK_CD="^ *[(]? *$WK_KW(cd|pushd)( +-[LPe@]+)*( +--)?( +$WK_WORD)?$WK_REDIR *\$"
WK_POPD="^ *[(]? *${WK_KW}popd( +[-+][0-9]+)?$WK_REDIR *\$"
WK_SET="^ *(export +)?([A-Za-z_][A-Za-z0-9_]*)=($WK_WORD|\"?[\$][(].*[)]\"?)? *\$"
WK_GO="^ *(-C|-c|--git-dir|--work-tree|--namespace|--config-env|--super-prefix)(=| +)$WK_WORD( .*)?\$"
WK_SKIP='^ *[^ ]+(.*)$'
WK_NL='
'

# dir_at <depth>: the folder at subshell depth <depth>: dirs[d], or the nearest
# one set below it.
dir_at() {
  local j="$1"
  while [ "$j" -gt 0 ] && [ -z "${dirs[j]+x}" ]; do j=$((j - 1)); done
  printf '%s' "${dirs[j]}"
}

# git_dir_of <options> <dir>: the folder a git command works in, from its global
# options: <dir> moved by each -C, then the --work-tree if one is given, else the
# folder that holds the --git-dir.
git_dir_of() {
  local g="$1" d="$2" wt="" gd=""
  while [ -n "${g// /}" ]; do
    if [[ $g =~ $WK_GO ]]; then
      g="${BASH_REMATCH[${#BASH_REMATCH[@]} - 1]}"
      case "${BASH_REMATCH[1]}" in
        -C) d="$(path_of "${BASH_REMATCH[3]}" "$d")" ;;
        --git-dir) gd="${BASH_REMATCH[3]}" ;;
        --work-tree) wt="${BASH_REMATCH[3]}" ;;
      esac
    elif [[ $g =~ $WK_SKIP ]]; then
      g="${BASH_REMATCH[1]}"
    else
      break
    fi
  done
  if [ -n "$wt" ]; then
    path_of "$wt" "$d"
  elif [ -n "$gd" ]; then
    gd="$(path_of "$gd" "$d")"
    case "$gd" in */.git) dirname "$gd" ;; *) printf '%s' "$gd" ;; esac
  else
    printf '%s' "$d"
  fi
}

# AWK_SH: awk functions for the tokenizers below, put before a program's own text.
# close_at(s, i): for the $( at i in s, the place just after the ) that closes it,
# past quotes, nested $( ) and ( ), and the body of a heredoc inside it, which may
# hold any quote or parenthesis; CL_OK is 0 when none closes it. tick_at(s, i): for
# the ` at i, the place just after the ` that closes it. hd_word(s, j): the
# delimiter of the heredoc whose << ends just before j, its quotes taken out;
# HD_Q is 1 when it was quoted (its body is not expanded), HD_END the place after
# it. hd_skip(s, p, dl): from the line starting at p, the place after the line
# that holds only dl (after tabs). unq(w): the word w as the command will see it,
# its quotes and escapes taken out and $'...' decoded. wend(s, j, stops): where
# the word that starts at j ends: at the first character of stops outside quotes
# ('...', "...", $'...' with its \'), $( ), `...` and escapes. redir_end(s, i):
# for a redirection at i (2>&1, >/dev/null, < in, <<EOF), the place after it and
# its target; else 0. toks(s, i, raw): the words of the command from i, each
# unquoted (unq; as written with raw) and followed by \037, up to an unquoted ; &
# | ( ) or line break, or a word that starts with #; redirections left out, an
# empty word ("") kept. qend(s, j, k): where the quote of kind k (S '...', D
# "...", A $'...', B `...`) whose text starts at j closes. wdec(s, a, z, k1, k2,
# PP, QQ, bt): the word s[a..z] as the command will see it (with bt, the text of
# backticks, only its escapes taken out), and in QQ[1..] where each position
# PP[k1..k2] lands in it. cw(s, np, PP, RR): for each git at PP[1..np], in
# order, RR[k] = its words (toks), read in one pass where the shell would run
# it: inside a quote or backticks (a script for another shell, or a message),
# the whole word that quote is part of ('it'"'"'s), so the quote that closes the
# script ends the command; a # comment and a heredoc body are read a line at a
# time, as text, and their quotes do not count for what follows.
# shellcheck disable=SC2016  # awk text, not shell
AWK_SH='
function hd_word(s, j,   n, w, d) {
  n = length(s); HD_Q = 0
  if (substr(s, j, 1) == "-") j++
  while (substr(s, j, 1) == " " || substr(s, j, 1) == "\t") j++
  w = ""
  while (j <= n && index(" \t\n;&|<>()", substr(s, j, 1)) == 0) {
    d = substr(s, j, 1)
    if (d == "\"" || d == "\047" || d == "\\") HD_Q = 1; else w = w d
    j++
  }
  HD_END = j
  return w
}
function unq(w, o, i, c, q, n) {
  o = ""; q = ""; n = length(w)
  for (i = 1; i <= n; i++) {
    c = substr(w, i, 1)
    if (q == "\047") { if (c == "\047") q = ""; else o = o c; continue }
    if (q == "A") {
      if (c == "\047") { q = ""; continue }
      if (c == "\\") {
        i++; c = substr(w, i, 1)
        if (c == "n") c = "\n"; else if (c == "t") c = "\t"
        else if (c != "\047" && c != "\"" && c != "\\") c = "\\" c
      }
      o = o c; continue
    }
    if (q == "\"") {
      if (c == "\"") { q = ""; continue }
      if (c == "\\" && index("$`\"\\\n", substr(w, i + 1, 1)) > 0) { i++; o = o substr(w, i, 1); continue }
      o = o c; continue
    }
    if (c == "$" && substr(w, i + 1, 1) == "\047") { q = "A"; i++; continue }
    if (c == "\047" || c == "\"") { q = c; continue }
    if (c == "\\") { i++; o = o substr(w, i, 1); continue }
    o = o c
  }
  return o
}
function hd_skip(s, p, dl,   n, le, line) {
  n = length(s)
  while (p <= n) {
    le = index(substr(s, p), "\n")
    line = le ? substr(s, p, le - 1) : substr(s, p)
    p = le ? p + le : n + 1
    sub(/^\t+/, "", line)
    if (line == dl) break
  }
  return p
}
function tick_at(s, i,   n) {
  n = length(s); i++
  while (i <= n && substr(s, i, 1) != "`") i += (substr(s, i, 1) == "\\") ? 2 : 1
  return i + 1
}
function close_at(s, i,   n, st, e, top, nh, hd, k, w) {
  n = length(s); st = "C"; i += 2; nh = 0
  while (i <= n && st != "") {
    e = substr(s, i, 1); top = substr(st, length(st), 1)
    if (top == "S") { if (e == "\047") st = substr(st, 1, length(st) - 1); i++; continue }
    if (e == "\\") { i += 2; continue }
    if (top == "D") {
      if (e == "\"") st = substr(st, 1, length(st) - 1)
      else if (e == "$" && substr(s, i + 1, 1) == "(") { st = st "C"; i++ }
      i++; continue
    }
    if (e == "<" && substr(s, i + 1, 1) == "<" && substr(s, i + 2, 1) != "<" && substr(s, i - 1, 1) != "<") {
      w = hd_word(s, i + 2); if (w != "") hd[++nh] = w
      i = HD_END; continue
    }
    if (e == "\n" && nh > 0) {
      i++
      for (k = 1; k <= nh; k++) i = hd_skip(s, i, hd[k])
      nh = 0; continue
    }
    if (e == "\047") st = st "S"
    else if (e == "\"") st = st "D"
    else if (e == "`") { i = tick_at(s, i); continue }
    else if (e == "(") st = st "P"
    else if (e == ")") st = substr(st, 1, length(st) - 1)
    i++
  }
  CL_OK = (st == "")
  return i
}
function wend(s, j, stops,   n, d, q) {
  n = length(s); q = ""
  while (j <= n) {
    d = substr(s, j, 1)
    if (q == "S") { if (d == "\047") q = ""; j++; continue }
    if (d == "\\") { j += 2; continue }
    if (q == "A") { if (d == "\047") q = ""; j++; continue }
    if (d == "$" && substr(s, j + 1, 1) == "(") { j = close_at(s, j); continue }
    if (d == "`") { j = tick_at(s, j); continue }
    if (q == "D") { if (d == "\"") q = ""; j++; continue }
    if (d == "$" && substr(s, j + 1, 1) == "\047") { q = "A"; j += 2; continue }
    if (d == "\047") q = "S"
    else if (d == "\"") q = "D"
    else if (index(stops, d)) break
    j++
  }
  return j
}
function redir_end(s, i,   r, k) {
  r = substr(s, i)
  if (!match(r, /^([0-9]+|&)?(>>|<<<|<<-|<<|<>|>&|<&|>[|]|>|<)/)) return 0
  if (substr(r, RLENGTH + 1, 1) == "(") return 0
  k = i + RLENGTH
  if (substr(r, RLENGTH, 1) == "&" && substr(s, k, 1) ~ /[0-9-]/) {
    while (substr(s, k, 1) ~ /[0-9]/) k++
    if (substr(s, k, 1) == "-") k++
    return k
  }
  while (substr(s, k, 1) == " " || substr(s, k, 1) == "\t") k++
  return wend(s, k, " \t\n;&|()<>")
}
function toks(s, i, raw,   n, c, j, o, w) {
  n = length(s); o = ""
  while (i <= n) {
    c = substr(s, i, 1)
    if (c == " " || c == "\t") { i++; continue }
    if ((j = redir_end(s, i)) > 0) { i = j; continue }
    if ((c == "<" || c == ">") && substr(s, i + 1, 1) == "(") j = close_at(s, i)
    else if (index(";&|()\n#", c)) break
    else j = wend(s, i, " \t\n;&|()<>")
    if (j <= i) break
    w = substr(s, i, j - i); if (!raw) w = unq(w); gsub(/\n/, " ", w)
    o = o w "\037"; i = j
  }
  return o
}
function qend(s, j, k,   n, d) {
  n = length(s)
  if (k == "S") { d = index(substr(s, j), "\047"); return d ? j + d - 1 : n + 1 }
  while (j <= n) {
    d = substr(s, j, 1)
    if (d == "\\") { j += 2; continue }
    if ((k == "A" && d == "\047") || (k == "B" && d == "`") || (k == "D" && d == "\"")) return j
    if (k == "D" && d == "$" && substr(s, j + 1, 1) == "(") { j = close_at(s, j); continue }
    if (k == "D" && d == "`") { j = tick_at(s, j); continue }
    j++
  }
  return n + 1
}
function line_of(pos, L, LS,   lo, hi, mid) {
  lo = 1; hi = L
  while (lo < hi) { mid = int((lo + hi + 1) / 2); if (LS[mid] <= pos) lo = mid; else hi = mid - 1 }
  return lo
}
function wdec(s, a, z, k1, k2, PP, QQ, bt,   o, i, c, q, k, e) {
  o = ""; q = ""; k = k1
  for (i = a; i <= z; i++) {
    while (k <= k2 && PP[k] <= i) { QQ[k - k1 + 1] = length(o) + 1; k++ }
    c = substr(s, i, 1)
    if (q == "S") { if (c == "\047") q = ""; else o = o c; continue }
    if (q == "A") {
      if (c == "\047") { q = ""; continue }
      if (c == "\\") { i++; c = substr(s, i, 1); if (!index("\047\"\\", c)) c = "\\" c }
      o = o c; continue
    }
    ## a $( ) or `...` inside a word stays as written
    if (!bt && ((c == "$" && substr(s, i + 1, 1) == "(") || c == "`")) {
      e = (c == "`") ? tick_at(s, i) : close_at(s, i)
      if (e > z + 1) e = z + 1
      while (k <= k2 && PP[k] < e) { QQ[k - k1 + 1] = length(o) + 1 + PP[k] - i; k++ }
      o = o substr(s, i, e - i); i = e - 1; continue
    }
    if (c == "\\") {
      if (!bt && q == "") { i++; c = substr(s, i, 1) }
      else if (index(bt ? "$`\\" : "$`\"\\", substr(s, i + 1, 1))) { i++; c = substr(s, i, 1) }
      o = o c; continue
    }
    if (bt) { o = o c; continue }
    if (q == "D") { if (c == "\"") q = ""; else o = o c; continue }
    if (c == "$" && substr(s, i + 1, 1) == "\047") { q = "A"; i++; continue }
    if (c == "\047") { q = "S"; continue }
    if (c == "\"") { q = "D"; continue }
    o = o c
  }
  while (k <= k2) { QQ[k - k1 + 1] = length(o) + 1; k++ }
  return o
}
function cw(s, np, PP, RR,   n, i, k, c, e, b, ws, kd, k2, x, m, t, nh, hd, h, L, LN, LS, li, line, QQ, SS) {
  n = length(s); i = 1; k = 1; ws = 1; nh = 0
  L = split(s, LN, "\n"); LS[1] = 1
  for (x = 2; x <= L; x++) LS[x] = LS[x - 1] + length(LN[x - 1]) + 1
  while (k <= np) {
    if (i >= PP[k] || i > n) { RR[k] = toks(s, PP[k]); k++; continue }
    c = substr(s, i, 1)
    if (c == "\\") { i += 2; continue }
    if (c == "\n") {
      i++; ws = i
      if (nh == 0) continue
      ## the bodies of the heredocs this line opened
      li = line_of(i, L, LS)
      for (h = 1; h <= nh; h++)
        while (li <= L) { line = LN[li]; sub(/^\t+/, "", line); li++; if (line == hd[h]) break }
      e = (li <= L) ? LS[li] : n + 1
      while (k <= np && PP[k] < e) { x = line_of(PP[k], L, LS); RR[k] = toks(LN[x], PP[k] - LS[x] + 1); k++ }
      i = e; ws = i; nh = 0; continue
    }
    if (c == "#" && i == ws) {
      li = line_of(i, L, LS); e = (li < L) ? LS[li + 1] - 1 : n + 1
      while (k <= np && PP[k] < e) { RR[k] = toks(LN[li], PP[k] - LS[li] + 1); k++ }
      i = e; continue
    }
    if (c == "<" && substr(s, i + 1, 1) == "<" && substr(s, i + 2, 1) != "<" && substr(s, i - 1, 1) != "<") {
      t = hd_word(s, i + 2); if (t != "") hd[++nh] = t
      i = HD_END; continue
    }
    if (c == "$" && substr(s, i + 1, 1) == "(") {
      e = close_at(s, i)
      ## a $( ) that holds the next git: read on inside it
      if (PP[k] < e) { i += 2; ws = i } else i = e
      continue
    }
    kd = ""
    if (c == "$" && substr(s, i + 1, 1) == "\047") { kd = "A"; b = i + 2 }
    else if (c == "\047") { kd = "S"; b = i + 1 }
    else if (c == "\"") { kd = "D"; b = i + 1 }
    else if (c == "`") { kd = "B"; b = i + 1 }
    if (kd != "") {
      e = qend(s, b, kd)
      if (PP[k] >= e) { i = e + 1; continue }
      if (kd == "B") { b = i + 1; x = e }
      else { b = ws; x = wend(s, ws, " \t\n;&|()<>") }
      k2 = k; while (k2 < np && PP[k2 + 1] < x) k2++
      t = wdec(s, b, x - 1, k, k2, PP, QQ, kd == "B")
      m = k2 - k + 1
      cw(t, m, QQ, SS)
      for (h = 1; h <= m; h++) RR[k + h - 1] = SS[h]
      k = k2 + 1; i = (kd == "B") ? e + 1 : x; continue
    }
    if (index(" \t;&|()<>", c)) ws = i + 1
    i++
  }
}
'

# words_of [-u|-r] <text>: the shell words of a command line, up to its first
# unquoted line break or # comment, one per line, each as written (quotes kept; a
# line break inside quotes becomes a space), a $( ) or `...` kept whole. With -u
# or -r, up to the end of the command, with redirections left out (toks): with -u
# each as the command will see it, its quotes and escapes taken out; with -r as
# written.
words_of() {
  local u=""
  case "$1" in
    -u) u=1 ;;
    -r) u=r ;;
  esac
  [ -n "$u" ] && shift
  printf '%s' "$1" | awk -v u="$u" "$AWK_SH"'
    { s = s (NR > 1 ? "\n" : "") $0 }
    END {
      if (u) { t = toks(s, 1, u == "r"); gsub(/\037/, "\n", t); printf "%s", t; exit }
      n = length(s); i = 1
      while (i <= n) {
        c = substr(s, i, 1)
        if (c == "\n") break
        if (c == " " || c == "\t") { i++; continue }
        j = wend(s, i, " \t\n")
        w = substr(s, i, j - i)
        ## an unquoted word that starts with # starts a comment
        if (substr(w, 1, 1) == "#") break
        gsub(/\n/, " ", w); print w; i = j
      }
    }'
}

# subst_cmds <command>: <command> with each $( ) emptied that runs a cd, pushd or
# popd, a git add, commit, tag, notes or merge, gh, a shell or eval; then, each
# after a \035, the commands of those $( ), to be walked as the subshells they
# are. Not inside single quotes; $(( )) is arithmetic and stays, and so does a
# $( ) that only reads, such as $(cat <file>) or $(git rev-parse --show-toplevel).
# Each test is on the commands of the $( ): not what is inside its quotes or the
# body of its heredocs, so a message held in $(cat <<EOF ... EOF) stays.
subst_cmds() {
  printf '%s' "$1" | awk "$AWK_SH"'
    ## mask(t): t with what is inside quotes replaced by _, and the body of each
    ## heredoc left out
    function mask(t, o, i, m, c, q, j, w, d, hd, nh, k, p, le, line) {
      o = ""; q = ""; m = length(t); nh = 0
      for (i = 1; i <= m; i++) {
        c = substr(t, i, 1)
        if (q != "") {
          if (c == q) { q = ""; o = o c }
          else { if (q == "\"" && c == "\\") i++; o = o "_" }
          continue
        }
        if (c == "\\") { o = o "__"; i++; continue }
        if (c == sq || c == "\"") { q = c; o = o c; continue }
        if (c == "<" && substr(t, i + 1, 1) == "<" && substr(t, i + 2, 1) != "<" && substr(t, i - 1, 1) != "<") {
          j = i + 2
          if (substr(t, j, 1) == "-") j++
          while (substr(t, j, 1) == " " || substr(t, j, 1) == "\t") j++
          w = ""
          while (j <= m && index(" \t\n;&|<>()", substr(t, j, 1)) == 0) {
            d = substr(t, j, 1)
            if (d != "\"" && d != sq && d != "\\") w = w d
            j++
          }
          if (w != "") hd[++nh] = w
          o = o "<<"; i = j - 1; continue
        }
        if (c == "\n" && nh > 0) {
          o = o "\n"; p = i + 1
          for (k = 1; k <= nh; k++) {
            while (p <= m) {
              le = index(substr(t, p), "\n")
              line = le ? substr(t, p, le - 1) : substr(t, p)
              p = le ? p + le : m + 1
              sub(/^\t+/, "", line)
              if (line == hd[k]) break
            }
          }
          nh = 0; i = p - 1; continue
        }
        o = o c
      }
      return o
    }
    { s = s (NR > 1 ? "\n" : "") $0 }
    END {
      sq = "\047"; n = length(s); i = 1; out = ""; bodies = ""; q = ""; nq = 0
      while (i <= n) {
        c = substr(s, i, 1)
        if (q == sq) { out = out c; if (c == sq) q = ""; i++; continue }
        if (c == "\\") { out = out substr(s, i, 2); i += 2; continue }
        ## the body of a heredoc with a quoted delimiter is not expanded: kept as
        ## it is, unread
        if (q == "" && c == "<" && substr(s, i + 1, 1) == "<" && substr(s, i + 2, 1) != "<" && substr(s, i - 1, 1) != "<") {
          w = hd_word(s, i + 2)
          if (w != "" && HD_Q) qd[++nq] = w
          out = out substr(s, i, HD_END - i); i = HD_END; continue
        }
        if (q == "" && c == "\n" && nq > 0) {
          p = i + 1
          for (k = 1; k <= nq; k++) p = hd_skip(s, p, qd[k])
          out = out substr(s, i, p - i); i = p; nq = 0; continue
        }
        if (c == sq && q == "") { q = sq; out = out c; i++; continue }
        if (c == "\"") { q = (q == "\"") ? "" : "\""; out = out c; i++; continue }
        if (c == "$" && substr(s, i + 1, 2) ~ /^[(][^(]/) {
          ## the ) that closes it (close_at)
          j = close_at(s, i)
          if (!CL_OK) { out = out substr(s, i); break }
          b = substr(s, i + 2, j - i - 3); mb = mask(b)
          cs = "(^|[;&|({!\n]|then|do|else|if)[ \t]*"
          ## cd and then cat, head or tail only reads: kept, for its file
          rdonly = (mb ~ /^[ \t\n]*cd[ \t]+[^;&|]+(&&|;)[ \t]*(cat|head|tail)([ \t][^;&|]*)?[ \t\n]*$/)
          if (!rdonly && (mb ~ (cs "(cd|pushd|popd|gh)([ \t;&|)]|$)") ||
            mb ~ (cs "git([ \t]+[^;&|]*)?[ \t]+(add|stage|commit|tag|notes|merge)([ \t;&|)]|$)") ||
            mb ~ (cs "(env[ \t]+([^ \t;&|]+[ \t]+)*)?([^ \t;&|]*/)?((ba|z|da|k)?sh|eval)[ \t]"))) {
            out = out "$()"; bodies = bodies "\035" b
          } else out = out substr(s, i, j - i)
          i = j; continue
        }
        out = out c; i++
      }
      printf "%s%s", out, bodies
    }'
}

# walk_commands <command> <dir> <fn>: runs the function <fn> for each simple
# command of <command>, in order, except a cd, pushd or popd: those move the
# folder the commands after them run in, from <dir>, until the ( ) subshell they
# ran in closes. <fn> sees seg (the command, its line breaks kept), one (seg on
# one line, spaces squeezed, after a space), cdir (the folder it runs in), piped
# (1 when a | feeds it) and ups (the commands that do). A NAME=value is added to
# vars, for expand_vars and path_of, before <fn> sees it. A $( ) that runs a cd,
# a git command that writes, or gh is walked first, as the subshell it is
# (subst_cmds); <fn> then sees it emptied.
walk_commands() {
  dirs=("$2")
  vars=""
  olddir=""
  pushed=""
  prev=""
  ups=()
  walk_in "$1" 0 "$3"
}

# walk_in <command> <depth> <fn>: walk_commands, from subshell depth <depth>.
walk_in() {
  local _l _d2 _x _xs _b _k _t _v _sv _so _sp _spr d1 seg one cdir piped
  local -a _su
  while IFS= read -r _l <&3; do
    d1="${_l%%$'\036'*}"
    _l="${_l#*$'\036'}"
    _d2="${_l%%$'\036'*}"
    _l="${_l#*$'\036'}"
    piped="${_l%%$'\036'*}"
    seg="$(printf '%s' "${_l#*$'\036'}" | tr '\037' '\n')"
    d1=$((d1 + $2))
    _d2=$((_d2 + $2))
    cdir="$(dir_at "$d1")"
    case "$seg" in
      *"\$("*)
        _x="$(subst_cmds "$seg")"
        case "$_x" in
          *$'\035'*)
            seg="${_x%%$'\035'*}"
            _x="${_x#*$'\035'}"
            # a subshell: its cd, variables, pushd stack and pipes end with it
            _sv="$vars" _so="$olddir" _sp="$pushed" _spr="$prev"
            _su=(${ups[@]+"${ups[@]}"})
            while :; do
              _b="${_x%%$'\035'*}"
              walk_in "$_b" $((d1 + 1)) "$3"
              for _k in "${!dirs[@]}"; do
                if [ "$_k" -gt "$d1" ]; then unset "dirs[$_k]"; fi
              done
              [ "$_x" = "$_b" ] && break
              _x="${_x#*$'\035'}"
            done
            vars="$_sv" olddir="$_so" pushed="$_sp" prev="$_spr"
            ups=(${_su[@]+"${_su[@]}"})
            ;;
        esac
        ;;
    esac
    # each script handed to a shell (bash -c, eval, bash <<EOF, find -exec sh -c,
    # watch, flock -c, system() or shell() in Rscript -e or python -c, or for a
    # shell a pipe feeds, what the command before it writes): walked first, as the
    # subshell it is, from the folder this command runs in (inner_scripts). *sh*
    # covers shell( too.
    case "$seg" in
      *sh* | *eval* | *watch* | *flock* | *system*)
        _xs="$(inner_scripts c "$seg")"
        while [ -n "$_xs" ]; do
          _xs="${_xs#$'\035'}"
          _x="${_xs%%$'\035'*}"
          _xs="${_xs#"$_x"}"
          if [ "$_x" = $'\034' ]; then
            _x=""
            [ "$piped" = 1 ] && _x="$(inner_scripts f "$prev")"
          fi
          [ -n "$_x" ] || continue
          _sv="$vars" _so="$olddir" _sp="$pushed" _spr="$prev"
          _su=(${ups[@]+"${ups[@]}"})
          walk_in "$_x" $((d1 + 1)) "$3"
          for _k in "${!dirs[@]}"; do
            if [ "$_k" -gt "$d1" ]; then unset "dirs[$_k]"; fi
          done
          vars="$_sv" olddir="$_so" pushed="$_sp" prev="$_spr"
          ups=(${_su[@]+"${_su[@]}"})
        done
        ;;
    esac
    one=" $(printf '%s' "$seg" | tr -s '[:space:]' ' ')"
    # the commands a | feeds into this one: their output may be its message
    if [ "$piped" = 1 ]; then ups+=("$prev"); else ups=(); fi
    prev="$seg"
    # NAME=value: kept for the paths and messages of later commands. Its value may
    # itself run a command (out=$(git commit ...)), so <fn> still sees it.
    if [[ $one =~ $WK_SET ]]; then
      _k="${BASH_REMATCH[2]}"
      _v="${BASH_REMATCH[3]}"
      case "$_v" in \'*) _v="${_v#\'}" _v="${_v%\'}" ;; *) _v="${_v#\"}" _v="${_v%\"}" _v="$(expand_vars "$_v" "$cdir")" ;; esac
      vars="$vars$_k=$_v$WK_NL"
    fi
    if [[ $one =~ $WK_CD ]]; then
      _t="${BASH_REMATCH[6]# }"
      case "${BASH_REMATCH[3]}:$_t" in
        cd:) _t="${HOME:-}" ;;
        pushd:) _t="\$DIRSTACK" ;;
        *:-) _t="${olddir:-\$OLDPWD}" ;;
        *) _t="$(path_of "$_t" "$cdir")" ;;
      esac
      [ "${BASH_REMATCH[3]}" = pushd ] && pushed="$cdir$WK_NL$pushed"
      olddir="$cdir"
      dirs[d1]="$_t"
    elif [[ $one =~ $WK_POPD ]]; then
      _t="${pushed%%"$WK_NL"*}"
      pushed="${pushed#*"$WK_NL"}"
      olddir="$cdir"
      dirs[d1]="${_t:-\$DIRSTACK}"
    else
      "$3"
    fi
    # Leaving a subshell ends the cd made in it.
    for _k in "${!dirs[@]}"; do
      if [ "$_k" -gt "$_d2" ]; then unset "dirs[$_k]"; fi
    done
  done 3< <(split_commands "$1")
}

# lead_git <command>: <command> with a quoted "git" or 'git' (or gh) that starts
# it, after any of GIT_LEAD ({ "git", sudo "git", FOO=1 "git"), unquoted, as the
# shell runs it.
lead_git() {
  local re="^([[:space:]]*)$GIT_LEAD(\"(git|gh)\"|'(git|gh)')([[:space:]])"
  if [[ $1 =~ $re ]]; then
    printf '%s' "${BASH_REMATCH[1]}${BASH_REMATCH[2]}${BASH_REMATCH[6]}${BASH_REMATCH[7]}${BASH_REMATCH[8]}${1:${#BASH_REMATCH[0]}}"
  else
    printf '%s' "$1"
  fi
}

# git_calls <command>: each git add (or stage) or commit a command from
# split_commands runs, one per line, as written: found where the shell would run
# it, outside quotes ('...', "..." and $'...', masked first), and cut from the
# command at the same place; git commit-tree is not git commit. A quoted "git" or
# 'git' that starts the command is git (lead_git).
git_calls() {
  local s="$1"
  case "$s" in *[\"\']git[\"\']*) s="$(lead_git "$s")" ;; esac
  AIWF_RE="${GIT_AT}git$GIT_GOPTS +(add|stage|commit)([ ][^;|&]*|[;|&)]|\$)" awk '
    { s = s (NR > 1 ? "\n" : "") $0 }
    END {
      sq = "\047"; n = length(s); o = ""; r = ""; q = ""
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (q != "") {
          if (c == (q == "A" ? sq : q)) { q = ""; o = o c; r = r c; continue }
          if (q != sq && c == "\\") { o = o "__"; r = r substr(s, i, 2); i++; continue }
          o = o "_"; r = r (c == "\n" || c == "\t" ? " " : c); continue
        }
        if (c == "\n") break
        if (c == "\\") { o = o substr(s, i, 2); r = r substr(s, i, 2); i++; continue }
        if (c == "$" && substr(s, i + 1, 1) == sq) { q = "A"; o = o c sq; r = r c sq; i++; continue }
        if (c == sq || c == "\"") q = c
        if (c == "\t") c = " "
        o = o c; r = r c
      }
      m = " " o; r = " " r; re = ENVIRON["AIWF_RE"]
      while (match(m, re)) {
        print substr(r, RSTART, RLENGTH)
        m = substr(m, RSTART + RLENGTH); r = substr(r, RSTART + RLENGTH)
      }
    }' <<<"$s"
}

# inner_scripts <kind> <command>: the scripts a command from split_commands hands
# to a shell, each after a \035, with its quotes taken out ($'...' decoded). With c:
# the script of a shell's -c (bash -c '...', env sh -ec "...", bash -eo pipefail
# -c, find -exec sh -c), the words of an eval or a watch, the -c of a flock, the
# string of each system(...) or shell(...) in an Rscript -e or python -c (after
# prefixes such as sudo -u <user>, env, timeout 60 or systemd-run --user
# --scope), and the heredoc a shell
# reads (bash <<EOF, bash -s); a shell with neither reads stdin, and its script is
# \034. One per command, or one per find -exec. With f: what the command would feed a pipe, as
# near as can be told: its words after the first, unquoted, then its heredoc.
inner_scripts() {
  printf '%s' "$2" | awk -v kinds="$1" "$AWK_SH"'
    { s = s (NR > 1 ? "\n" : "") $0 }
    END {
      sq = "\047"; n = length(s); nw = 0; i = 1; body = ""; cl = n
      ## the words of the command line, up to its first line break outside quotes,
      ## $( ) and `...`; what follows is the body of its heredocs
      while (i <= n) {
        c = substr(s, i, 1)
        if (c == " " || c == "\t") { i++; continue }
        if (c == "\n") { body = substr(s, i + 1); cl = i - 1; break }
        j = i; q = ""
        while (j <= n) {
          d = substr(s, j, 1)
          if (q == sq) { if (d == sq) q = ""; j++; continue }
          if (d == "\\") { j += 2; continue }
          if (d == "$" && substr(s, j + 1, 1) == "(") { j = close_at(s, j); continue }
          if (d == "`") { j = tick_at(s, j); continue }
          if (q == "\"") { if (d == "\"") q = ""; j++; continue }
          if (d == sq || d == "\"") { q = d; j++; continue }
          if (d == " " || d == "\t" || d == "\n") break
          j++
        }
        w[++nw] = substr(s, i, j - i); i = j
      }
      if (kinds == "f") {
        e = ""
        for (m = 2; m <= nw; m++) if (w[m] !~ /^[0-9]*[<>]/) e = e " " unq(w[m])
        printf "%s\n%s", substr(e, 2), body
        exit
      }
      out = ""
      for (k = 1; k <= nw; k++) {
        if (index(w[k], "\"") || index(w[k], sq) || index(w[k], "$") || index(w[k], "`")) continue
        b = w[k]; sub(/.*\//, "", b)
        if (index(kinds, "c") && b ~ /^(ba|z|da|k)?sh$/) {
          m = k + 1; hc = 0; hs = 0
          while (m <= nw && w[m] ~ /^[-+]/) {
            if (w[m] ~ /^-[a-zA-Z]*c[a-zA-Z]*$/) hc = 1
            if (w[m] ~ /^-[a-zA-Z]*s[a-zA-Z]*$/) hs = 1
            ## -o and -O take a value, also last in a group (-eo pipefail), and so
            ## do --rcfile and --init-file
            if (w[m] ~ /^[-+][a-zA-Z]*[oO]$/ || w[m] ~ /^--(rcfile|init-file)$/) m++
            m++
          }
          if (hc && m <= nw) out = out "\035" unq(w[m])
          else if (!hc && (hs || m > nw || w[m] ~ /^[0-9]*[<>]/)) out = out "\035" (body != "" ? body : "\034")
          ## find runs one shell per -exec: go on after its \; or +
          while (m <= nw && w[m] != "\\;" && w[m] != "\";\"" && w[m] != sq ";" sq && w[m] != "+") m++
          if (m > nw) break
          k = m; continue
        }
        if (index(kinds, "c") && w[k] == "eval") {
          e = ""
          for (m = k + 1; m <= nw; m++) e = e " " unq(w[m])
          out = out "\035" substr(e, 2)
          break
        }
        ## a runner with only prefixes before it (env, sudo, nice, timeout,
        ## systemd-run, VAR=value ...): watch runs its words as a script, flock its
        ## -c, and Rscript (Rscript-4.6.1 too), R and python the string of each
        ## system(...) or shell(...) in their -e or -c
        if (index(kinds, "c") && b ~ /^(watch|flock|(Rscript|R)(-[0-9][0-9.]*)?|python[0-9.]*)$/ && pre_ok(k)) {
          if (b == "watch") {
            m = k + 1
            while (m <= nw && w[m] ~ /^-/) {
              if (w[m] ~ /^(-[a-zA-Z]*[nq]|--interval|--equexit)$/) m++
              m++
            }
            e = ""
            for (; m <= nw; m++) e = e " " unq(w[m])
            if (e != "") out = out "\035" substr(e, 2)
          } else if (b == "flock") {
            for (m = k + 1; m <= nw; m++) {
              if (w[m] ~ /^--command=/) { out = out "\035" unq(substr(w[m], 11)); break }
              if (m < nw && w[m] ~ /^(-c|--command)$/) { out = out "\035" unq(w[m + 1]); break }
            }
          } else {
            for (m = k + 1; m < nw; m++) {
              if (w[m] !~ /^-[ec]$/) continue
              e = unq(w[m + 1])
              while (match(e, /(system|shell)[ \t]*[(][ \t]*("([^"\\]|\\.)*"|\047[^\047]*\047)/)) {
                t = substr(e, RSTART, RLENGTH); sub(/^(system|shell)[ \t]*[(][ \t]*/, "", t)
                out = out "\035" unq(t); e = substr(e, RSTART + RLENGTH)
              }
            }
          }
          break
        }
      }
      printf "%s", out
    }
    ## pre_ok(k): only prefixes, their options and the value of an option
    ## (sudo -u me) stand before word k
    function pre_ok(k,   p) {
      for (p = 1; p < k; p++) {
        if (w[p] ~ /^(-.*|[A-Za-z_][A-Za-z0-9_]*=.*|[0-9.]+[smhd]?|env|sudo|nice|nohup|time|timeout|exec|command|stdbuf|systemd-run)$/) continue
        if (p > 1 && w[p - 1] ~ /^(-[a-zA-Z]|--[a-z-]+)$/) continue
        return 0
      }
      return 1
    }'
}

# git_text <command line>: the line as the guards that match git commands by
# pattern read it (guard-staging, guard-destructive, publishRequiresApproval): all
# of it as text, since quoted text, a heredoc or a script for another shell may run.
# A backslash line break joins its lines; other line breaks read as \036; (the
# \036 marks them for git_args), and \n or \t escapes ($'...') as ;. A space after each ; & | and $( so a command right after
# one starts a word (not after a backtick or a bare (, which a message's code
# span or aside also holds), spaces squeezed, and a space after the quote that
# opens a script of git or gh: for a shell (with its options: -c, -eo pipefail,
# -O extglob, --rcfile <file>, --login, --), eval, flock -c or --command[=], git
# submodule foreach, watch (-n 5, --interval 5), ssh <host>, system( or shell(
# (also system(\"git ...\") in a double-quoted script) ('git add .' read as
# ' git add .'), and any quote when the line pipes into a shell (sudo too); a grep
# pattern's quote is left alone. \git and a path to git or gh read as git or gh,
# and so does a quoted "git" or 'git' where a command starts (at the start, or
# after ; & | ( or `, and after any of GIT_LEAD: sudo "git"); git's global options
# and folder, and gh's -R or --repo (-Ro/r too), are taken out, so
# `git -C <dir> add -A` reads as `git add -A`; and git stage, git's other name for
# add, reads as git add. It starts and ends with a space.
git_text() {
  # a quoted variable as the pattern: bash 3.2 reads the backslash of $'\\\n' in a
  # pattern as an escape, and would join no lines
  local bn=$'\\\n' t pipe=""
  t=${1//"$bn"/ }
  t="${t//$'\n'/$'\036\n'}"
  local re='\|[[:space:]]*(sudo([[:space:]]+-[a-zA-Z]+([[:space:]]+[a-z_][a-z0-9_-]*)?)*[[:space:]]+)?(env[[:space:]]+)?([^[:space:]]*/)?(ba|z|da|k)?sh([[:space:]]|$)'
  [[ $t =~ $re ]] && pipe="s#( )([\$]?['\"])(git|gh) #\1\2 \3 #g"
  printf ' %s ' "$t" | tr '\n\t' '; ' | sed -E -e 's/\\[nt]/;/g' -e 's#([;&|]|[$][(])#\1 #g' |
    tr -s ' ' |
    sed -E -e "s#(^|[ /'\"])([bdkz]?a?sh)(( +[-+][a-zA-Z]*[oO] +[a-z_]+| +--(rcfile|init-file)( +|=)[^ ;&|'\"]+| +[-+][a-zA-Z]+| +--[a-z-]*)*) +([\$]?['\"])(git|gh) #\1\2\3 \7 \8 #g" \
      -e "s#(^|[ /'\"])(eval|flock( +[^ ;&|'\"]+)* +(-c|--command)|ssh( +[^ ;&|'\"]+)+) +([\$]?['\"])(git|gh) #\1\2 \6 \7 #g" \
      -e "s#(^|[ /'\"])(foreach( +--[a-z-]+)*|watch( +-[a-zA-Z]+[0-9.]*| +--[a-z-]+(=[0-9.]+)?| +[0-9.]+)*) +([\$]?['\"])(git|gh) #\1\2 \6 \7 #g" \
      -e "s#(^|[ /'\"])(flock( +[^ ;&|'\"]+)* +--command=)([\$]?['\"])(git|gh) #\1\2\4 \5 #g" \
      -e "s#(system|shell) ?[(] ?(\\\\?[\$]?['\"])(git|gh) #\1(\2 \3 #g" \
      -e "${pipe:-s#^##}" \
      -e "s#([ (\`])\\\\(git|gh) #\1\2 #g" \
      -e "s#(^ |[;&|(\`] ?)$GIT_LEAD\"(git|gh)\" #\1\2\5 #g" -e "s#(^ |[;&|(\`] ?)$GIT_LEAD'(git|gh)' #\1\2\5 #g" \
      -e "s#([ (\`])[^ ;&|'\"(\`]*/gh #\1gh #g" \
      -e "s#([ (\`])([^ ;&|'\"(\`]*/)?git${GIT_GOPTS}( |\$)#\1git #g" \
      -e "s#( git) +stage( |\$)#\1 add\2#g" \
      -e "s#( gh)( +((-R|--repo)( +|=)|-R)[^ ;&|]+)+( |\$)#\1 #g"
}

# git_args <before> <subcommands> <text>: for each git <subcommand> in <text>
# (git_text's line, its line breaks restored) with <before> (an awk regex) right
# before git and a word's end after the subcommand (git commit-tree is not git
# commit), a line holding its subcommand and its words, each followed by a \037
# (cw): unquoted, up to the end of its command -- an unquoted ; & | ) or line
# break, a # comment, or the quote that closes the script or message it sits in.
# A $( ) or backticks stay one word; a redirection (.>/dev/null, 2>&1) is left
# out, an empty word kept.
git_args() {
  printf '%s' "$3" | AIWF_RE="${1}git +($2)([^A-Za-z0-9_-]|\$)" awk "$AWK_SH"'
    { s = s (NR > 1 ? "\n" : "") $0 }
    END {
      gsub("\036; ", "\n", s)
      re = ENVIRON["AIWF_RE"]; t = s; gsub(/\n/, " ", t); off = 1; np = 0
      while (match(substr(t, off), re)) {
        p = off + RSTART - 1; p += index(substr(t, p, RLENGTH), "git") - 1
        PP[++np] = p; off = p + 3
      }
      if (np) cw(s, np, PP, RR)
      for (k = 1; k <= np; k++) { r = RR[k]; sub(/^[^\037]*\037/, "", r); print r }
    }'
}

# commit_all: reads a git commit's words after the subcommand, one a line, and
# succeeds when its options hold -a or --all, alone or in a group of short
# options (-qam), before any -- and not as the value of an option that takes one
# (-m, -F, -C, -c, -t, --author, --message or a shortening of it ...), so -m all
# and -mall are messages.
commit_all() {
  local w skip=""
  while IFS= read -r w; do
    if [ -n "$skip" ]; then
      skip=""
      continue
    fi
    case "$w" in
      --) return 1 ;;
      --all) return 0 ;;
      --file | --author | --date | --template | --reuse-message | --reedit-message | \
        --fixup | --squash | --cleanup | --trailer | --pathspec-from-file) skip=1 ;;
      --*) [[ $w =~ ^--(m(e(s(s(a(ge?)?)?)?)?)?|fil)$ ]] && skip=1 ;;
      -?*)
        [[ $w =~ ^-[ABDEG-RT-Zabd-ln-sv-z]*a ]] && return 0
        [[ $w =~ ^-[ABDEG-RT-Zabd-ln-sv-z]*[mFCct]$ ]] && skip=1
        ;;
    esac
  done
  return 1
}
