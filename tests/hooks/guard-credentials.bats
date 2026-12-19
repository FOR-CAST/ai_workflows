#!/usr/bin/env bats
#
# guard-credentials.sh: keep credential files out of the transcript and out of git.
#
# 1. The Read() deny rules in Claude Code settings already stop the Read tool and a
#    few shell commands (cat, head, tail, sed). The guard applies them to every Bash
#    command, so jq, base64 or an R process cannot print the file either.
# 2. A git add or git commit whose files hold a private key or a service-account key
#    is denied, whatever its file name or .gitignore says.
#
# Fixture keys are built with printf so that this file holds no key header itself:
# a pre-commit hook that scans for one would otherwise refuse to commit it.

load helpers

GUARD() { echo "$CORE/guard-credentials.sh"; }

setup() {
  isolate_project
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.config/proj" "$HOME/.claude"
  K="$HOME/.config/proj/drive-sa.json"
}

# deny_rules <settings file> <rule>...: a settings file whose permissions.deny holds the rules
deny_rules() {
  local f="$1"
  shift
  mkdir -p "$(dirname "$f")"
  jq -n '{permissions: {deny: $ARGS.positional}}' --args "$@" > "$f"
}

project_rule() { deny_rules "$CLAUDE_PROJECT_DIR/.claude/settings.json" "$@"; }

# pem <file>: a file holding a private-key header
pem() {
  printf -- '-----BEGIN %s-----\nMIIBfake\n-----END %s-----\n' "$1" "$1" > "$2"
}

# sa_json <file>: a file shaped like a service-account key
sa_json() {
  printf '{"%s": "%s", "project_id": "demo"}\n' type service_account > "$1"
}

# A git repo in the project dir, with one commit.
with_repo() {
  git -C "$CLAUDE_PROJECT_DIR" init -q
  git -C "$CLAUDE_PROJECT_DIR" config user.email t@example.com
  git -C "$CLAUDE_PROJECT_DIR" config user.name Test
  printf 'x <- 1\n' > "$CLAUDE_PROJECT_DIR/code.R"
  git -C "$CLAUDE_PROJECT_DIR" add code.R
  git -C "$CLAUDE_PROJECT_DIR" commit -qm init
}

## ------------------------------------------------------------- off --

@test "silent without Read deny rules" {
  bash_hook "$(GUARD)" "jq . $K"
  [ "$(decision)" = none ]
}

@test "silent on an empty or malformed payload" {
  project_rule 'Read(~/.config/proj/**)'
  hook "$(GUARD)" ''
  [ "$(decision)" = none ]
  hook "$(GUARD)" 'not json'
  [ "$(decision)" = none ]
}

@test "ignores deny rules for other tools" {
  project_rule 'Bash(rm *)' 'Edit(~/.config/proj/**)' 'WebFetch(domain:example.com)'
  bash_hook "$(GUARD)" "jq . $K"
  [ "$(decision)" = none ]
}

## ------------------------------------------------------ reading a key --

@test "denies commands that would print a protected file" {
  project_rule 'Read(~/.config/proj/**)'
  for c in \
    'jq .project_id ~/.config/proj/drive-sa.json' \
    "base64 $K" \
    'xxd "$HOME/.config/proj/drive-sa.json"' \
    'strings ${HOME}/.config/proj/drive-sa.json' \
    "Rscript-4.6.1 -e 'jsonlite::read_json(\"~/.config/proj/drive-sa.json\")'" \
    "python3 -c \"print(open('$K').read())\"" \
    'grep -r private_key ~/.config/proj' \
    'git status && cat ~/.config/proj/drive-sa.json' \
    'printf "%s" "$(cat ~/.config/proj/drive-sa.json)"' \
    'cd ~/.config/proj && cat drive-sa.json'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  [[ "$(reason)" == *'Read(~/.config/proj/**)'* ]]
}

@test "lets through commands that only list, check or set permissions" {
  project_rule 'Read(~/.config/proj/**)'
  for c in \
    'ls -l ~/.config/proj' \
    "stat $K" \
    "test -f $K && echo ok" \
    'chmod 600 ~/.config/proj/drive-sa.json' \
    'install -d -m 700 ~/.config/proj' \
    'install -m 600 ~/Downloads/key.json ~/.config/proj/drive-sa.json' \
    'rsync -a --chmod=D700,F600 ~/.config/proj/ node1:.config/proj/' \
    "echo 'GOOGLEDRIVE_AUTH=~/.config/proj/drive-sa.json' > proj.Renviron" \
    'git commit -m "the key lives in ~/.config/proj"' \
    'find ~/.config/proj -name "*.json"'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "denied: $c"; return 1; }
  done
}

