#!/usr/bin/env bats

load helpers

setup() {
  isolate_project
  G="$CORE/guard-destructive.sh"
}

@test "git reset --hard is denied" {
  bash_hook "$G" 'git reset --hard HEAD~1'
  [ "$status" -eq 0 ]
  [ "$(decision)" = deny ]
}

@test "extra whitespace does not evade a deny" {
  bash_hook "$G" 'git   reset    --hard'
  [ "$(decision)" = deny ]
}

@test "whole-tree restore is denied, a named path is not" {
  for c in 'git restore .' 'git checkout -- .' 'git checkout .' 'git restore ./' 'git restore . && ls' \
    'git restore -- .' 'git restore --worktree .' 'git restore --source=HEAD .' 'git checkout HEAD -- .' \
    'git restore --staged --worktree .' 'git restore -SW .'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  for c in 'git restore R/fit.R' 'git restore .Rprofile' 'git checkout -- .lintr' 'git checkout .github/x.yml' \
    'git restore --staged .' 'git restore -S .'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = none ] || { echo "denied: $c"; return 1; }
  done
}

@test "a destructive git command a shell runs is denied, and one a message names" {
  for c in "bash -c 'git reset --hard'" 'ssh node "cd repo && git clean -fdx"' 'echo "$(git branch -D x)"' \
    'eval "git push --force"' "$(printf "bash <<'EOF'\ngit restore .\nEOF")" \
    "echo 'git reset --hard' | sh" "$(printf 'out=$(\n  git push --force origin main 2>&1\n)')" \
    "$(printf '(( n = 1 << 3 ))\ngit reset --hard')"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  # all of the text is read: a message that names one is denied too
  for c in "git commit -m 'Deny git reset --hard after -C'" \
    "$(printf "git commit -F - <<'EOF'\ngit push --force is denied\nEOF")" \
    "gh pr create --title x --body 'git clean -fdx and git branch -D are denied'"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  bash_hook "$G" 'rm -rf "renv/library"'
  [ "$(decision)" = deny ]
}

@test "a destructive git command quoted for another runner is denied" {
  for c in "git submodule foreach 'git reset --hard'" "git submodule foreach --recursive \"git clean -fdx\"" \
    "watch -n 5 'git reset --hard origin/main'" "Rscript -e 'system(\"git clean -fdx\")'" \
    "python3 -c \"import os; os.system('git reset --hard')\""; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  bash_hook "$G" "git stash push -m 'before a reset'"
  [ "$(decision)" = none ]
}

@test "git clean -fdx is denied, a dry run is not" {
  bash_hook "$G" 'git clean -fdx'
  [ "$(decision)" = deny ]
  bash_hook "$G" 'git clean -nd'
  [ "$(decision)" = none ]
}

@test "bare force push is denied in any position" {
  bash_hook "$G" 'git push --force origin main'
  [ "$(decision)" = deny ]
  bash_hook "$G" 'git push origin main --force'
  [ "$(decision)" = deny ]
  bash_hook "$G" 'git push -f origin main'
  [ "$(decision)" = deny ]
}

@test "force-with-lease is allowed" {
  bash_hook "$G" 'git push --force-with-lease origin main'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "--no-verify is denied" {
  bash_hook "$G" 'git commit --no-verify -m wip'
  [ "$(decision)" = deny ]
}

@test "removing the renv library is denied" {
  bash_hook "$G" 'rm -rf renv/library'
  [ "$(decision)" = deny ]
}

@test "git branch -D is denied, -d is not" {
  bash_hook "$G" 'git branch -D old-feature'
  [ "$(decision)" = deny ]
  bash_hook "$G" 'git branch --delete --force old-feature'
  [ "$(decision)" = deny ]
  bash_hook "$G" 'git branch -d old-feature'
  [ "$(decision)" = none ]
}

@test "git worktree remove --force is denied, a plain remove is not" {
  bash_hook "$G" 'git worktree remove --force ../wt-feature'
  [ "$(decision)" = deny ]
  bash_hook "$G" 'git worktree remove -f ../wt-feature'
  [ "$(decision)" = deny ]
  bash_hook "$G" 'git worktree remove ../wt-feature'
  [ "$(decision)" = none ]
}

@test "creating a branch advises without deciding" {
  bash_hook "$G" 'git checkout -b feature'
  [ "$(decision)" = none ]
  [ -n "$(context)" ]
}

@test "malformed stdin never blocks" {
  run bash -c "printf 'not json' | '$G'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "git's global options do not hide a destructive command" {
  for c in 'git -C . reset --hard' 'git --no-pager reset --hard' 'git -C . clean -fd' 'git -C sub branch -D x' \
    'git -C . push --force origin main' 'git -c core.x=y worktree remove --force wt' 'cd x;git -C . clean -fdx'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  bash_hook "$G" 'git -C . push --force-with-lease origin main'
  [ "$(decision)" != deny ]
}

@test "git reset --hard after other words, or shortened, is denied" {
  for c in 'git reset -q --hard' 'git reset HEAD~1 --hard' 'git reset --har' 'git reset --h origin/main'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  bash_hook "$G" 'git reset --soft HEAD~1'
  [ "$(decision)" = none ]
}

@test "a whole-tree restore is read whatever the order of its options" {
  for c in 'git restore -S -Wq .' 'git restore --staged -qW .' 'git restore --source=HEAD~1 -- .' \
    'git checkout HEAD -- ./' "git submodule foreach 'git checkout .'" "git submodule foreach 'git restore .'"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  for c in 'git restore . --staged' 'git restore --sta .' 'git restore -Sq .'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = none ] || { echo "denied: $c"; return 1; }
  done
}

