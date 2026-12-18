#!/usr/bin/env bash
# PreToolUse(Bash): stage explicit paths, never the whole tree.
#
# Multiple agent sessions routinely share one worktree. `git add -A` / `git add .`
# / `git commit -a` then sweeps in another session's half-finished work. One such
# commit recorded an unpushed submodule pointer and broke every node in a cluster.
set -uo pipefail
. "$(dirname "$0")/_policy.sh"

payload="$(cat)"
hook_once "$payload" "$(basename "$0")" || exit 0
cmd="$(jq -r '.tool_input.command // empty' <<<"$payload" 2>/dev/null)"
[ -z "$cmd" ] && exit 0
# The whole line as text (git_text): quotes, heredocs and scripts for another
# shell count, since they may run, and git's global options are taken out.
bad=""
n="$(git_text "$cmd")"
# each git add (or git stage), every word up to the end of its command, unquoted
# (git_args): -A or -u, alone, in a group (-fA, -vu) or shortened as git accepts
# it (--al, --upd), before any --; or a pathspec for the whole tree (. ./ :/ *)
while IFS=$'\037' read -r -a ws; do
  dd=""
  for w in ${ws[@]+"${ws[@]:1}"}; do
    case "$w" in
      . | ./ | :/ | \*) bad="git add ." ;;
    esac
    [ -n "$dd" ] && continue
    case "$w" in
      --) dd=1 ;;
      -A | --a | --al | --all) bad="git add -A" ;;
      -u | --up | --upd | --upda | --updat | --update) bad="git add -u" ;;
      --*) ;;
      -*A*) bad="git add -A" ;;
      -*u*) bad="git add -u" ;;
    esac
  done
done < <(git_args " " add "$n")
# -a among a commit's options, not in its message (commit_all)
while IFS= read -r l; do
  commit_all < <(tr '\037' '\n' <<<"${l#commit$'\037'}") && bad="git commit -a"
done < <(git_args " " commit "$n")
[ -z "$bad" ] && exit 0

deny "BLOCKED: '$bad' stages files this session did not touch.

More than one agent session may be working in this worktree, and the tree also
carries generated churn (renv.lock, _targets metadata, .Rproj.user, regenerated
man/*.Rd). Sweeping commits here have previously captured another session's
unpushed work and broken every node in a cluster.

Instead:
  git status --porcelain          # look first
  git add path/one.R path/two.R   # name every path you changed

If you genuinely need everything, list the paths explicitly after reviewing
'git status'. If the tree contains changes you did not make, ask the user before
staging them."