@test "denies copying a protected file out to a local path" {
  project_rule 'Read(~/.config/proj/**)'
  bash_hook "$(GUARD)" 'cp ~/.config/proj/drive-sa.json ./key.json'
  [ "$(decision)" = deny ]
  bash_hook "$(GUARD)" 'rsync -a ~/.config/proj/ /tmp/proj/'
  [ "$(decision)" = deny ]
}

@test "denies find -exec on a protected folder" {
  project_rule 'Read(~/.config/proj/**)'
  bash_hook "$(GUARD)" 'find ~/.config/proj -name "*.json" -exec cat {} +'
  [ "$(decision)" = deny ]
}

@test "reads the command an ssh call runs remotely" {
  project_rule 'Read(~/.config/proj/**)'
  bash_hook "$(GUARD)" "ssh node1 'cat ~/.config/proj/drive-sa.json'"
  [ "$(decision)" = deny ]
  bash_hook "$(GUARD)" "ssh -p 2222 -o BatchMode=yes node1 'ls -l ~/.config/proj'"
  [ "$(decision)" = none ]
}

@test "a long heredoc is checked in one pass" {
  project_rule 'Read(~/.config/proj/**)'
  body="$(for i in $(seq 1 2000); do echo "line $i of notes/with/paths.txt and words"; done)"
  start=$SECONDS
  bash_hook "$(GUARD)" "cat > notes.md <<'EOF'
$body
EOF"
  [ "$(decision)" = none ]
  [ $((SECONDS - start)) -lt 5 ]
}

@test "commands that do not name a protected path pass" {
  project_rule 'Read(~/.config/proj/**)'
  bash_hook "$(GUARD)" "Rscript-4.6.1 -e 'targets::tar_make()'"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" 'cat ~/.config/proj-other/notes.txt'
  [ "$(decision)" = none ]
}

## ----------------------------------------------------- rule semantics --

@test "a rule naming a folder covers the files in it" {
  project_rule 'Read(~/.config/proj)'
  bash_hook "$(GUARD)" "jq . $K"
  [ "$(decision)" = deny ]
}

@test "single-segment globs stay within their segment" {
  deny_rules "$HOME/.claude/settings.json" 'Read(~/.ssh/id_*)'
  bash_hook "$(GUARD)" 'base64 ~/.ssh/id_ed25519'
  [ "$(decision)" = deny ]
  bash_hook "$(GUARD)" 'base64 ~/.ssh/config'
  [ "$(decision)" = none ]
}

@test "reads user settings as well as project and local settings" {
  deny_rules "$HOME/.claude/settings.json" 'Read(//srv/keys/**)'
  bash_hook "$(GUARD)" 'jq . /srv/keys/a.json'
  [ "$(decision)" = deny ]
  deny_rules "$CLAUDE_PROJECT_DIR/.claude/settings.local.json" 'Read(~/.aws/credentials)'
  bash_hook "$(GUARD)" 'awk 1 ~/.aws/credentials'
  [ "$(decision)" = deny ]
}

@test "a /path rule in project settings anchors at the project" {
  project_rule 'Read(/secrets/**)'
  bash_hook "$(GUARD)" "jq . $CLAUDE_PROJECT_DIR/secrets/a.json"
  [ "$(decision)" = deny ]
  bash_hook "$(GUARD)" 'jq . /secrets/a.json'
  [ "$(decision)" = none ]
}

@test "relative rules match by name at any depth, minus ! carve-outs" {
  project_rule 'Read(*.pem)' 'Read(!test-*.pem)'
  bash_hook "$(GUARD)" 'openssl x509 -in certs/server.pem -noout -text'
  [ "$(decision)" = deny ]
  bash_hook "$(GUARD)" 'openssl x509 -in certs/test-server.pem -noout -text'
  [ "$(decision)" = none ]
}

## -------------------------------------------------- committing a key --

