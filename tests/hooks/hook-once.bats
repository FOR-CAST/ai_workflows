#!/usr/bin/env bats

load helpers

setup() {
  isolate_project
  export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"
  export HOOK_ONCE_NOW=202601010000
  G="$CORE/guard-staging.sh"
}

# id_payload <session> <tool_use_id> <command>
id_payload() {
  jq -nc --arg s "$1" --arg t "$2" --arg c "$3" \
    '{session_id: $s, tool_use_id: $t, hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}'
}

@test "a second copy with the same tool_use_id stays silent" {
  p="$(id_payload s1 t1 'git add -A')"
  hook "$G" "$p"
  [ "$(decision)" = deny ]
  hook "$G" "$p"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "different tool_use_ids both act" {
  hook "$G" "$(id_payload s1 t1 'git add -A')"
  [ "$(decision)" = deny ]
  hook "$G" "$(id_payload s1 t2 'git add -A')"
  [ "$(decision)" = deny ]
}

@test "a lock that cannot be created does not silence the guard" {
  [ "$(id -u)" -ne 0 ] || skip "root ignores directory permissions"
  d="$XDG_RUNTIME_DIR/claude-hook-once-$(id -u)/s1"
  mkdir -p "$d"
  chmod 500 "$d"
  hook "$G" "$(id_payload s1 t1 'git add -A')"
  chmod 700 "$d"
  [ "$(decision)" = deny ]
}

@test "a payload without ids always acts" {
  bash_hook "$G" 'git add -A'
  [ "$(decision)" = deny ]
  bash_hook "$G" 'git add -A'
  [ "$(decision)" = deny ]
}

@test "session-start shared lines print once per session and source" {
  p='{"session_id":"s1","source":"startup"}'
  hook "$CORE/session-context.sh" "$p"
  [[ "$output" == *"Host:"* ]]
  hook "$CORE/session-context.sh" "$p"
  [[ "$output" != *"Host:"* ]]
}
