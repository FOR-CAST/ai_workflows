#!/usr/bin/env bats

load helpers

setup() {
  isolate_project
  export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"
  G="$CORE/guard-staging.sh"
  LOCKS="$XDG_RUNTIME_DIR/claude-hook-once-$(id -u)"
}

# id_payload <session> <tool_use_id> <command>
id_payload() {
  jq -nc --arg s "$1" --arg t "$2" --arg c "$3" \
    '{session_id: $s, tool_use_id: $t, hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}'
}

# backdate <path> <seconds>: set the mtime of <path> to <seconds> ago (GNU or BSD date).
backdate() {
  local t stamp
  t=$(($(date +%s) - $2))
  stamp="$(date -d "@$t" +%Y%m%d%H%M.%S 2>/dev/null || date -r "$t" +%Y%m%d%H%M.%S)"
  touch -t "$stamp" "$1"
}

@test "a second copy with the same tool_use_id stays silent" {
  p="$(id_payload s1 t1 'git add -A')"
  hook "$G" "$p"
  [ "$(decision)" = deny ]
  hook "$G" "$p"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "landis-ii-dev's byte-identical copy stays silent after r-project-core's" {
  cmp -s "$G" "$LANDIS/guard-staging.sh"
  p="$(id_payload s1 t1 'git add -A')"
  hook "$G" "$p"
  [ "$(decision)" = deny ]
  hook "$LANDIS/guard-staging.sh" "$p"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "two copies that differ both decide" {
  D="$BATS_TEST_TMPDIR/other-plugin"
  mkdir -p "$D"
  cp "$CORE/_policy.sh" "$CORE/guard-staging.sh" "$D/"
  printf '# a later release\n' >>"$D/guard-staging.sh"
  p="$(id_payload s1 t1 'git add -A')"
  hook "$G" "$p"
  [ "$(decision)" = deny ]
  hook "$D/guard-staging.sh" "$p"
  [ "$(decision)" = deny ]
}

@test "different tool_use_ids both act" {
  hook "$G" "$(id_payload s1 t1 'git add -A')"
  [ "$(decision)" = deny ]
  hook "$G" "$(id_payload s1 t2 'git add -A')"
  [ "$(decision)" = deny ]
}

@test "a lock that cannot be created does not silence the guard" {
  [ "$(id -u)" -ne 0 ] || skip "root ignores directory permissions"
  d="$LOCKS/s1"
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

@test "session-start: copies either side of a minute boundary print once" {
  p='{"session_id":"s1","source":"startup"}'
  stub="$BATS_TEST_TMPDIR/stub"
  mkdir -p "$stub"
  printf '#!/bin/sh\necho 202601011259\n' >"$stub/date"
  chmod +x "$stub/date"
  run env PATH="$stub:$PATH" "$CORE/session-context.sh" <<<"$p"
  [[ "$output" == *"Host:"* ]]
  printf '#!/bin/sh\necho 202601011300\n' >"$stub/date"
  run env PATH="$stub:$PATH" "$CORE/session-context.sh" <<<"$p"
  [[ "$output" != *"Host:"* ]]
}

@test "session-start: a copy starting 40 seconds after the first stays silent" {
  p='{"session_id":"s1","source":"startup"}'
  hook "$CORE/session-context.sh" "$p"
  [[ "$output" == *"Host:"* ]]
  backdate "$LOCKS/s1/session-shared-startup.1" 40
  hook "$CORE/session-context.sh" "$p"
  [[ "$output" != *"Host:"* ]]
  [ ! -e "$LOCKS/s1/session-shared-startup.2" ]
}

@test "session-start: a later compact in the same session prints again" {
  p='{"session_id":"s1","source":"compact"}'
  hook "$CORE/session-context.sh" "$p"
  [[ "$output" == *"Host:"* ]]
  touch -t 202001010000 "$LOCKS/s1/session-shared-compact.1"
  hook "$CORE/session-context.sh" "$p"
  [[ "$output" == *"Host:"* ]]
  hook "$CORE/session-context.sh" "$p"
  [[ "$output" != *"Host:"* ]]
}