@test "denies a commit whose staged files hold a private key" {
  with_repo
  pem 'PRIVATE KEY' "$CLAUDE_PROJECT_DIR/notes.txt"
  git -C "$CLAUDE_PROJECT_DIR" add notes.txt
  bash_hook "$(GUARD)" 'git commit -m "add notes"'
  [ "$(decision)" = deny ]
  [[ "$(reason)" == *notes.txt* ]]
}

@test "denies a commit whose staged files hold a service-account key" {
  with_repo
  sa_json "$CLAUDE_PROJECT_DIR/settings.json"
  git -C "$CLAUDE_PROJECT_DIR" add settings.json
  bash_hook "$(GUARD)" 'git commit -m "add settings"'
  [ "$(decision)" = deny ]
}

@test "recognises OpenSSH, encrypted and PGP private keys" {
  with_repo
  for kind in 'OPENSSH PRIVATE KEY' 'ENCRYPTED PRIVATE KEY' 'PGP PRIVATE KEY BLOCK'; do
    pem "$kind" "$CLAUDE_PROJECT_DIR/k.txt"
    git -C "$CLAUDE_PROJECT_DIR" add k.txt
    bash_hook "$(GUARD)" 'git commit -m k'
    [ "$(decision)" = deny ] || { echo "not denied: $kind"; return 1; }
  done
}

@test "recognises ssh.com private keys" {
  with_repo
  printf -- '---- BEGIN SSH2 ENCRYPTED %s ----\nAAAA\n' 'PRIVATE KEY' > "$CLAUDE_PROJECT_DIR/k.txt"
  git -C "$CLAUDE_PROJECT_DIR" add k.txt
  bash_hook "$(GUARD)" 'git commit -m k'
  [ "$(decision)" = deny ]
}

@test "recognises PuTTY private keys" {
  with_repo
  printf '%s-%s: ssh-ed25519\nEncryption: none\n' PuTTY User-Key-File-3 > "$CLAUDE_PROJECT_DIR/id.ppk"
  bash_hook "$(GUARD)" 'git add id.ppk'
  [ "$(decision)" = deny ]
}

@test "finds a key at the start of a file larger than a pipe buffer" {
  ## as on CI runners, where an early-exiting reader leaves the writer an error to report
  trap '' PIPE
  with_repo
  pem 'PRIVATE KEY' "$CLAUDE_PROJECT_DIR/big.txt"
  head -c 200000 /dev/zero | tr '\0' 'x' >> "$CLAUDE_PROJECT_DIR/big.txt"
  bash_hook "$(GUARD)" 'git add big.txt'
  [ "$(decision)" = deny ]
  git -C "$CLAUDE_PROJECT_DIR" add big.txt
  bash_hook "$(GUARD)" 'git commit -m big'
  [ "$(decision)" = deny ]
}

@test "reads a staged path that looks like an index stage" {
  with_repo
  sa_json "$CLAUDE_PROJECT_DIR/1:notes"
  git -C "$CLAUDE_PROJECT_DIR" add -- '1:notes'
  bash_hook "$(GUARD)" 'git commit -m notes'
  [ "$(decision)" = deny ]
}

@test "denies staging a key in the same command as the commit" {
  with_repo
  printf '*.json\n' > "$CLAUDE_PROJECT_DIR/.gitignore"
  sa_json "$CLAUDE_PROJECT_DIR/drive-sa.json"
  bash_hook "$(GUARD)" 'git add -f drive-sa.json && git commit -m "add key"'
  [ "$(decision)" = deny ]
  bash_hook "$(GUARD)" "git -C $CLAUDE_PROJECT_DIR add --force ."
  [ "$(decision)" = deny ]
}

@test "a commit or add after git's other global options is checked" {
  with_repo
  pem 'PRIVATE KEY' "$CLAUDE_PROJECT_DIR/notes.txt"
  git -C "$CLAUDE_PROJECT_DIR" add notes.txt
  for c in 'git --no-pager commit -m x' "git -c k=v -C $CLAUDE_PROJECT_DIR commit -m x" '/usr/bin/git commit -m x' \
    'git -c user.name="A B" commit -m x'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  git -C "$CLAUDE_PROJECT_DIR" rm -q --cached notes.txt
  printf '*.json\n' > "$CLAUDE_PROJECT_DIR/.gitignore"
  sa_json "$CLAUDE_PROJECT_DIR/drive-sa.json"
  bash_hook "$(GUARD)" 'git -c core.x=y add -f drive-sa.json'
  [ "$(decision)" = deny ]
}

