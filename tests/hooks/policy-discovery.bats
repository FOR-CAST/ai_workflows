#!/usr/bin/env bats

load helpers

@test "reads .claude/landis-ii-policy.json" {
  with_landis_policy '{"publishRequiresApproval": true}'
  hook "$CORE/guard-policy.sh" "$(bash_payload 'git push')"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r '.hookSpecificOutput.permissionDecision')" = "ask" ]
}

@test "prefers r-project-policy.json when both exist" {
  with_policy '{"publishRequiresApproval": false}'
  printf '%s\n' '{"publishRequiresApproval": true}' > "$CLAUDE_PROJECT_DIR/.claude/landis-ii-policy.json"
  hook "$CORE/guard-policy.sh" "$(bash_payload 'git push')"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "messages name the policy file that was read" {
  with_landis_policy '{"noAirFormat": true}'
  hook "$CORE/guard-policy.sh" "$(bash_payload 'air format .')"
  [ "$status" -eq 0 ]
  echo "$output" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -q 'landis-ii-policy.json'
}

## The search climbs from the repo root. Inside the repo any policy file is read;
## above it, only one you own: in a shared folder (/tmp, /var/tmp) another user
## could plant one.

# up_project: a repo at $BATS_TEST_TMPDIR/up/proj, and an empty .claude/ above it.
up_project() {
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/up/proj"
  mkdir -p "$BATS_TEST_TMPDIR/up/.claude" "$CLAUDE_PROJECT_DIR"
  git -C "$CLAUDE_PROJECT_DIR" init -q
}

@test "a nested repo reads its parent project's policy" {
  mkdir -p "$BATS_TEST_TMPDIR/wt/proj/.claude" "$BATS_TEST_TMPDIR/wt/proj/packages/pkg"
  git -C "$BATS_TEST_TMPDIR/wt/proj/packages/pkg" init -q
  printf '%s\n' '{"publishRequiresApproval": true}' > "$BATS_TEST_TMPDIR/wt/proj/.claude/r-project-policy.json"
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/wt/proj/packages/pkg"
  hook "$CORE/guard-policy.sh" "$(bash_payload 'git push')"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r '.hookSpecificOutput.permissionDecision')" = "ask" ]
}

@test "inside the repo, a policy file is read whoever owns it" {
  with_policy '{}'
  ln -sf /etc/passwd "$CLAUDE_PROJECT_DIR/.claude/r-project-policy.json"
  run bash -c 'source "$1" && policy_file' _ "$CORE/_policy.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == */policy-project/.claude/r-project-policy.json ]]
}

@test "above the repo, a policy file you do not own is skipped" {
  [ "$(id -u)" -ne 0 ] || skip "root owns every file"
  up_project
  ln -sf /etc/passwd "$BATS_TEST_TMPDIR/up/.claude/r-project-policy.json"
  run bash -c 'source "$1" && policy_file' _ "$CORE/_policy.sh"
  [[ "$output" != */up/.claude/r-project-policy.json ]]
}

@test "above the repo, after a file you do not own, the next one you own is read" {
  [ "$(id -u)" -ne 0 ] || skip "root owns every file"
  up_project
  ln -sf /etc/passwd "$BATS_TEST_TMPDIR/up/.claude/r-project-policy.json"
  printf '%s\n' '{"publishRequiresApproval": true}' > "$BATS_TEST_TMPDIR/up/.claude/landis-ii-policy.json"
  hook "$CORE/guard-policy.sh" "$(bash_payload 'git push')"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r '.hookSpecificOutput.permissionDecision')" = "ask" ]
}

@test "above the repo, a link you own to a policy file you own is read" {
  up_project
  printf '%s\n' '{"publishRequiresApproval": true}' > "$BATS_TEST_TMPDIR/shared-policy.json"
  ln -sf "$BATS_TEST_TMPDIR/shared-policy.json" "$BATS_TEST_TMPDIR/up/.claude/r-project-policy.json"
  hook "$CORE/guard-policy.sh" "$(bash_payload 'git push')"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r '.hookSpecificOutput.permissionDecision')" = "ask" ]
}

