#!/usr/bin/env bats

load helpers

setup() {
  isolate_project
  G="$CORE/guard-staging.sh"
}

@test "whole-tree staging is denied" {
  for c in 'git add -A' 'git add --all' 'git add .' 'git add -u' 'git add --update'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "commit -a and -am are denied" {
  bash_hook "$G" 'git commit -a -m wip'
  [ "$(decision)" = deny ]
  bash_hook "$G" 'git commit -am wip'
  [ "$(decision)" = deny ]
  bash_hook "$G" 'git commit --all -m wip'
  [ "$(decision)" = deny ]
}

@test "git's global options do not hide a sweeping commit or add" {
  for c in 'git --no-pager commit -am x' 'git -C sub commit -am x' 'git -c k=v commit -a -m x' \
    '/usr/bin/git commit -am x' 'git -c user.name="A B" commit -am x' 'git -C sub add -A' \
    'git --no-pager add .' 'out=$(git commit -am x)' 'git --git-dir=.git --work-tree . add -u'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  bash_hook "$G" 'git -C sub add R/fit.R'
  [ -z "$output" ]
  bash_hook "$G" 'git --no-pager commit -m x'
  [ -z "$output" ]
}

@test "a git command right after ; && | or a line break is checked" {
  for c in 'cd sub;git add -A' 'true&&git commit -am x' "$(printf 'cd sub\ngit add .')" 'x|git add -u'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a sweeping command handed to a shell, eval, ssh or \$( ) is checked" {
  for c in "bash -c 'cd x && git add -A'" 'echo "$(git add -A)"' 'ssh -p 22 node "cd repo && git add -A"' \
    'eval "git add ."' "ssh node \"bash -lc 'git commit -am wip'\"" "$(printf "bash <<'EOF'\ngit add -u\nEOF")" \
    "find . -exec sh -c 'git add -A' \\;" "env A=1 bash -o pipefail -ec 'git add -A'" \
    "$(printf "ssh node <<'EOF'\ncd repo && git add -A\nEOF")" 'git add -fA' 'git add -vu' \
    "echo 'git add -A' | bash" "$(printf "cat <<'EOF' | sh\ngit add .\nEOF")" \
    "$(printf 'out=$(\n  git commit -am wip 2>&1\n)')" "$(printf '(( n = 1 << 3 ))\ngit add -A')" \
    "$(printf "X=\$(\n  date\n) bash -c 'git add -A'")"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  bash_hook "$G" "bash -c 'git add R/fit.R'"
  [ -z "$output" ]
  bash_hook "$G" "ssh node 'cd repo && git status'"
  [ -z "$output" ]
}

@test "a sweeping command quoted for another runner is denied" {
  for c in "git submodule foreach 'git add -A'" "watch 'git commit -am wip'"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a value run into a short option is not -a" {
  for c in 'git commit -mall' 'git commit -uall -m x' 'git commit -SABCD -m x' 'git commit -vmall'; do
    bash_hook "$G" "$c"
    [ -z "$output" ] || { echo "denied: $c"; return 1; }
  done
  for c in 'git commit -va -m x' 'git commit -qam x'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a message that quotes a sweeping command is not one" {
  for c in "git commit -m \"Catch 'git add -A' after global options\"" \
    "git commit -m 'Document \"git add -u\" and -C'" \
    "$(printf "git commit -F - <<'EOF'\nBlock \`git -C dir add -A\`\nEOF")"; do
    bash_hook "$G" "$c"
    [ -z "$output" ] || { echo "denied: $c"; return 1; }
  done
}

@test "a line that starts with a sweeping command is read as one, in a message too" {
  # all of the text is read, as a line break may start a command
  for c in "$(printf "git commit -F - <<'EOF'\ngit add -A is now denied.\nEOF")" \
    "$(printf 'git commit -m "Title\n\ngit add -u no longer passes"')"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "staging named paths and plain commits are allowed" {
  bash_hook "$G" 'git add R/fit.R tests/testthat/test-fit.R'
  [ -z "$output" ]
  bash_hook "$G" 'git commit -m "add all the things"'
  [ -z "$output" ]
  bash_hook "$G" 'git commit --amend --no-edit'
  [ -z "$output" ]
}

@test "every word of a git add is read: options, groups and whole-tree pathspecs" {
  for c in 'git add -- .' 'git add ./' 'git add -v .' 'git add -f -A' 'git add --verbose --all' \
    'git add :/' 'git add --a' 'git add --al' 'git add --upd' 'git add "*"' \
    'git -C my\ repo add -A' 'git -C $(dirname $(pwd)) add -A'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  for c in 'git add .Rprofile' 'git add -v R/fit.R ./tests/x.R' 'git add --no-all R/'; do
    bash_hook "$G" "$c"
    [ -z "$output" ] || { echo "denied: $c"; return 1; }
  done
}

@test "a script for a shell, ssh or another runner is read, quote and all" {
  for c in "git submodule foreach 'git add .'" "git submodule foreach 'git add -fA'" \
    "git submodule foreach 'git add -vu'" "watch 'git add .'" \
    "$(printf "ssh node bash -s <<'EOF'\ncd repo && git add -A\nEOF")" \
    "$(printf "ssh -T node 'bash -s' <<EOF\ngit add .\nEOF")" \
    "bash -c \$'cd x\\ngit add -A'" "eval \$'git add -A'" \
    'docker run --rm -v ~/.config/gh:/root/.config/gh img sh -c "git add -A"' \
    'out=$(git commit -am x)'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a pattern or a quoted phrase in a message is not a command" {
  for c in 'grep -rn "git add -A" docs/' "rg 'git add -A' docs" 'git log --grep "git add -A"' \
    "$(printf "git commit -m \"\$(cat <<'EOF'\nDeny \"git add -A\" after global options\nEOF\n)\"")" \
    "$(printf "git commit -F - <<'EOF'\nBlock \`git -C dir add -A\` (git add -u too)\nEOF")"; do
    bash_hook "$G" "$c"
    [ -z "$output" ] || { echo "denied: $c"; return 1; }
  done
}

@test "a backslash line break, git stage, more shell options and a quoted or escaped git are read" {
  for c in "$(printf 'git add \\\n  -A')" "$(printf 'git commit \\\n  -a -m msg')" 'git stage -A' 'git stage .' \
    "bash -eo pipefail -c 'git add -A'" "bash --login -c 'git add -A'" "bash -O extglob -c 'git add .'" \
    "sh -c -- 'git add -A'" "git submodule foreach --recursive 'git add -A'" "watch -n5 'git add -A'" \
    "echo 'git add -A' | sudo bash" "Rscript -e 'system(\"git add -A\")'" \
    '"git" add -A' '\git add -A' "git add \$'-A'" 'git add \*' 'git add .>/dev/null'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a commit's -a is read past a message holding ; & or |, and a mention after a space is denied" {
  for c in 'git commit -m "fix; tidy" -a' 'git commit -m "a & b" -a' 'git commit -m "a | b" -qa' \
    'git commit -m "Title: stop git add -A mid-line"'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  for c in 'git commit -m "-a means all"' 'git commit --mess "x -a y"' 'git commit -m x -- -a'; do
    bash_hook "$G" "$c"
    [ -z "$output" ] || { echo "denied: $c"; return 1; }
  done
}

@test "a comment or a \$( ) after a git add is not one of its words" {
  for c in 'git add R/fit.R # was -u' 'git add $(git ls-files -u)' 'git add `git ls-files -u`' 'git add -- -A'; do
    bash_hook "$G" "$c"
    [ -z "$output" ] || { echo "denied: $c"; return 1; }
  done
}

@test "the quote that closes a script ends the command it holds" {
  for c in "bash -c 'git add .' && echo 'done'" 'ssh node "git add ." && echo "ok"' \
    "bash -c 'git commit -am x' && echo 'done'" 'bash -c "git commit -m \"a; b\" -a"' \
    "ssh node \"bash -c 'git add -A'\"" 'echo "$(git add -A)"'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  for c in "bash -c 'git add R/fit.R' && echo '-A'" "ssh node \"bash -c 'git add R/fit.R'\" -A" \
    'bash -c "git commit -m \"a; b\"" && echo -a' 'echo "$(git add R/fit.R)" -A'; do
    bash_hook "$G" "$c"
    [ -z "$output" ] || { echo "denied: $c"; return 1; }
  done
}

@test "\$'...', an empty or <> message and a redirection are read as the shell reads them" {
  for c in 'git commit -m "" -a' 'git commit -m "<wip>" -a' 'git commit -m ">" -a' "git add \$'.'" \
    "git commit -m \$'it\\'s' -a" 'git add R/fit.R 2>&1 -A' 'git add R/fit.R > out.log -A'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  for c in "git commit -m \$'it\\'s' && echo 'x -a'" 'git add R/fit.R <(echo -A)' 'git add R/fit.R >& log.txt' \
    'git commit-tree -a HEAD^{tree}' 'grep -n "git" add.log -A 3'; do
    bash_hook "$G" "$c"
    [ -z "$output" ] || { echo "denied: $c"; return 1; }
  done
}

@test "watch --interval, flock --command, bash --rcfile and a quoted git at a command's start are read" {
  for c in "watch --interval 5 'git add -A'" "flock --command 'git add -A' /tmp/x.lock" \
    "flock /tmp/x.lock --command='git add -A'" "bash --rcfile x.rc -c 'git add -A'" 'x; "git" add -A'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a script in adjacent quoted pieces, and a comment or heredoc holding an apostrophe, are read as the shell reads them" {
  for c in "bash -c 'git commit -m \"it'\"'\"'s fixed\" -a'" "ssh node 'cd repo && git commit -m \"Don'\"'\"'t cache\" -a'" \
    "$(printf "# Don't stage the cache\ngit commit -m 'wip' -a")" "$(printf "x=1 # it's\ngit add 'R/fit.R' -A")" \
    "$(printf "cat <<EOF\nit's done\nEOF\ngit add 'R/fit.R' -A")" 'Rscript -e "system(\"git add -A\")"' \
    "$(printf "# it's\nbash -c 'git add .' && echo 'done'")" "$(printf "cat <<EOF\nit's\nEOF\nbash -c 'git add .' && echo 'done'")"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a quoted git after a brace, a reserved word, a prefix or NAME=value is git" {
  for c in '{ "git" add -A; }' 'sudo -u bob "git" add -A' 'FOO=1 "git" add -A' "env FOO=1 'git' add -A" \
    'if true; then "git" add -A; fi' 'time "git" commit -a -m x' 'nice -n 5 "git" add -A' \
    'timeout 5m "git" add -A' '! "git" add -A' 'sudo -E "git" add -A'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  for c in 'echo "git" add -A' 'grep -e "git" add -A' 'printf %s "git" add -A' \
    'git commit -m "use sudo \"git\" add -A carefully"'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = none ] || { echo "denied: $c"; return 1; }
  done
}