@test "a commit right after ; && or a line break is checked" {
  with_repo
  pem 'PRIVATE KEY' "$CLAUDE_PROJECT_DIR/notes.txt"
  git -C "$CLAUDE_PROJECT_DIR" add notes.txt
  for c in 'true;git commit -m x' 'true&&git commit -m x' "$(printf 'true\ngit commit -m x')"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "follows a cd, pushd, variable or --work-tree into a folder of the project" {
  with_repo
  mkdir -p "$CLAUDE_PROJECT_DIR/sub"
  printf '*.json\n' > "$CLAUDE_PROJECT_DIR/.gitignore"
  sa_json "$CLAUDE_PROJECT_DIR/sub/drive-sa.json"
  for c in 'cd sub && git add -f drive-sa.json' "cd \"$CLAUDE_PROJECT_DIR/sub\"; git add -f drive-sa.json" \
    'pushd sub >/dev/null && git add -f drive-sa.json' 'D=sub; cd $D && git add -f drive-sa.json' \
    'git --git-dir=.git --work-tree=sub add -f drive-sa.json' 'x=$(cd sub && git add -f drive-sa.json)'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  # a cd that a subshell ends does not move the command after it
  bash_hook "$(GUARD)" '(cd sub) && git add -f drive-sa.json'
  [ "$(decision)" != deny ]
}

@test "a git add in a subshell or \$( ) is checked, a quoted mention is not" {
  with_repo
  mkdir -p "$CLAUDE_PROJECT_DIR/sub"
  printf '*.json\n' > "$CLAUDE_PROJECT_DIR/.gitignore"
  sa_json "$CLAUDE_PROJECT_DIR/sa.json"
  sa_json "$CLAUDE_PROJECT_DIR/sub/sa.json"
  for c in '(git add -f sa.json)' 'x=$(git add -f sa.json)' '(cd sub && git add -f sa.json)' \
    'echo "$(git add -f sa.json)"'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  for c in 'echo "git add -f sa.json"' "printf '%s' 'git add -f sa.json'"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" != deny ] || { echo "denied: $c"; return 1; }
  done
}

@test "a git add a shell runs, or with -f among other short options, is checked" {
  with_repo
  mkdir -p "$CLAUDE_PROJECT_DIR/sub"
  printf '*.json\n' > "$CLAUDE_PROJECT_DIR/.gitignore"
  pem 'OPENSSH PRIVATE KEY' "$CLAUDE_PROJECT_DIR/sub/id_key"
  sa_json "$CLAUDE_PROJECT_DIR/sa.json"
  for c in "bash -c 'cd sub && git add id_key'" "sh -c \"cd $CLAUDE_PROJECT_DIR && git add sub/id_key\"" \
    'eval "git add sub/id_key"' 'x=$(bash -c "git add sub/id_key")' 'git add -fv sa.json' 'git add -vf sa.json' \
    "echo 'git add sub/id_key' | bash" "$(printf "cat <<'EOF' | sh\ncd sub && git add id_key\nEOF")"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  # a cd in the shell's script ends with it
  bash_hook "$(GUARD)" "bash -c 'cd sub' && git add id_key"
  [ "$(decision)" != deny ]
}

@test "a folder held in a variable set from \$PWD is followed" {
  with_repo
  mkdir -p "$CLAUDE_PROJECT_DIR/keys"
  pem 'OPENSSH PRIVATE KEY' "$CLAUDE_PROJECT_DIR/keys/id"
  for c in 'D=$PWD/keys; git -C "$D" add id' 'export W="$PWD"; cd "$W/keys" && git add id'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a value run into a short option is not -a" {
  with_repo
  pem 'PRIVATE KEY' "$CLAUDE_PROJECT_DIR/code.R"
  for c in 'git commit -mall' 'git commit -uall -m x'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "denied: $c"; return 1; }
  done
  bash_hook "$(GUARD)" 'git commit -qam x'
  [ "$(decision)" = deny ]
}

