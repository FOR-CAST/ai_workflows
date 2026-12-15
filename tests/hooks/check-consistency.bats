#!/usr/bin/env bats
#
# .github/scripts/check-consistency.sh, run on a copy of the plugins, the
# marketplace and the CI scripts.

load helpers

setup() {
  T="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$T/.github"
  cp -a "$REPO_ROOT/plugins" "$REPO_ROOT/.claude-plugin" "$T/"
  cp -a "$REPO_ROOT/.github/scripts" "$T/.github/"
  git -C "$T" init -q
  cd "$T"
}

@test "the copy passes" {
  run bash .github/scripts/check-consistency.sh
  [ "$status" -eq 0 ]
  [ "$output" = "consistency: OK" ]
}

@test "an old override prefix is reported at its file and line" {
  ## built in two pieces, so this file does not hold the prefix it tests
  old="FOR""CAST_"
  printf 'one\nexport %sHOST_PATTERNS=x\n' "$old" >notes.txt
  run env GITHUB_ACTIONS=true bash .github/scripts/check-consistency.sh
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error file=notes.txt,line=2::uses the old $old override prefix; use AI_WORKFLOWS_"* ]]
  run env -u GITHUB_ACTIONS bash .github/scripts/check-consistency.sh
  [ "$status" -eq 1 ]
  [[ "$output" == *"ERROR notes.txt:2: uses the old $old override prefix; use AI_WORKFLOWS_"* ]]
}

@test "a sync check that exits 1 without naming a file is a failure to check" {
  printf '#!/usr/bin/env bash\necho "sync: broken" >&2\nexit 1\n' >.github/scripts/sync-shared-hooks.sh
  run bash .github/scripts/check-consistency.sh
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not check the synced copies (exit 1): sync: broken"* ]]
}
