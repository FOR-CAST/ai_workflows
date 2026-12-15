#!/usr/bin/env bats

load helpers
bats_require_minimum_version 1.5.0 # run !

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

@test "sync --check changes nothing; a plain run restores a changed copy and a lost exec bit" {
  copy_plugins
  root="$BATS_TEST_TMPDIR/root"
  c="$root/plugins/landis-ii-dev/scripts/guard-mcp.sh"
  x="$root/plugins/landis-ii-dev/scripts/guard-staging.sh"
  printf '#\n' >>"$c"
  chmod a-x "$x"
  cp "$c" "$BATS_TEST_TMPDIR/changed"
  run "$SYNC" --check --root "$root"
  [ "$status" -eq 1 ]
  [[ "$output" == *plugins/landis-ii-dev/scripts/guard-mcp.sh* ]]
  [[ "$output" == *plugins/landis-ii-dev/scripts/guard-staging.sh* ]]
  cmp "$c" "$BATS_TEST_TMPDIR/changed"
  [ ! -x "$x" ]
  run "$SYNC" --root "$root"
  [ "$status" -eq 0 ]
  [[ "$output" == *"synced plugins/landis-ii-dev/scripts/guard-mcp.sh"* ]]
  cmp "$c" "$REPO_ROOT/plugins/r-project-core/scripts/guard-mcp.sh"
  [ -x "$x" ]
  run "$SYNC" --check --root "$root"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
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
  [[ "$output" == *"could not check the synced copies"* ]]
  [[ "$output" == *guard-mcp.sh* ]]
}

## tests-and-ci-first's scan reference embeds portability-scan.sh between two
## marker lines.
REF=plugins/landis-ii-dev/skills/tests-and-ci-first/references/portability-scan.md

# copy_plugins: a copy of plugins/ under $BATS_TEST_TMPDIR/root
copy_plugins() {
  mkdir -p "$BATS_TEST_TMPDIR/root/plugins"
  cp -a "$REPO_ROOT/plugins/." "$BATS_TEST_TMPDIR/root/plugins/"
}

@test "sync writes the scan into the scan reference's block" {
  copy_plugins
  r="$BATS_TEST_TMPDIR/root/$REF"
  ## empty the block, keeping both marker lines
  awk '$0 == "# <<< portability-scan.sh" { skip = 0 } !skip { print }
       $0 == "# >>> portability-scan.sh" { skip = 1 }' "$r" >"$r.new"
  mv "$r.new" "$r"
  run ! cmp -s "$r" "$REPO_ROOT/$REF"
  run "$SYNC" --root "$BATS_TEST_TMPDIR/root"
  [ "$status" -eq 0 ]
  [[ "$output" == *"synced $REF (portability-scan.sh block)"* ]]
  cmp "$r" "$REPO_ROOT/$REF"
  run "$SYNC" --check --root "$BATS_TEST_TMPDIR/root"
  [ "$status" -eq 0 ]
}

@test "sync --check fails when the block differs from the scan by one byte" {
  copy_plugins
  r="$BATS_TEST_TMPDIR/root/$REF"
  ## the first line in the block is the scan's shebang: change one letter
  awk 'p { sub(/bash$/, "Bash") } { print; p = ($0 == "# >>> portability-scan.sh") }' "$r" >"$r.new"
  mv "$r.new" "$r"
  [ "$(wc -c <"$r")" -eq "$(wc -c <"$REPO_ROOT/$REF")" ]
  [ "$(cmp -l "$r" "$REPO_ROOT/$REF" | wc -l)" -eq 1 ]
  run "$SYNC" --check --root "$BATS_TEST_TMPDIR/root"
  [ "$status" -eq 1 ]
  [ "$output" = "$REF" ]
  ## --check left the changed byte in place
  [ "$(cmp -l "$r" "$REPO_ROOT/$REF" | wc -l)" -eq 1 ]
}

@test "sync --check exits 2 when a block's end marker is missing" {
  copy_plugins
  r="$BATS_TEST_TMPDIR/root/$REF"
  grep -vxF '# <<< portability-scan.sh' "$r" >"$r.new"
  mv "$r.new" "$r"
  run "$SYNC" --check --root "$BATS_TEST_TMPDIR/root"
  [ "$status" -eq 2 ]
  [[ "$output" == *"needs one '# >>> portability-scan.sh' line"* ]]
}