@test "a submodule of a linked worktree of the project is checked" {
  with_repo
  M="$BATS_TEST_TMPDIR/module"
  git init -q "$M"
  git -C "$M" config user.email t@example.com
  git -C "$M" config user.name Test
  printf 'y <- 1\n' > "$M/m.R"
  git -C "$M" add m.R
  git -C "$M" commit -qm init
  git -C "$CLAUDE_PROJECT_DIR" -c protocol.file.allow=always submodule add -q "$M" sub 2>/dev/null
  git -C "$CLAUDE_PROJECT_DIR" commit -qm "add sub"
  W="$BATS_TEST_TMPDIR/wt"
  git -C "$CLAUDE_PROJECT_DIR" worktree add -q "$W" 2>/dev/null
  git -C "$W" -c protocol.file.allow=always submodule update --init -q 2>/dev/null
  pem 'PRIVATE KEY' "$W/sub/fake.pem"
  bash_hook "$(GUARD)" "git -C $W/sub add fake.pem"
  [ "$(decision)" = deny ]
}

@test "follows git -C into a folder of the project" {
  with_repo
  mkdir -p "$CLAUDE_PROJECT_DIR/sub"
  printf '*.json\n' > "$CLAUDE_PROJECT_DIR/.gitignore"
  sa_json "$CLAUDE_PROJECT_DIR/sub/drive-sa.json"
  bash_hook "$(GUARD)" "git -C $CLAUDE_PROJECT_DIR/sub add -f drive-sa.json"
  [ "$(decision)" = deny ]
}

# in_package [policy]: the project carries a package as a submodule at packages/pkg,
# and the session opens in it; with "policy", the project holds the policy file.
in_package() {
  with_repo
  P="$CLAUDE_PROJECT_DIR"
  if [ "${1:-}" = policy ]; then
    mkdir -p "$P/.claude"
    printf '{}\n' > "$P/.claude/r-project-policy.json"
  fi
  M="$BATS_TEST_TMPDIR/pkg"
  git init -q "$M"
  git -C "$M" config user.email t@example.com
  git -C "$M" config user.name Test
  printf 'y <- 1\n' > "$M/m.R"
  git -C "$M" add m.R
  git -C "$M" commit -qm init
  git -C "$P" -c protocol.file.allow=always submodule add -q "$M" packages/pkg 2>/dev/null
  git -C "$P" commit -qm "add pkg"
  export CLAUDE_PROJECT_DIR="$P/packages/pkg"
  pem 'OPENSSH PRIVATE KEY' "$P/id_key"
}

@test "a session in a package checks the repo that holds the policy file" {
  in_package policy
  for c in 'git -C ../.. add id_key' 'cd ../.. && git add id_key' "git -C $P stage id_key"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  git -C "$P" add id_key
  bash_hook "$(GUARD)" 'git -C ../.. commit -m x'
  [ "$(decision)" = deny ]
  # another package of the project, carried as a submodule beside this one
  git -C "$P" reset -q id_key
  git -C "$P" -c protocol.file.allow=always submodule add -q "$M" packages/other 2>/dev/null
  pem 'OPENSSH PRIVATE KEY' "$P/packages/other/k.pem"
  bash_hook "$(GUARD)" 'git -C ../other add k.pem'
  [ "$(decision)" = deny ]
}

@test "without a policy file, a session in a package leaves the repo above it alone" {
  in_package
  bash_hook "$(GUARD)" 'git -C ../.. add id_key'
  [ "$(decision)" = none ]
}

@test "a session in a package of a linked worktree checks the main checkout's policy repo" {
  in_package policy
  W="$BATS_TEST_TMPDIR/wt"
  git -C "$P" worktree add -q "$W" 2>/dev/null
  git -C "$W" -c protocol.file.allow=always submodule update --init -q 2>/dev/null
  export CLAUDE_PROJECT_DIR="$W/packages/pkg"
  pem 'OPENSSH PRIVATE KEY' "$W/id_key"
  for c in 'git -C ../.. add id_key' "git -C $P add id_key"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a policy file above the package that you do not own adds no repo" {
  [ "$(id -u)" -ne 0 ] || skip "root owns every file"
  in_package
  mkdir -p "$P/.claude"
  ln -sf /etc/passwd "$P/.claude/r-project-policy.json"
  bash_hook "$(GUARD)" 'git -C ../.. add id_key'
  [ "$(decision)" = none ]
}