@test "above the repo, a policy file in a .claude folder you do not own is skipped" {
  [ "$(id -u)" -eq 0 ] || skip "needs root, to give the folder to another user"
  up_project
  printf '%s\n' '{"publishRequiresApproval": true}' > "$BATS_TEST_TMPDIR/up/.claude/r-project-policy.json"
  chown 65534 "$BATS_TEST_TMPDIR/up/.claude"
  run bash -c 'source "$1" && policy_file' _ "$CORE/_policy.sh"
  [[ "$output" != */up/.claude/r-project-policy.json ]]
  run "$CORE/session-context.sh" </dev/null
  echo "$output" | grep -qE '/up/\.claude/r-project-policy\.json \(owner (nobody|65534)\)'
}

@test "above the repo, a .claude link you do not own is skipped, even to a folder you own" {
  [ "$(id -u)" -eq 0 ] || skip "needs root, to give the link to another user"
  up_project
  mkdir "$BATS_TEST_TMPDIR/mine"
  printf '%s\n' '{"publishRequiresApproval": true}' > "$BATS_TEST_TMPDIR/mine/r-project-policy.json"
  rmdir "$BATS_TEST_TMPDIR/up/.claude"
  ln -s "$BATS_TEST_TMPDIR/mine" "$BATS_TEST_TMPDIR/up/.claude"
  # lchown: uutils chown -h changes the folder the link names, not the link
  perl -MPOSIX -e 'POSIX::lchown(65534, -1, $ARGV[0]) or die "$!\n"' "$BATS_TEST_TMPDIR/up/.claude"
  [ -n "$(find "$BATS_TEST_TMPDIR/up/.claude" -maxdepth 0 -user 65534)" ]
  [ -n "$(find "$BATS_TEST_TMPDIR/mine" -maxdepth 0 -user 0)" ]
  run bash -c 'source "$1" && policy_file' _ "$CORE/_policy.sh"
  [[ "$output" != */up/.claude/r-project-policy.json ]]
  run "$CORE/session-context.sh" </dev/null
  echo "$output" | grep -qE '/up/\.claude/r-project-policy\.json \(owner (nobody|65534)\)'
}

@test "session start lists a policy file it skipped above the repo, with its owner" {
  [ "$(id -u)" -ne 0 ] || skip "root owns every file"
  up_project
  ln -sf /etc/passwd "$BATS_TEST_TMPDIR/up/.claude/r-project-policy.json"
  run "$CORE/session-context.sh" </dev/null
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'Ignored policy files outside the repo'
  echo "$output" | grep -qF '/up/.claude/r-project-policy.json (owner root)'
}

## A linked worktree of a repo has no copy of a gitignored policy file, so it reads
## the main checkout's: one repo, one policy.

# wt_project: a repo at $BATS_TEST_TMPDIR/main with a gitignored policy file and one
# commit, and a linked worktree of it at $BATS_TEST_TMPDIR/elsewhere/wt.
wt_project() {
  local m="$BATS_TEST_TMPDIR/main"
  mkdir -p "$m/.claude" "$BATS_TEST_TMPDIR/elsewhere"
  git -C "$m" init -q
  git -C "$m" config user.email t@example.com
  git -C "$m" config user.name Test
  printf '.claude/\n' > "$m/.gitignore"
  git -C "$m" add .gitignore
  git -C "$m" commit -qm init
  printf '%s\n' "$1" > "$m/.claude/r-project-policy.json"
  git -C "$m" worktree add -q "$BATS_TEST_TMPDIR/elsewhere/wt"
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/elsewhere/wt"
}

@test "a linked worktree reads the main checkout's policy" {
  wt_project '{"publishRequiresApproval": true}'
  hook "$CORE/guard-policy.sh" "$(bash_payload 'git push')"
  [ "$(echo "$output" | jq -r '.hookSpecificOutput.permissionDecision')" = "ask" ]
  run bash -c 'source "$1" && policy_file' _ "$CORE/_policy.sh"
  [[ "$output" == */main/.claude/r-project-policy.json ]]
}

