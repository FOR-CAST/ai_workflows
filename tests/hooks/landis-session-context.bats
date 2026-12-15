#!/usr/bin/env bats
#
# landis-ii-dev session-context.sh: names the LANDIS-II rules in a LANDIS-II repo,
# lists its portability findings, points R projects that run LANDIS-II at the
# defect-analysis skill, and prints nothing elsewhere.

load helpers

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  G="$LANDIS/session-context.sh"
  R="$BATS_TEST_TMPDIR/ext"
  make_landis_repo "$R"
  export CLAUDE_PROJECT_DIR="$R"
  export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR"
  PAYLOAD='{"session_id":"s1","source":"startup"}'
}

@test "a LANDIS-II repo gets the rules line" {
  run "$G" <<<"$PAYLOAD"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF 'LANDIS-II repo. Before a fix: search the repo'"'"'s issues and PRs, open and closed, for it (skill: landis-ii-dev:upstream-pr).'
  echo "$output" | grep -qF 'Where a fix is already open or merged, build and test it rather than writing a second.'
  echo "$output" | grep -qF '(skill: landis-ii-dev:tests-and-ci-first)'
  echo "$output" | grep -qF '(skill: landis-ii-dev:change-review)'
  echo "$output" | grep -qF 'Posting upstream: skills landis-ii-dev:upstream-issue, landis-ii-dev:upstream-pr.'
  echo "$output" | grep -q "^Host: "
  echo "$output" | grep -qF 'landis-ii-dev:project-policy'
  ! echo "$output" | grep -qF 'Below the minimum standard'
}

@test "portability findings are listed under the minimum-standard heading" {
  printf '<Project Sdk="Microsoft.NET.Sdk">\n  <ItemGroup>\n    <Reference Include="X">\n      <HintPath>C:\\LANDIS\\X.dll</HintPath>\n    </Reference>\n  </ItemGroup>\n</Project>\n' >"$R/src/Extra.csproj"
  git -C "$R" add src/Extra.csproj
  run "$G" <<<"$PAYLOAD"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF 'Below the minimum standard (skill: landis-ii-dev:tests-and-ci-first):'
  echo "$output" | grep -q 'src/Extra.csproj:4: hintpath-absolute:'
}

@test "nothing prints in a plain repo" {
  P="$BATS_TEST_TMPDIR/plain"
  mkdir -p "$P"
  git -C "$P" init -q
  export CLAUDE_PROJECT_DIR="$P"
  run "$G" <<<"$PAYLOAD"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "an R project that enables r-landis-ii gets the defect-analysis line" {
  P="$BATS_TEST_TMPDIR/rproj"
  mkdir -p "$P/.claude"
  git -C "$P" init -q
  export CLAUDE_PROJECT_DIR="$P"
  echo '{"enabledPlugins":{"r-landis-ii@ai-workflows":true}}' >"$P/.claude/settings.local.json"
  run "$G" <<<"$PAYLOAD"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF 'A LANDIS-II run that looks wrong: skill landis-ii-dev:defect-analysis before any workaround.'
  ! echo "$output" | grep -qF 'LANDIS-II repo.'
  # an R project is sent to r-project-core's policy skill, which writes the R keys
  echo "$output" | grep -qF 'Run /r-project-core:project-policy to create one.'
  ! echo "$output" | grep -qF 'landis-ii-dev:project-policy'
  # a later file that sets it false switches the line off
  echo '{"enabledPlugins":{"r-landis-ii@ai-workflows":false}}' >"$P/.claude/settings.local.json"
  mkdir -p "$HOME/.claude"
  echo '{"enabledPlugins":{"r-landis-ii@ai-workflows":true}}' >"$HOME/.claude/settings.json"
  run "$G" <<<'{"session_id":"s2","source":"startup"}'
  [ -z "$output" ]
}

@test "the shared block prints once across this script and r-project-core's" {
  run bash -c '{ "$1" <<<"$3"; "$2" <<<"$3"; }' _ "$G" "$CORE/session-context.sh" "$PAYLOAD"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -c '^Host:')" -eq 1 ]
  echo "$output" | grep -qF 'LANDIS-II repo.'
  echo "$output" | grep -qF 'Run /landis-ii-dev:project-policy to create one.'
}

@test "when r-project-core's copy runs first, it names landis-ii-dev's policy skill" {
  mkdir -p "$HOME/.claude"
  echo '{"enabledPlugins":{"landis-ii-dev@ai-workflows":true}}' >"$HOME/.claude/settings.json"
  run bash -c '{ "$1" <<<"$3"; "$2" <<<"$3"; }' _ "$CORE/session-context.sh" "$G" "$PAYLOAD"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -c '^Host:')" -eq 1 ]
  echo "$output" | grep -qF 'LANDIS-II repo.'
  echo "$output" | grep -qF 'Run /landis-ii-dev:project-policy to create one.'
  ! echo "$output" | grep -qF 'r-project-core:project-policy'
  ! echo "$output" | grep -qF 'not enabled here'
}

@test "r-project-core alone in a LANDIS-II repo says the policy skill needs landis-ii-dev" {
  run "$CORE/session-context.sh" <<<"$PAYLOAD"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF 'Run /landis-ii-dev:project-policy to create one. It comes with the landis-ii-dev plugin, which is not enabled here.'
  # enabled through r-bundle-landis, which depends on it: no note
  mkdir -p "$R/.claude"
  echo '{"enabledPlugins":{"r-bundle-landis@ai-workflows":true}}' >"$R/.claude/settings.json"
  run "$CORE/session-context.sh" <<<'{"session_id":"s2","source":"startup"}'
  echo "$output" | grep -qF 'Run /landis-ii-dev:project-policy to create one.'
  ! echo "$output" | grep -qF 'not enabled here'
}

@test "an R project that enables r-bundle-landis in its tracked settings.json gets the defect-analysis line" {
  P="$BATS_TEST_TMPDIR/rproj"
  mkdir -p "$P/.claude"
  git -C "$P" init -q
  export CLAUDE_PROJECT_DIR="$P"
  echo '{"enabledPlugins":{"r-bundle-landis@ai-workflows":true}}' >"$P/.claude/settings.json"
  run "$G" <<<"$PAYLOAD"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF 'A LANDIS-II run that looks wrong: skill landis-ii-dev:defect-analysis before any workaround.'
}

@test "with HOME unset, an R project that enables r-landis-ii still gets its line" {
  P="$BATS_TEST_TMPDIR/rproj"
  mkdir -p "$P/.claude"
  git -C "$P" init -q
  export CLAUDE_PROJECT_DIR="$P"
  echo '{"enabledPlugins":{"r-landis-ii@ai-workflows":true}}' >"$P/.claude/settings.local.json"
  run env -u HOME "$G" <<<"$PAYLOAD"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF 'A LANDIS-II run that looks wrong: skill landis-ii-dev:defect-analysis before any workaround.'
}

@test "without jq, a LANDIS-II repo still gets the jq warning and the rules line" {
  run env PATH="$(path_without jq)" "$G" <<<"$PAYLOAD"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF 'jq not found'
  echo "$output" | grep -qF 'LANDIS-II repo.'
}

@test "a payload without a session id still gets the shared block" {
  run "$G" <<<'{"source":"startup"}'
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '^Host:'
  echo "$output" | grep -qF 'LANDIS-II repo.'
}