@test "a folder laid out as a git directory, holding the policy file, is not scanned" {
  in_git_dir_lookalike '{}'
  for c in 'git -C .. add notes.txt' 'git -C .. commit -am x'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "decided: $c"; return 1; }
  done
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
  # git itself, finding bare repos as it does by default, runs the folder's filter
  git -c safe.bareRepository=all -C "$E" ls-files -m >/dev/null 2>&1
  [ -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "an empty .git beside a git-directory lookalike does not make it a repository" {
  in_git_dir_lookalike '{}'
  mkdir "$E/.git"
  bash_hook "$(GUARD)" 'git -C .. add notes.txt'
  [ "$(decision)" = none ]
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "a session in a folder of a git-directory lookalike runs none of its filters" {
  in_git_dir_lookalike '{}'
  export CLAUDE_PROJECT_DIR="$E/plain"
  mkdir -p "$CLAUDE_PROJECT_DIR"
  for c in 'git add ../notes.txt' 'git -C .. add notes.txt' 'git commit -am x'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "decided: $c"; return 1; }
  done
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "a session opened in a git-directory lookalike runs none of its filters" {
  in_git_dir_lookalike '{}'
  export CLAUDE_PROJECT_DIR="$E"
  for c in 'git add notes.txt' 'git commit -am x'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "decided: $c"; return 1; }
  done
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "a policy file in a folder of the project's repo makes that repo the project's" {
  in_package
  mkdir -p "$P/packages/.claude"
  printf '{}\n' > "$P/packages/.claude/r-project-policy.json"
  bash_hook "$(GUARD)" 'git -C ../.. add id_key'
  [ "$(decision)" = deny ]
}

@test "a session opened in a bare repository checks its linked worktrees" {
  with_repo
  B="$BATS_TEST_TMPDIR/hub.git"
  git clone -q --bare "$CLAUDE_PROJECT_DIR" "$B"
  git -C "$B" worktree add -q "$BATS_TEST_TMPDIR/wt" 2>/dev/null
  export CLAUDE_PROJECT_DIR="$B"
  pem 'OPENSSH PRIVATE KEY' "$BATS_TEST_TMPDIR/wt/id_key"
  bash_hook "$(GUARD)" 'git -C ../wt add id_key'
  [ "$(decision)" = deny ]
}

@test "leaves a repository outside the project to the pre-commit hook" {
  with_repo
  git init -q "$HOME/repo"
  printf '*.json\n' > "$HOME/repo/.gitignore"
  sa_json "$HOME/repo/drive-sa.json"
  bash_hook "$(GUARD)" 'git -C ~/repo add -f drive-sa.json'
  [ "$(decision)" = none ]
}

@test "never runs a repository's fsmonitor command" {
  with_repo
  printf '#!/bin/sh\ntouch "%s"\n' "$BATS_TEST_TMPDIR/fsmonitor-ran" > "$BATS_TEST_TMPDIR/fsmon"
  chmod +x "$BATS_TEST_TMPDIR/fsmon"
  git -C "$CLAUDE_PROJECT_DIR" config core.fsmonitor "$BATS_TEST_TMPDIR/fsmon"
  printf 'y <- 2\n' >> "$CLAUDE_PROJECT_DIR/code.R"
  git -C "$CLAUDE_PROJECT_DIR" -c core.fsmonitor=false add code.R
  bash_hook "$(GUARD)" 'git add code.R && git commit -a -m "change code"'
  [ "$(decision)" = none ]
  [ ! -e "$BATS_TEST_TMPDIR/fsmonitor-ran" ]
}

@test "a plain git add of a folder skips an ignored key" {
  with_repo
  printf '*.json\n' > "$CLAUDE_PROJECT_DIR/.gitignore"
  sa_json "$CLAUDE_PROJECT_DIR/drive-sa.json"
  bash_hook "$(GUARD)" 'git add .'
  [ "$(decision)" = none ]
}

@test "ordinary staging and commits pass" {
  with_repo
  printf 'y <- 2\n' >> "$CLAUDE_PROJECT_DIR/code.R"
  bash_hook "$(GUARD)" 'git add code.R && git commit -m "change code"'
  [ "$(decision)" = none ]
  git -C "$CLAUDE_PROJECT_DIR" add code.R
  bash_hook "$(GUARD)" 'git commit -m "change code"'
  [ "$(decision)" = none ]
}

@test "a quoted or escaped path, a \$'...' script and a second find -exec are read" {
  with_repo
  mkdir -p "$CLAUDE_PROJECT_DIR/sub dir" "$CLAUDE_PROJECT_DIR/sp"
  pem 'OPENSSH PRIVATE KEY' "$CLAUDE_PROJECT_DIR/sub dir/k.pem"
  pem 'OPENSSH PRIVATE KEY' "$CLAUDE_PROJECT_DIR/sp/k.pem"
  for c in 'git add "sub dir/k.pem"' 'git add sub\ dir/k.pem' 'git add -- "sub dir"' \
    "bash -c \$'git add sp/k.pem'" \
    "find . -maxdepth 0 -exec sh -c 'true' \\; -exec sh -c 'git add sp/k.pem' \\;"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a -a in a commit message is not the option" {
  with_repo
  pem 'PRIVATE KEY' "$CLAUDE_PROJECT_DIR/code.R"
  for c in 'git commit -m "Document the -a flag"' 'git commit -m "-a means all"' "git commit -m 'x' --trailer 'Note: -a'" \
    'git commit -F msg.txt -- code.R -a'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "denied: $c"; return 1; }
  done
  bash_hook "$(GUARD)" 'git commit -v -a -m "x"'
  [ "$(decision)" = deny ]
}

@test "a key added by git stage, in a folder with an escaped space, or in a watch, flock or system() script is caught" {
  with_repo
  mkdir -p "$CLAUDE_PROJECT_DIR/my dir"
  pem 'OPENSSH PRIVATE KEY' "$CLAUDE_PROJECT_DIR/my dir/k.pem"
  pem 'OPENSSH PRIVATE KEY' "$CLAUDE_PROJECT_DIR/id_key"
  for c in 'git stage id_key' 'cd my\ dir && git add k.pem' 'git -C my\ dir add k.pem' \
    "bash -eo pipefail -c 'git add id_key'" "watch -n 60 'git add id_key'" "flock /tmp/x.lock -c 'git add id_key'" \
    "Rscript -e 'system(\"git add id_key\")'" 'git add id_key>/dev/null'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a key added with a spaced redirection, by a quoted git, or in more runner scripts is caught" {
  with_repo
  pem 'OPENSSH PRIVATE KEY' "$CLAUDE_PROJECT_DIR/id_key"
  for c in 'git add id_key > /dev/null' 'git add id_key 2> err.log' '"git" add id_key' \
    "flock /tmp/x.lock --command='git add id_key'" "sudo -u me watch -n 60 'git add id_key'" \
    "systemd-run --user --scope -q Rscript -e 'system(\"git add id_key\")'" \
    "Rscript -e 'shell(\"git add id_key\")'" "watch --interval=5 'git add id_key'" \
    "bash --rcfile /dev/null -c 'git add id_key'" "echo \$'it\\'s' && git add id_key" \
    "git add R/fit.R \$'it\\'s' id_key"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a pinned Rscript's system() is walked, and git commit-tree is not a commit" {
  with_repo
  pem 'OPENSSH PRIVATE KEY' "$CLAUDE_PROJECT_DIR/id_key"
  bash_hook "$(GUARD)" "Rscript-4.6.1 -e 'system(\"git add id_key\")'"
  [ "$(decision)" = deny ]
  git -C "$CLAUDE_PROJECT_DIR" add id_key
  bash_hook "$(GUARD)" 'git commit -m x'
  [ "$(decision)" = deny ]
  for c in 'git commit-tree -m x HEAD^{tree}' 'git commit-graph write'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "denied: $c"; return 1; }
  done
}

@test "a key added by a quoted git after a brace, a prefix or NAME=value is caught" {
  with_repo
  pem 'OPENSSH PRIVATE KEY' "$CLAUDE_PROJECT_DIR/id_key"
  for c in 'sudo "git" add id_key' "FOO=1 'git' add id_key" '{ "git" add id_key; }'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
}

@test "a key added or committed with several spaces or a line break before the subcommand is caught" {
  with_repo
  pem 'OPENSSH PRIVATE KEY' "$CLAUDE_PROJECT_DIR/id_key"
  for c in 'git  add id_key' "$(printf 'git\t\tadd id_key')" 'git -C .  add id_key' 'cd . &&  git  add id_key' \
    "$(printf 'git -C . \\\n  add id_key')"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
  done
  git -C "$CLAUDE_PROJECT_DIR" add id_key
  bash_hook "$(GUARD)" 'git  commit -m x'
  [ "$(decision)" = deny ]
}
