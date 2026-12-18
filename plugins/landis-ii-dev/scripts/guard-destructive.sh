#!/usr/bin/env bash
# PreToolUse(Bash) guardrail.
#   deny   -> the command destroys uncommitted work, rewrites shared history,
#             or bypasses a verification gate. There is always a safe variant.
#   advise -> the command is legitimate but has bitten this codebase before;
#             pass a note to Claude without blocking.
# Contract: JSON decision on stdout, exit 0 always. Never block on hook error.
set -uo pipefail
. "$(dirname "$0")/_policy.sh"

payload="$(cat)"
hook_once "$payload" "$(basename "$0")" || exit 0
cmd="$(printf '%s' "$payload" | jq -r '.tool_input.command // empty' 2>/dev/null)"
[ -z "$cmd" ] && exit 0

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

# The whole line as text (git_text): quotes, heredocs and scripts for another
# shell count, since they may run, and git's global options are taken out, so
# `git -C <dir> reset --hard` matches.
n="$(git_text "$cmd")"
# Portable word boundary for grep -E (see _policy.sh); use only at a pattern's end.
B='([^[:alnum:]_]|$)'
# what may stand before a git that runs, for reset, checkout and restore (an awk
# regex): not a letter, digit, _ . or -, so a quote counts (os.system('git reset --hard'))
G='(^|[^A-Za-z0-9_.-])'

## ---------- deny: destroys uncommitted work ----------
reset_msg="BLOCKED: 'git reset --hard' irreversibly discards uncommitted work. Use 'git stash push -m <why>' (recoverable) or reset specific paths. If the user explicitly asked to throw the changes away, say so and ask them to run it themselves."
tree_msg="BLOCKED: whole-tree checkout/restore discards every uncommitted edit. Restore named paths instead: 'git restore <path>'."
# The text `git reset --hard` anywhere in the line, as on main, and `git checkout`
# or `git restore` of . ./ or :/ (after -- or not) right before a quote, bracket
# or comma: a git string another program runs matches however its quote ends
# (system("git reset --hard", intern = TRUE), os.system("git checkout -- .") in a
# heredoc). A tree followed by a space is left to the words below
# (git restore . --staged only unstages).
grep -Eq 'git +reset +--hard([^[:alnum:]_-]|$)' <<<"$n" && deny "$reset_msg"
grep -Eq 'git +(checkout|restore)( +--)? +(\.|\./|:/)([^[:alnum:]_./ -]|$)' <<<"$n" && deny "$tree_msg"
# --hard among the reset's words (git_args: -q --hard, HEAD~1 --hard, "--hard"),
# or shortened as git accepts it (--h, --ha, --har)
while IFS=$'\037' read -r -a ws; do
  for w in ${ws[@]+"${ws[@]:1}"}; do
    case "$w" in
      --h | --ha | --har | --hard) deny "$reset_msg" ;;
    esac
  done
done < <(git_args "$G" reset "$n")
# A checkout or restore of the whole tree: . ./ or :/ as a word, wherever it
# stands among the options. `git restore .Rprofile` names one file, and
# `git restore --staged .` without --worktree only unstages.
while IFS=$'\037' read -r -a ws; do
  sub="${ws[0]}"
  tree="" staged="" wt=""
  for w in ${ws[@]+"${ws[@]:1}"}; do
    case "$w" in
      . | ./ | :/) tree=1 ;;
      --st | --sta | --stag | --stage | --staged) staged=1 ;;
      --w | --wo | --wor | --work | --workt | --worktr | --worktre | --worktree) wt=1 ;;
      --*) ;;
      -?*)
        # a group of short options; -s takes the rest as its value
        w="${w#-}"
        w="${w%%s*}"
        case "$w" in *S*) staged=1 ;; esac
        case "$w" in *W*) wt=1 ;; esac
        ;;
    esac
  done
  [ -n "$tree" ] || continue
  [ "$sub" = restore ] && [ -n "$staged" ] && [ -z "$wt" ] && continue
  deny "$tree_msg"
done < <(git_args "$G" 'checkout|restore' "$n")

grep -Eq 'git +clean +([^;|&]*-[a-zA-Z]*f|[^;|&]*--force)' <<<"$n" && \
  deny "BLOCKED: 'git clean -fd*' deletes untracked files. Research projects routinely keep multi-GB caches, inputs/ and outputs/ untracked, and they are not cheaply reproducible. Run 'git clean -nd' first and show the user what would go."

grep -Eq " git +branch +([^;|&]* )?(-[a-zA-Z]*D[a-zA-Z]*|--delete +--force|--force +--delete|-d +-f|-f +-d)$B" <<<"$n" && \
  deny "BLOCKED: 'git branch -D' deletes a branch even when its commits exist nowhere else. Use 'git branch -d <branch>', which refuses unless the branch is merged. If it refuses, show the user 'git log --oneline <upstream>..<branch>' and let them decide."

grep -Eq " git +worktree +remove +([^;|&]* )?(--force|-[a-zA-Z]*f[a-zA-Z]*)$B" <<<"$n" && \
  deny "BLOCKED: 'git worktree remove --force' deletes the worktree's uncommitted and untracked files, and another session may be working in it. Run 'git -C <worktree> status --short' first, then 'git worktree remove <worktree>', which refuses while the worktree is dirty."

## ---------- deny: rewrites shared history ----------
# each push, its own words up to the end of its command (git_args; after a space,
# as on a line that only quotes a push it is not one): --force or -f, alone or in
# a group of short options, which turns off a --force-with-lease given with it;
# or a +refspec without --force-with-lease. --force-if-includes does nothing
# without a lease.
while IFS=$'\037' read -r -a ws; do
  bare="" plus="" lease=""
  for w in ${ws[@]+"${ws[@]:1}"}; do
    case "$w" in
      --force) bare=1 ;;
      --force-with-lease*) lease=1 ;;
      --no-force-with-lease) lease="" ;;
      --*) ;;
      -*f*) bare=1 ;;
      +?*) plus=1 ;;
    esac
  done
  if [ -n "$bare" ] || { [ -n "$plus" ] && [ -z "$lease" ]; }; then
    deny "BLOCKED: a force push without a lease can erase a collaborator's commits. --force or -f also turns off a --force-with-lease given with it. Use 'git push --force-with-lease' on its own."
  fi
done < <(git_args " " push "$n")

## ---------- deny: bypasses a verification gate ----------
grep -Eq 'git +(commit|merge|push) [^;|&]*--no-verify' <<<"$n" && \
  deny "BLOCKED: '--no-verify' skips the pre-commit hooks that keep formatting and generated docs in sync. Fix the hook failure rather than bypassing it."

## ---------- deny: environment / provenance destruction ----------
grep -Eq 'rm +-[a-zA-Z]*r[a-zA-Z]*[^;|&]*(renv/library|renv\.lock)' <<<"$n" && \
  deny "BLOCKED: removing the renv library or lockfile destroys the reproducible environment. Use 'renv::restore()' or 'renv::rebuild()'."

grep -Eq 'git +submodule +(deinit|foreach[^;|&]*reset)' <<<"$n" && \
  deny "BLOCKED: forcible submodule operations silently move submodule pointers. Inspect with 'git submodule status' and move one module at a time."

## ---------- advise: legitimate but historically costly ----------
## (whole-tree staging is handled by guard-staging.sh)

grep -Eq 'git +checkout +-b|git +switch +-c' <<<"$n" && \
  advise "NOTE: creating a branch here. Confirm the base branch is current ('git fetch && git status') before branching."

exit 0
