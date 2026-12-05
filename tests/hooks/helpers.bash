# Shared helpers for the hook test suite.
#
# Every hook reads a Claude Code hook payload (JSON) on stdin and writes either
# nothing, or a JSON decision on stdout. These helpers build payloads and read the
# decision back, so each test states one command and one expected outcome.

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
CORE="$REPO_ROOT/plugins/r-project-core/scripts"
LANDIS="$REPO_ROOT/plugins/landis-ii-dev/scripts"
PKGDEV="$REPO_ROOT/plugins/r-package-dev/scripts"

# Hermetic by default: no policy file is reachable unless a test creates one.
isolate_project() {
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/project"
  mkdir -p "$CLAUDE_PROJECT_DIR"
}

# with_policy '<json>': a git repo carrying .claude/r-project-policy.json
with_policy() {
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/policy-project"
  mkdir -p "$CLAUDE_PROJECT_DIR/.claude"
  git -C "$CLAUDE_PROJECT_DIR" init -q
  printf '%s\n' "$1" > "$CLAUDE_PROJECT_DIR/.claude/r-project-policy.json"
}

# with_landis_policy '<json>': as with_policy, but writes .claude/landis-ii-policy.json
with_landis_policy() {
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/landis-project"
  mkdir -p "$CLAUDE_PROJECT_DIR/.claude"
  git -C "$CLAUDE_PROJECT_DIR" init -q
  printf '%s\n' "$1" > "$CLAUDE_PROJECT_DIR/.claude/landis-ii-policy.json"
}

bash_payload() {
  jq -nc --arg c "$1" '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}'
}

# write_payload <file_path> <content>
write_payload() {
  jq -nc --arg f "$1" --arg t "$2" '{hook_event_name: "PreToolUse", tool_name: "Write", tool_input: {file_path: $f, content: $t}}'
}

# tool_payload <tool_name>: e.g. an MCP tool call
tool_payload() {
  jq -nc --arg t "$1" '{hook_event_name: "PreToolUse", tool_name: $t, tool_input: {}}'
}

# spawn_sleep <var> <dir> <seconds> [argv0]: start `sleep <seconds>` in <dir> in the
# background, store its PID in <var>, and return once the process shows that command
# line. Until the forked child runs exec, its command line is the test shell's, so a
# hook's pgrep -f would miss it. The PID is stored first, so teardown can kill it even
# when the wait fails. With [argv0], the process shows as "<argv0> <seconds>": a
# stand-in for another command line.
spawn_sleep() {
  local i a0="${4:-sleep}"
  mkdir -p "$2"
  (cd "$2" && exec -a "$a0" sleep "$3") &
  printf -v "$1" '%s' "$!"
  for i in $(seq 50); do
    ps -o args= -p "${!1}" 2>/dev/null | grep -qF -- "$a0 $3" && return 0
    sleep 0.1
  done
  echo "process ${!1} never showed $a0 $3" >&2
  return 1
}

# hook <script> <payload>: run a hook the way Claude Code does
hook() {
  run "$1" <<<"$2"
}

# bash_hook <script> <command>
bash_hook() {
  hook "$1" "$(bash_payload "$2")"
}

decision() {
  if [ -z "$output" ]; then
    echo none
  else
    jq -r '.hookSpecificOutput.permissionDecision // "none"' <<<"$output"
  fi
}

reason() {
  jq -r '.hookSpecificOutput.permissionDecisionReason // empty' <<<"$output"
}

context() {
  jq -r '.hookSpecificOutput.additionalContext // empty' <<<"$output"
}
