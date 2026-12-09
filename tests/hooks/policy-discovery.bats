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

## The search climbs from the repo root, but reads only a file you own: in a
## shared folder above the repo (/tmp, /var/tmp), another user could plant one.

@test "a nested repo reads its parent project's policy, also outside \$HOME" {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME" "$BATS_TEST_TMPDIR/wt/proj/.claude" "$BATS_TEST_TMPDIR/wt/proj/packages/pkg"
  git -C "$BATS_TEST_TMPDIR/wt/proj/packages/pkg" init -q
  printf '%s\n' '{"publishRequiresApproval": true}' > "$BATS_TEST_TMPDIR/wt/proj/.claude/r-project-policy.json"
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/wt/proj/packages/pkg"
  hook "$CORE/guard-policy.sh" "$(bash_payload 'git push')"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r '.hookSpecificOutput.permissionDecision')" = "ask" ]
}

@test "a policy file you do not own is skipped" {
  [ "$(id -u)" -ne 0 ] || skip "root owns every file"
  with_policy '{}'
  ln -sf /etc/passwd "$CLAUDE_PROJECT_DIR/.claude/r-project-policy.json"
  run bash -c 'source "$1" && policy_file' _ "$CORE/_policy.sh"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "after a file you do not own, the next one you own is read" {
  [ "$(id -u)" -ne 0 ] || skip "root owns every file"
  with_landis_policy '{"publishRequiresApproval": true}'
  ln -sf /etc/passwd "$CLAUDE_PROJECT_DIR/.claude/r-project-policy.json"
  hook "$CORE/guard-policy.sh" "$(bash_payload 'git push')"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r '.hookSpecificOutput.permissionDecision')" = "ask" ]
}

@test "a link you own to a policy file you own is read" {
  with_policy '{}'
  printf '%s\n' '{"publishRequiresApproval": true}' > "$BATS_TEST_TMPDIR/shared-policy.json"
  ln -sf "$BATS_TEST_TMPDIR/shared-policy.json" "$CLAUDE_PROJECT_DIR/.claude/r-project-policy.json"
  hook "$CORE/guard-policy.sh" "$(bash_payload 'git push')"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r '.hookSpecificOutput.permissionDecision')" = "ask" ]
}

@test "session start lists a policy file it skipped, with its owner" {
  [ "$(id -u)" -ne 0 ] || skip "root owns every file"
  with_policy '{}'
  ln -sf /etc/passwd "$CLAUDE_PROJECT_DIR/.claude/r-project-policy.json"
  run "$CORE/session-context.sh" </dev/null
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'Ignored policy files'
  echo "$output" | grep -qF '/.claude/r-project-policy.json (owner root)'
}
