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
  echo "$output" | grep -q 'Ignored policy files above the repo'
  echo "$output" | grep -qF '/up/.claude/r-project-policy.json (owner root)'
}