@test "a linked worktree's own policy file wins over the main checkout's" {
  wt_project '{"publishRequiresApproval": true}'
  mkdir -p "$CLAUDE_PROJECT_DIR/.claude"
  printf '%s\n' '{"publishRequiresApproval": false}' > "$CLAUDE_PROJECT_DIR/.claude/r-project-policy.json"
  hook "$CORE/guard-policy.sh" "$(bash_payload 'git push')"
  [ -z "$output" ]
}

@test "a linked worktree skips a main-checkout policy file you do not own, and says so" {
  [ "$(id -u)" -ne 0 ] || skip "root owns every file"
  wt_project '{}'
  ln -sf /etc/passwd "$BATS_TEST_TMPDIR/main/.claude/r-project-policy.json"
  run bash -c 'source "$1" && policy_file' _ "$CORE/_policy.sh"
  [[ "$output" != */main/.claude/r-project-policy.json ]]
  run bash -c 'source "$1" && policy_ignored' _ "$CORE/_policy.sh"
  [[ "$output" == */main/.claude/r-project-policy.json*"(owner root)"* ]]
}

@test "a worktree inside its main checkout lists a skipped policy file once" {
  [ "$(id -u)" -ne 0 ] || skip "root owns every file"
  wt_project '{}'
  ln -sf /etc/passwd "$BATS_TEST_TMPDIR/main/.claude/r-project-policy.json"
  git -C "$BATS_TEST_TMPDIR/main" worktree add -q "$BATS_TEST_TMPDIR/main/.worktrees/x"
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/main/.worktrees/x"
  run bash -c 'source "$1" && policy_ignored' _ "$CORE/_policy.sh"
  [ "$(printf '%s\n' "$output" | grep -c 'main/.claude/r-project-policy.json')" -eq 1 ]
  run "$CORE/session-context.sh" </dev/null
  echo "$output" | grep -q 'Ignored policy files outside the repo'
}

@test "the main checkout's policy is read before one above the worktree" {
  wt_project '{"publishRequiresApproval": true}'
  mkdir -p "$BATS_TEST_TMPDIR/elsewhere/.claude"
  printf '%s\n' '{"publishRequiresApproval": false}' > "$BATS_TEST_TMPDIR/elsewhere/.claude/r-project-policy.json"
  run bash -c 'source "$1" && policy_file' _ "$CORE/_policy.sh"
  [[ "$output" == */main/.claude/r-project-policy.json ]]
  run bash -c 'source "$1" && policy_ignored' _ "$CORE/_policy.sh"
  [ -z "$output" ]
}

@test "a policy above the main checkout is read in a worktree elsewhere" {
  [ "$(id -u)" -ne 0 ] || skip "root owns every file"
  local m="$BATS_TEST_TMPDIR/up/main"
  mkdir -p "$m" "$BATS_TEST_TMPDIR/up/.claude" "$BATS_TEST_TMPDIR/elsewhere"
  git -C "$m" init -q
  git -C "$m" -c user.email=t@example.com -c user.name=Test commit -q --allow-empty -m init
  git -C "$m" worktree add -q "$BATS_TEST_TMPDIR/elsewhere/wt"
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/elsewhere/wt"
  printf '%s\n' '{"publishRequiresApproval": true}' > "$BATS_TEST_TMPDIR/up/.claude/r-project-policy.json"
  run bash -c 'source "$1" && policy_file' _ "$CORE/_policy.sh"
  [[ "$output" == */up/.claude/r-project-policy.json ]]
  # one you do not own there is skipped, and listed
  ln -sf /etc/passwd "$BATS_TEST_TMPDIR/up/.claude/r-project-policy.json"
  run bash -c 'source "$1" && policy_file' _ "$CORE/_policy.sh"
  [ -z "$output" ]
  run bash -c 'source "$1" && policy_ignored' _ "$CORE/_policy.sh"
  [[ "$output" == */up/.claude/r-project-policy.json*"(owner root)"* ]]
}

