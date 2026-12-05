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