@test "a force push is read from the push's own words" {
  for c in 'git push origin +main' 'git push -fu origin x' 'git -C sub push --force'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  for c in 'git push origin main && rm -f tmp.txt' 'git push -u origin x; ls -f'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = none ] || { echo "denied: $c"; return 1; }
  done
}

@test "a command a message runs, an ssh script or a docker shell is read" {
  for c in 'git commit -m "$(git reset --hard)"' \
    "$(printf "ssh node bash -s <<'EOF'\ngit reset --hard\nEOF")" \
    'docker run --rm -v ~/.config/gh:/root/.config/gh img sh -c "git reset --hard"'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a backslash line break joins a command's lines" {
  for c in "$(printf 'git push \\\n  --force origin main')" "$(printf 'git reset -q \\\n  --hard')" \
    "$(printf 'git checkout HEAD \\\n  -- .')" "$(printf 'git -C sub \\\n  push -f')"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "--force turns off a lease given with it, and --force-if-includes is no lease" {
  for c in 'git push --force --force-if-includes origin main' 'git push -f --force-if-includes' \
    'git push --force --force-with-lease origin main' 'git push --force-with-lease --no-force-with-lease origin +main' \
    'git push --force-if-includes origin +main'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  for c in 'git push --force-with-lease origin main' 'git push --force-with-lease --force-if-includes origin main' \
    'git push --force-with-lease=main:abc origin +main'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = none ] || { echo "denied: $c"; return 1; }
  done
}

@test "a quoted or escaped git, a subshell's global options and a quoted --hard are read" {
  for c in '"git" reset --hard' '\git reset --hard' '(git -C sub reset --hard)' 'git reset "--hard"' \
    'git restore -- "."'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a comment, a \$( ) or a pattern that names a push is not one of its words" {
  for c in 'git push origin main # not -f' 'git reset HEAD # not --hard' 'grep -rn "git push --force" docs/' \
    'git commit -m "Fix (git push -f) note"' 'git push origin $(git rev-parse --abbrev-ref HEAD) # -f'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = none ] || { echo "denied: $c"; return 1; }
  done
}

@test "the quote that closes a script ends the command it holds" {
  for c in "bash -c 'git reset --hard' && echo 'done'" "ssh node 'git reset --hard'; echo 'x'" \
    "bash -c 'git checkout .' && echo 'done'" "eval 'git restore .' ; echo 'x'" \
    "bash -c 'git push --force' && echo 'done'" "git reset \$'--hard'" 'git push --force>/dev/null'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  for c in "bash -c 'git push origin main' && echo '-f'" "bash -c 'git reset HEAD' && echo '--hard'"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = none ] || { echo "denied: $c"; return 1; }
  done
}

@test "a script in adjacent quoted pieces, and a comment or heredoc holding an apostrophe, are read as the shell reads them" {
  for c in "bash -c 'echo \"it'\"'\"'s\"; git push \"o\" -f'" "ssh node 'git reset \"HEAD'\"'\"'\" --hard'" \
    "$(printf "# Don't lose work\ngit push 'origin' --force")" "$(printf "cat <<EOF\nit's done\nEOF\ngit reset 'HEAD' --hard")" \
    "$(printf "# it's\nbash -c 'git reset --hard' && echo 'done'")" \
    "$(printf "cat <<EOF\nit's\nEOF\nbash -c 'git reset --hard' && echo 'done'")"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a quoted git after a brace, a prefix or NAME=value is git" {
  for c in 'sudo "git" reset --hard' 'FOO=1 "git" push --force origin main' '{ "git" checkout -- .; }'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  bash_hook "$G" 'echo "git" reset --hard'
  [ "$(decision)" = none ]
}

@test "a git string another program runs is denied however its quote ends" {
  for c in "Rscript -e 'system(\"git reset --hard\", intern = TRUE)'" \
    "Rscript -e 'system(\"git checkout -- .\", intern = TRUE)'" \
    "python3 -c 'import subprocess; subprocess.run(\"git checkout -- .\", shell=True)'" \
    "$(printf "python3 <<'EOF'\nimport os\nos.system(\"git reset --hard\")\nEOF")" \
    "$(printf "Rscript - <<'EOF'\nsystem(\"git restore :/\")\nEOF")"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  for c in "Rscript -e 'system(\"git restore .Rprofile\", intern = TRUE)'" 'git checkout -- ./R/fit.R' \
    'git restore :/README.md'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = none ] || { echo "denied: $c"; return 1; }
  done
}