# sub_project: a repo at $BATS_TEST_TMPDIR/super with a gitignored policy file, a
# submodule of it at modules/mod, and a linked worktree of the submodule at
# $BATS_TEST_TMPDIR/super.worktrees/mod-x.
sub_project() {
  local s="$BATS_TEST_TMPDIR/super" src="$BATS_TEST_TMPDIR/src"
  mkdir -p "$s/.claude" "$src"
  for r in "$s" "$src"; do
    git -C "$r" init -q
    git -C "$r" config user.email t@example.com
    git -C "$r" config user.name Test
  done
  printf 'x\n' > "$src/f.R"
  git -C "$src" add f.R
  git -C "$src" commit -qm init
  printf '.claude/\n' > "$s/.gitignore"
  git -C "$s" add .gitignore
  git -C "$s" commit -qm init
  git -C "$s" -c protocol.file.allow=always submodule add -q "$src" modules/mod
  git -C "$s" commit -qm sub
  printf '%s\n' "$1" > "$s/.claude/r-project-policy.json"
  git -C "$s/modules/mod" worktree add -q -b x "$BATS_TEST_TMPDIR/super.worktrees/mod-x"
}

@test "a linked worktree of a submodule reads what the submodule in place reads" {
  sub_project '{"publishRequiresApproval": true}'
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/super/modules/mod"
  run bash -c 'source "$1" && policy_file' _ "$CORE/_policy.sh"
  [[ "$output" == */super/.claude/r-project-policy.json ]]
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/super.worktrees/mod-x"
  run bash -c 'source "$1" && policy_file' _ "$CORE/_policy.sh"
  [[ "$output" == */super/.claude/r-project-policy.json ]]
  hook "$CORE/guard-policy.sh" "$(bash_payload 'git push')"
  [ "$(echo "$output" | jq -r '.hookSpecificOutput.permissionDecision')" = "ask" ]
}

@test "a submodule of a linked worktree reads what that worktree reads" {
  sub_project '{"publishRequiresApproval": true}'
  W="$BATS_TEST_TMPDIR/super-wt"
  git -C "$BATS_TEST_TMPDIR/super" worktree add -q "$W" 2>/dev/null
  git -C "$W" -c protocol.file.allow=always submodule update --init -q 2>/dev/null
  export CLAUDE_PROJECT_DIR="$W/modules/mod"
  run bash -c 'source "$1" && policy_file' _ "$CORE/_policy.sh"
  [[ "$output" == */super/.claude/r-project-policy.json ]]
  hook "$CORE/guard-policy.sh" "$(bash_payload 'git push')"
  [ "$(echo "$output" | jq -r '.hookSpecificOutput.permissionDecision')" = "ask" ]
}

@test "a submodule of a linked worktree reads the nearest policy first, as in the main checkout" {
  sub_project '{"publishRequiresApproval": true}'
  W="$BATS_TEST_TMPDIR/super-wt"
  git -C "$BATS_TEST_TMPDIR/super" worktree add -q "$W" 2>/dev/null
  git -C "$W" -c protocol.file.allow=always submodule update --init -q 2>/dev/null
  for r in "$BATS_TEST_TMPDIR/super" "$W"; do
    mkdir -p "$r/modules/.claude"
    printf '%s\n' '{"noAirFormat": true}' > "$r/modules/.claude/r-project-policy.json"
    export CLAUDE_PROJECT_DIR="$r/modules/mod"
    run bash -c 'source "$1" && policy_file' _ "$CORE/_policy.sh"
    [[ "$output" == */"${r##*/}"/modules/.claude/r-project-policy.json ]] || { echo "in $r: $output"; return 1; }
  done
}

@test "a skipped policy file is listed for a submodule of a linked worktree" {
  [ "$(id -u)" -ne 0 ] || skip "root owns every file"
  sub_project '{"publishRequiresApproval": true}'
  ln -sf /etc/passwd "$BATS_TEST_TMPDIR/super/.claude/r-project-policy.json"
  W="$BATS_TEST_TMPDIR/super-wt"
  git -C "$BATS_TEST_TMPDIR/super" worktree add -q "$W" 2>/dev/null
  git -C "$W" -c protocol.file.allow=always submodule update --init -q 2>/dev/null
  export CLAUDE_PROJECT_DIR="$W/modules/mod"
  run bash -c 'source "$1" && policy_ignored' _ "$CORE/_policy.sh"
  [ "$(printf '%s\n' "$output" | grep -c 'super/.claude/r-project-policy.json')" -eq 1 ]
}

