#!/usr/bin/env bats

load helpers

setup() {
  isolate_project
  SYNC="$REPO_ROOT/.github/scripts/sync-shared-hooks.sh"
}

@test "landis copies run from their own directory" {
  bash_hook "$LANDIS/guard-staging.sh" 'git add -A'
  [ "$(decision)" = deny ]
}

@test "sync --check passes on the tree" {
  run "$SYNC" --check
  [ "$status" -eq 0 ]
}

@test "sync --check fails on a changed copy" {
  mkdir -p "$BATS_TEST_TMPDIR/root/plugins"
  cp -a "$REPO_ROOT/plugins/." "$BATS_TEST_TMPDIR/root/plugins/"
  printf '#\n' >> "$BATS_TEST_TMPDIR/root/plugins/landis-ii-dev/scripts/guard-mcp.sh"
  run "$SYNC" --check --root "$BATS_TEST_TMPDIR/root"
  [ "$status" -eq 1 ]
  [[ "$output" == *guard-mcp.sh* ]]
}

@test "sync --check exits 2 and names a missing source file" {
  mkdir -p "$BATS_TEST_TMPDIR/root/plugins"
  cp -a "$REPO_ROOT/plugins/." "$BATS_TEST_TMPDIR/root/plugins/"
  rm "$BATS_TEST_TMPDIR/root/plugins/r-project-core/scripts/guard-mcp.sh"
  run "$SYNC" --check --root "$BATS_TEST_TMPDIR/root"
  [ "$status" -eq 2 ]
  [[ "$output" == *guard-mcp.sh* ]]
}

@test "check-consistency fails when the guard sync cannot run" {
  T="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$T/.github"
  cp -a "$REPO_ROOT/plugins" "$T/"
  cp -a "$REPO_ROOT/.github/scripts" "$T/.github/"
  cp -a "$REPO_ROOT/.claude-plugin" "$T/"
  rm "$T/plugins/r-project-core/scripts/guard-mcp.sh"
  git -C "$T" init -q
  git -C "$T" add -A
  cd "$T"
  run bash .github/scripts/check-consistency.sh
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not check the guard copies"* ]]
  [[ "$output" == *guard-mcp.sh* ]]
}
