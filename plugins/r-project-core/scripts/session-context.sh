#!/usr/bin/env bash
# SessionStart: surface the shared-machine state that determines what is safe to do.
#
# Three of the most costly recorded mistakes -- running heavy compute on a control
# node, signalling another project's process, and staging a concurrent session's
# work -- all happen because this information was not visible at the moment it
# mattered. Print it once, up front, and label what is NOT ours.
#
# stdout on SessionStart is added to the model's context.
set -uo pipefail
. "$(dirname "$0")/_policy.sh"

payload="$(cat)"
root="$(repo_root)"
source_name="$(jq -r '.source // empty' <<<"$payload" 2>/dev/null)"
if hook_once "$payload" "session-shared-${source_name:-none}"; then
  session_shared_lines r-project-core
fi

# --- how defects get fixed --------------------------------------------------
# A workaround at the call site leaves the defect for the next caller. The rule is
# stated here, every session, because it is broken mid-task, before any skill loads.
echo
echo "Fixing a defect: name the root cause as file:line before proposing a fix, and search the"
echo "owning repo's issues and PRs first. Where a fix is already open or merged, test or review it"
echo "rather than writing a second; if your branch lacks a merged fix, offer to move the branch onto it."
echo "Otherwise fix it where it lives -- in the package, with a regression test, not in the calling"
echo "script."
echo "A second workaround for one symptom means stop and find the cause (skill: root-cause-fixes)."

# --- how finished work gets reviewed ----------------------------------------
# The author of a change judges it against what they meant; a fresh reviewer reads
# the project's record. Stated here because the step is skipped at the moment of
# committing, when no skill is loaded.
echo
echo "Finished a feature, fix or refactor: before reporting it done or committing, run"
echo "/code-review high and an intent review on it (skill: r-code-review:change-review)."

# --- long-running work that is NOT ours -------------------------------------
pats="$(policy_list '.longRunPatterns' | paste -sd'|' -)"
[ -z "$pats" ] && pats='tar_make|DEoptim|spades|landis|Omniscape|julia'
procs="$(list_procs "$pats" "${USER:-$(id -un)}" | head -8)"
if [ -n "$procs" ]; then
  echo
  echo "### Long-running processes already on this host -- NOT STARTED BY THIS SESSION"
  echo '```'
  while IFS= read -r line; do
    pid="${line%% *}"
    et="$(ps -o etime= -p "$pid" 2>/dev/null | tr -d ' ')"
    proc_in_repo "$pid" "$root"
    case $? in
      0) where="this project" ;;
      1) d="$(readlink -f "/proc/$pid/cwd" 2>/dev/null)"
         if [ -n "$d" ]; then where="other: $(basename "$(git_root "$d")")"; else where="project ?"; fi ;;
      *) where="project ?" ;;
    esac
    printf '%s  [running %s; %s]  %s\n' "$pid" "${et:-?}" "$where" "$(printf '%s' "${line#* }" | cut -c1-100)"
  done <<< "$procs"
  echo '```'
  echo "Do NOT signal, kill, or docker-stop any of these."
  if renv_project "$root"; then
    echo "Do not install packages or sync nodes while a run of THIS project is live -- that"
    echo "swaps its library out from under it. Runs in other projects load their own renv"
    echo "libraries and do not block that, except renv::purge and renv::rebuild, which"
    echo "rewrite the shared renv cache."
  else
    echo "Do not install packages or sync nodes while they run: this repo has no renv"
    echo "library, so installs go to a library they may share."
  fi
fi

# --- containers / screens ---------------------------------------------------
if command -v docker >/dev/null 2>&1; then
  dc="$(docker ps --format '{{.Names}} ({{.Status}})' 2>/dev/null | head -5)"
  [ -n "$dc" ] && { echo; echo "Containers running (NOT yours): $(printf '%s' "$dc" | paste -sd'; ' -)"; }
fi
sc="$(screen -ls 2>/dev/null | grep -cE '^[[:space:]]+[0-9]+\.' || true)"
[ "${sc:-0}" -gt 0 ] && echo "Detached screen sessions: ${sc} (\`screen -ls\` to inspect; do not quit ones you did not start)"

# --- worktree state ---------------------------------------------------------
# git searching up from the session's folder takes no folder that is itself a git
# directory for its repo (_policy.sh); a bare repo the session opened in is read with
# --git-dir, and only when git reports it bare (no working tree to run filters on).
GS=()
if git -C "$root" rev-parse --git-dir >/dev/null 2>&1; then
  GS=(git -c core.fsmonitor=false -C "$root")
elif [ "$(git --git-dir="$root" rev-parse --is-bare-repository 2>/dev/null)" = true ]; then
  GS=(git -c core.fsmonitor=false --git-dir="$root")
fi
if [ "${#GS[@]}" -gt 0 ]; then
  echo
  branch="$("${GS[@]}" branch --show-current 2>/dev/null)"; [ -z "$branch" ] && branch="(detached or unborn)"
  dirty="$("${GS[@]}" status --porcelain 2>/dev/null | head -12)"
  echo "Git: branch \`${branch}\`"
  if [ -n "$dirty" ]; then
    echo
    echo "### Uncommitted changes present BEFORE this session started"
    echo '```'
    printf '%s\n' "$dirty"
    echo '```'
    echo "Another session or the user may own these. Stage explicit paths only; ask"
    echo "before committing anything you did not change."
  fi
  subs="$("${GS[@]}" submodule status 2>/dev/null | grep -cE '^[+-]' || true)"
  [ "${subs:-0}" -gt 0 ] && echo "WARNING: ${subs} submodule pointer(s) differ from the recorded SHA (\`git submodule status\`)."
fi

exit 0