@test "a policy file above both a worktree and its main checkout is listed once" {
  [ "$(id -u)" -ne 0 ] || skip "root owns every file"
  local c="$BATS_TEST_TMPDIR/common"
  mkdir -p "$c/main" "$c/.claude"
  git -C "$c/main" init -q
  git -C "$c/main" -c user.email=t@example.com -c user.name=Test commit -q --allow-empty -m init
  git -C "$c/main" worktree add -q "$c/wt"
  ln -sf /etc/passwd "$c/.claude/r-project-policy.json"
  export CLAUDE_PROJECT_DIR="$c/wt"
  run bash -c 'source "$1" && policy_ignored' _ "$CORE/_policy.sh"
  [ "$(printf '%s\n' "$output" | grep -c 'common/.claude/r-project-policy.json')" -eq 1 ]
}

@test "the superproject lookup runs none of the superproject's fsmonitor" {
  sub_project '{"publishRequiresApproval": true}'
  rm "$BATS_TEST_TMPDIR/super/.claude/r-project-policy.json"
  printf '#!/bin/sh\ntouch "%s"\n' "$BATS_TEST_TMPDIR/fsmonitor-ran" > "$BATS_TEST_TMPDIR/fsmon"
  chmod +x "$BATS_TEST_TMPDIR/fsmon"
  git -C "$BATS_TEST_TMPDIR/super" config core.fsmonitor "$BATS_TEST_TMPDIR/fsmon"
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/super/modules/mod"
  for f in policy_file policy_ignored; do
    run bash -c 'source "$1" && "$2"' _ "$CORE/_policy.sh" "$f"
    [ ! -e "$BATS_TEST_TMPDIR/fsmonitor-ran" ] || { echo "ran in $f"; return 1; }
  done
}

@test "a worktree's messages give the path of the main checkout's policy file" {
  with_landis_policy '{"noAirFormat": true}'
  git -C "$CLAUDE_PROJECT_DIR" -c user.email=t@example.com -c user.name=Test commit -q --allow-empty -m init
  git -C "$CLAUDE_PROJECT_DIR" worktree add -q "$BATS_TEST_TMPDIR/wt"
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/wt"
  hook "$CORE/guard-policy.sh" "$(bash_payload 'air format .')"
  [[ "$(reason)" == *"/landis-project/.claude/landis-ii-policy.json"* ]]
}

@test "git_top refuses a folder that is itself a git directory, and finds a repo above a folder" {
  in_git_dir_lookalike '{}'
  run bash -c 'source "$1" && git_top "$2"' _ "$CORE/_policy.sh" "$E"
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  mkdir -p "$E/S/sub"
  run bash -c 'source "$1" && git_top "$2"' _ "$CORE/_policy.sh" "$E/S/sub"
  [ "$status" -eq 0 ]
  [ "$output" = "$(git -C "$E/S" rev-parse --show-toplevel)" ]
}

@test "policy_repo is the repo holding the policy file's folder, and no git-directory lookalike" {
  in_git_dir_lookalike '{}'
  run bash -c 'source "$1" && policy_repo' _ "$CORE/_policy.sh"
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  up_project
  printf '{}\n' > "$BATS_TEST_TMPDIR/up/.claude/r-project-policy.json"
  git -C "$BATS_TEST_TMPDIR/up" init -q
  run bash -c 'source "$1" && policy_repo' _ "$CORE/_policy.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "$(git -C "$BATS_TEST_TMPDIR/up" rev-parse --show-toplevel)" ]
}

@test "the guards' git refuses bare repos found by search, and keeps config already in the environment" {
  run env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.probe GIT_CONFIG_VALUE_0=kept \
    bash -c 'source "$1" && git config core.probe && git config safe.bareRepository' _ "$CORE/_policy.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'kept\nexplicit')" ]
}
