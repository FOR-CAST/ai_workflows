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
