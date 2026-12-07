#!/usr/bin/env bats

load helpers

setup() {
  isolate_project
  G="$CORE/session-context.sh"
}

teardown() {
  [ -n "${FAKE_RUN_PID:-}" ] && kill "$FAKE_RUN_PID" 2>/dev/null
  [ -n "${OTHER_RUN_PID:-}" ] && kill "$OTHER_RUN_PID" 2>/dev/null
  return 0
}

@test "prints the host and says when no policy is present" {
  run "$G" </dev/null
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "^Host: $(hostname -s)"
  echo "$output" | grep -q 'No policy file (.claude/r-project-policy.json or .claude/landis-ii-policy.json) found'
}

@test "labels a listed control node" {
  with_policy "{\"controllerHosts\": [\"other\", \"$(hostname -s)\"]}"
  run "$G" </dev/null
  echo "$output" | grep -q 'CONTROL NODE'
}

@test "lists long-running processes with their command lines" {
  with_policy '{"longRunPatterns": ["sleep 3002"]}'
  spawn_sleep FAKE_RUN_PID "$BATS_TEST_TMPDIR" 3002
  run "$G" </dev/null
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "^$FAKE_RUN_PID .*sleep 3002"
}

@test "does not list a shell wrapper or a read-only tool that names a run" {
  with_policy '{"longRunPatterns": ["landis_3002"]}'
  spawn_sleep FAKE_RUN_PID "$BATS_TEST_TMPDIR" 3002 \
    "/bin/bash -c source $HOME/.claude/shell-snapshots/snapshot-bash-1-x.sh && eval 'landis_3002'"
  spawn_sleep OTHER_RUN_PID "$BATS_TEST_TMPDIR" 3002 "gh run watch 1 landis_3002"
  run "$G" </dev/null
  [ "$status" -eq 0 ]
  ! echo "$output" | grep -qE "^($FAKE_RUN_PID|$OTHER_RUN_PID) "
}

@test "labels each run with its project, and in an renv project only its own runs block installs" {
  [ -d /proc ] || skip "needs /proc to tell projects apart"
  with_policy '{"longRunPatterns": ["sleep 3002"]}'
  mkdir -p "$CLAUDE_PROJECT_DIR/renv" "$BATS_TEST_TMPDIR/other"
  echo '{}' > "$CLAUDE_PROJECT_DIR/renv.lock"
  : > "$CLAUDE_PROJECT_DIR/renv/activate.R"
  git -C "$BATS_TEST_TMPDIR/other" init -q
  spawn_sleep FAKE_RUN_PID "$CLAUDE_PROJECT_DIR" 3002
  spawn_sleep OTHER_RUN_PID "$BATS_TEST_TMPDIR/other" 3002
  run "$G" </dev/null
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "^$FAKE_RUN_PID .*this project.*sleep 3002"
  echo "$output" | grep -q "^$OTHER_RUN_PID .*other: other.*sleep 3002"
  echo "$output" | grep -q 'while a run of THIS project is live'
}

# path_without <tool>: a PATH holding every command on the current PATH but <tool>.
path_without() {
  local bin="$BATS_TEST_TMPDIR/path-without-$1" d f
  mkdir -p "$bin"
  local IFS=:
  for d in $PATH; do
    for f in "$d"/*; do
      [ -x "$f" ] && [ "${f##*/}" != "$1" ] && [ ! -e "$bin/${f##*/}" ] && ln -s "$f" "$bin/${f##*/}"
    done
  done
  echo "$bin"
}

@test "warns when jq is missing, because every guard then allows everything" {
  run env PATH="$(path_without jq)" "$G" </dev/null
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'jq not found'
}

@test "no jq warning when jq is installed" {
  run "$G" </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" != *"jq not found"* ]]
}

@test "states the root-cause rule and names the skill that carries it" {
  run "$G" </dev/null
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'root-cause-fixes'
  echo "$output" | grep -q 'file:line'
  echo "$output" | grep -q 'issues and PRs'
  echo "$output" | grep -q 'already open or merged'
  echo "$output" | grep -qF 'if your branch lacks a merged fix, offer to move the branch onto it.'
}

@test "states the review rule and names the skill that carries it" {
  run "$G" </dev/null
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF 'skill: r-code-review:change-review'
  echo "$output" | grep -q '/code-review high'
}

@test "does not abort when USER is unset" {
  run env -u USER "$G" </dev/null
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '^Git:\|No policy file (.claude/r-project-policy.json or .claude/landis-ii-policy.json) found'
}

@test "names an old-prefix override that is still set, and its new name" {
  # the old prefix is built in two pieces, as check-consistency.sh asks
  old="FOR""CAST_HOST_PATTERNS"
  run env "$old=nodeone" "$G" </dev/null
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF "WARNING: $old is set but no longer read; set AI_WORKFLOWS_HOST_PATTERNS instead."
  run "$G" </dev/null
  [[ "$output" != *"no longer read"* ]]
}
