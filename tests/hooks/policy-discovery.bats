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

## The search climbs from the repo root only as far as $HOME. Above $HOME, or
## above a repo outside $HOME (/tmp, /var/tmp), another user could plant a file.

@test "a parent directory's policy is read for a repo nested under \$HOME" {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/proj/.claude" "$HOME/proj/packages/pkg"
  git -C "$HOME/proj/packages/pkg" init -q
  printf '%s\n' '{"publishRequiresApproval": true}' > "$HOME/proj/.claude/r-project-policy.json"
  export CLAUDE_PROJECT_DIR="$HOME/proj/packages/pkg"
  hook "$CORE/guard-policy.sh" "$(bash_payload 'git push')"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r '.hookSpecificOutput.permissionDecision')" = "ask" ]
}

@test "a policy file above \$HOME is not read" {
  export HOME="$BATS_TEST_TMPDIR/top/home"
  mkdir -p "$BATS_TEST_TMPDIR/top/.claude" "$HOME/proj"
  git -C "$HOME/proj" init -q
  printf '%s\n' '{"publishRequiresApproval": true}' > "$BATS_TEST_TMPDIR/top/.claude/r-project-policy.json"
  export CLAUDE_PROJECT_DIR="$HOME/proj"
  hook "$CORE/guard-policy.sh" "$(bash_payload 'git push')"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "outside \$HOME only the repo root is searched" {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME" "$BATS_TEST_TMPDIR/shared/.claude" "$BATS_TEST_TMPDIR/shared/proj"
  git -C "$BATS_TEST_TMPDIR/shared/proj" init -q
  printf '%s\n' '{"publishRequiresApproval": true}' > "$BATS_TEST_TMPDIR/shared/.claude/landis-ii-policy.json"
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/shared/proj"
  hook "$CORE/guard-policy.sh" "$(bash_payload 'git push')"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a policy file owned by another user is skipped" {
  [ "$(id -u)" -ne 0 ] || skip "root owns every file"
  with_policy '{}'
  ln -sf /etc/passwd "$CLAUDE_PROJECT_DIR/.claude/r-project-policy.json"
  run bash -c 'source "$1" && policy_file' _ "$CORE/_policy.sh"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}
