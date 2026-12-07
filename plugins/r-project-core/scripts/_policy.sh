#!/usr/bin/env bash
# Shared helper: locate and read the per-project policy file.
#
# These guardrails ship the MECHANISM; each repo declares its own POLICY, because
# the corpus contains genuine, deliberate contradictions between projects (air
# format is mandatory in most repos and forbidden in a few; R is pinned to
# different versions; some projects use renv exclusively and others do not).
# Hardcoding either side would be wrong somewhere.
#
# Policy file, searched upward from $CLAUDE_PROJECT_DIR then cwd:
#   .claude/r-project-policy.json, or .claude/landis-ii-policy.json
# (the r-project name wins when a directory holds both).
# Every key is optional; an absent file means "no opinion", and only the
# universally-safe guards stay active.

# Canonical repo root. Repos here are reachable under more than one path (parts of
# ~/GitHub are symlinks into other directories), so identifying a repo by the raw
# cwd string gives different answers depending on which path the session was opened
# from -- and a policy lookup, an air opt-out, or a control-node check would then
# silently disagree with itself. Always resolve through git, then readlink -f.
repo_root() {
  git_root "${CLAUDE_PROJECT_DIR:-$PWD}"
}

# git_root <dir>: canonical root of the repo holding <dir> (or <dir> itself).
git_root() {
  local top
  top="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" || top="$1"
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

policy_file() {
  local d
  d="$(repo_root)"
  while [ "$d" != "/" ] && [ -n "$d" ]; do
    local n
    for n in r-project-policy.json landis-ii-policy.json; do
      [ -f "$d/.claude/$n" ] && { printf '%s' "$d/.claude/$n"; return 0; }
    done
    d="$(dirname "$d")"
  done
  return 1
}

# policy_name: the policy file to name in a message: .claude/<name> when one
# exists, else both accepted names.
policy_name() {
  local f
  if f="$(policy_file)"; then
    printf '.claude/%s' "$(basename "$f")"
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
# named for the session, the tool call and the guard; only the first mkdir wins.
# A SessionStart payload has no tool_use_id, so a key starting "session-shared-"
# locks by session and key alone (the caller puts the source and the minute in it).
# No lock, so act, when jq is missing, the payload is empty or not JSON, or it has
# no session_id, or neither a tool_use_id nor a session-shared key. Act too when the
# lock mkdir fails and the lock does not exist (a full or read-only disk): only a
# lock another copy holds makes this copy stand down.
hook_once() {
  local payload="$1" key="$2" sid tid base name
  command -v jq >/dev/null 2>&1 || return 0
  sid="$(jq -r '.session_id // empty' <<<"$payload" 2>/dev/null)" || return 0
  [ -n "$sid" ] || return 0
  case "$key" in
    session-shared-*) name="$key" ;;
    *)
      tid="$(jq -r '.tool_use_id // empty' <<<"$payload" 2>/dev/null)" || return 0
      [ -n "$tid" ] || return 0
      name="${tid}-${key}"
      ;;
  esac
  # ids become path parts: refuse anything that could leave the lock directory
  case "$sid$name" in */* | *..*) return 0 ;; esac
  base="${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/claude-hook-once-$(id -u)"
  mkdir -p "$base" 2>/dev/null && chmod 700 "$base" 2>/dev/null || return 0
  find "$base" -mindepth 1 -maxdepth 1 -type d -mmin +1440 -exec rm -rf {} + 2>/dev/null
  mkdir -p "$base/$sid" 2>/dev/null || return 0
  mkdir "$base/$sid/$name" 2>/dev/null || [ ! -d "$base/$sid/$name" ]
}

# session_shared_lines <skill>: the SessionStart lines every plugin that ships a
# session script would otherwise print twice: host, jq warning, role, policy
# status. <skill> is the project-policy skill to name when there is no policy file.
session_shared_lines() {
  local host root pf role c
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
  if [ -n "$pf" ]; then
    echo
    echo "Project policy (${pf#"$root"/}):"
    jq -r 'to_entries[] | "  - \(.key): \(.value|tostring)"' "$pf" 2>/dev/null
  else
    echo
    echo "No policy file (.claude/r-project-policy.json or .claude/landis-ii-policy.json) found -- policy-driven guards are inactive."
    echo "Run /$1 to create one."
  fi
}
