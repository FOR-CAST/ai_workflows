#!/usr/bin/env bats
#
# guard-host-names.sh: machine names must not reach anything published.
#
# The guard is OFF unless the repo names its own patterns, and it ASKS rather than
# denying, because a machine name is often an ordinary word in the domain (species,
# place, person). Only a human can tell the two apart.

load helpers

GUARD() { echo "$CORE/guard-host-names.sh"; }

POLICY='{"hostPatterns": ["nodeone", "nodetwo"]}'

# A git repo carrying the policy, one committed file, and a .gitignore.
with_host_project() {
  with_policy "$POLICY"
  git -C "$CLAUDE_PROJECT_DIR" config user.email t@example.com
  git -C "$CLAUDE_PROJECT_DIR" config user.name Test
  printf '_hosts.R\n_tmp_*.md\n' > "$CLAUDE_PROJECT_DIR/.gitignore"
  printf 'x <- 1\n' > "$CLAUDE_PROJECT_DIR/code.R"
  git -C "$CLAUDE_PROJECT_DIR" add .gitignore code.R
  git -C "$CLAUDE_PROJECT_DIR" commit -qm init
}

# stage <file> <content>
stage() {
  printf '%s\n' "$2" > "$CLAUDE_PROJECT_DIR/$1"
  git -C "$CLAUDE_PROJECT_DIR" add "$1"
}

## ------------------------------------------------------------------- off --

@test "silent when the repo declares no patterns" {
  isolate_project
  bash_hook "$(GUARD)" 'git commit -m "fix the run on nodeone"'
  [ "$(decision)" = none ]
}

@test "silent on an empty or malformed payload" {
  isolate_project
  hook "$(GUARD)" ''
  [ "$(decision)" = none ]
  hook "$(GUARD)" 'not json'
  [ "$(decision)" = none ]
}

## -------------------------------------------------------- commit messages --

@test "asks when a commit message names a machine" {
  with_host_project
  bash_hook "$(GUARD)" 'git commit -m "rerun on nodeone after the oom"'
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *nodeone* ]]
}

@test "matches regardless of case" {
  with_host_project
  bash_hook "$(GUARD)" 'git commit -m "rerun on NodeOne"'
  [ "$(decision)" = ask ]
}

@test "lists a name once whatever its case" {
  with_host_project
  bash_hook "$(GUARD)" 'git commit -m "NodeOne, then nodeone again"'
  [ "$(reason | head -1 | grep -Eio nodeone | wc -l | tr -d ' ')" = 1 ]
}

@test "passes a clean commit message" {
  with_host_project
  bash_hook "$(GUARD)" 'git commit -m "rerun on a compute node after the oom"'
  [ "$(decision)" = none ]
}

@test "reads --message= and -F alike" {
  with_host_project
  bash_hook "$(GUARD)" 'git commit --message="ran on nodetwo"'
  [ "$(decision)" = ask ]
}

## ------------------------------------------------------------ whole words --
## A pattern is a whole word, and only letters join a word: a longer word that
## contains it -- a species code such as a genus prefix plus an epithet -- is not
## that machine, but a numbered node or an identifier built on the name is.

@test "passes a longer word that contains a machine name" {
  with_host_project
  bash_hook "$(GUARD)" 'git commit -m "add nodeonestro and xnodetwo fixtures"'
  [ "$(decision)" = none ]
  hook "$(GUARD)" "$(write_payload "$CLAUDE_PROJECT_DIR/code.R" 'spp <- c("nodeonestro")')"
  [ "$(decision)" = none ]
}

@test "asks when digits or underscores bound the name" {
  with_host_project
  for t in 'nodeone2:' 'cfg_nodeone_x' 'nodeone_cores <- 8' '12nodetwo'; do
    hook "$(GUARD)" "$(write_payload "$CLAUDE_PROJECT_DIR/code.R" "# $t")"
    [ "$(decision)" = ask ] || { echo "missed: $t"; return 1; }
  done
}

@test "passes staged content where a machine name is only part of a word" {
  with_host_project
  stage fixture.txt 'nodeonestro 0.5 20'
  bash_hook "$(GUARD)" 'git commit'
  [ "$(decision)" = none ]
}

@test "still asks when punctuation bounds the name" {
  with_host_project
  for t in 'nodeone.example.org' 'me@nodeone:~/repo' 'nodeone-gpu' '(nodeone)'; do
    hook "$(GUARD)" "$(write_payload "$CLAUDE_PROJECT_DIR/code.R" "# $t")"
    [ "$(decision)" = ask ] || { echo "missed: $t"; return 1; }
  done
}

@test "lists two names that sit side by side" {
  with_host_project
  bash_hook "$(GUARD)" 'git commit -m "nodeone nodetwo"'
  [[ "$(reason)" == *"nodeone nodetwo"* ]]
  [[ "$(reason)" == *"machine -- nodeone nodetwo "* ]]
}

## ---------------------------------------------------------- matched text --
## The prompt quotes the text around each match, so the person approving can see
## whether the word is a machine or a species, place or person.

@test "quotes the matched text of a commit message" {
  with_host_project
  bash_hook "$(GUARD)" 'git commit -m "rerun on nodeone after the oom"'
  [[ "$(reason)" == *"rerun on nodeone after the oom"* ]]
}

@test "quotes the matched line of a staged file" {
  with_host_project
  stage notes.R '## ran on nodeone'
  bash_hook "$(GUARD)" 'git commit'
  [[ "$(reason)" == *"ran on nodeone"* ]]
}

@test "quotes the matched line of a file write" {
  with_host_project
  hook "$(GUARD)" "$(write_payload "$CLAUDE_PROJECT_DIR/code.R" "$(printf 'x <- 1\nPinus contorta, see nodeone\n')")"
  [[ "$(reason)" == *"Pinus contorta, see nodeone"* ]]
  [[ "$(reason)" != *"x <- 1"* ]]
}

@test "quotes a window around a match deep in a long line" {
  with_host_project
  long="$(printf 'a%.0s' $(seq 300)) ran on nodeone today $(printf 'b%.0s' $(seq 300))"
  hook "$(GUARD)" "$(write_payload "$CLAUDE_PROJECT_DIR/code.R" "$long")"
  [[ "$(reason)" == *"ran on nodeone today"* ]]
  [[ "$(reason)" != *"$(printf 'a%.0s' $(seq 100))"* ]]
}

## ------------------------------------------------------------- publishing --

@test "asks when a PR body names a machine" {
  with_host_project
  bash_hook "$(GUARD)" 'gh pr create --title "speed up" --body "measured on nodetwo"'
  [ "$(decision)" = ask ]
}

@test "asks when an issue comment names a machine" {
  with_host_project
  bash_hook "$(GUARD)" 'gh issue comment 12 --body "reproduced on nodeone"'
  [ "$(decision)" = ask ]
}

## ------------------------------------------------------------ ssh targets --

@test "an ssh target is not a published name" {
  with_host_project
  bash_hook "$(GUARD)" 'ssh nodeone "hostname -s"'
  [ "$(decision)" = none ]
}

@test "an ssh target with a clean commit message still passes" {
  with_host_project
  bash_hook "$(GUARD)" 'ssh nodeone "cd repo && git commit -m \"fix the seed\""'
  [ "$(decision)" = none ]
}

## --------------------------------------------------------- staged content --

@test "asks when staged content names a machine, and says which file" {
  with_host_project
  stage notes.R '## ran on nodeone'
  bash_hook "$(GUARD)" 'git commit'
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *notes.R* ]]
}

@test "ignores staged content in a gitignored file" {
  with_host_project
  printf 'nodes <- c("nodeone")\n' > "$CLAUDE_PROJECT_DIR/_hosts.R"
  bash_hook "$(GUARD)" 'git commit'
  [ "$(decision)" = none ]
}

@test "passes a clean staged diff" {
  with_host_project
  stage notes.R '## ran on a compute node'
  bash_hook "$(GUARD)" 'git commit'
  [ "$(decision)" = none ]
}

@test "does not scan the staged diff for commands that do not commit" {
  with_host_project
  stage notes.R '## ran on nodeone'
  bash_hook "$(GUARD)" 'git status'
  [ "$(decision)" = none ]
}

## ---------------------------------------------------------- file contents --

@test "asks before writing a machine name into a tracked file" {
  with_host_project
  hook "$(GUARD)" "$(write_payload "$CLAUDE_PROJECT_DIR/code.R" '# runs on nodeone')"
  [ "$(decision)" = ask ]
}

@test "allows a machine name in a gitignored file" {
  with_host_project
  hook "$(GUARD)" "$(write_payload "$CLAUDE_PROJECT_DIR/_hosts.R" 'nodes <- c("nodeone")')"
  [ "$(decision)" = none ]
}

@test "allows a machine name in a gitignored draft" {
  with_host_project
  hook "$(GUARD)" "$(write_payload "$CLAUDE_PROJECT_DIR/_tmp_notes.md" 'ran on nodeone')"
  [ "$(decision)" = none ]
}

@test "ignores files outside any repository" {
  with_host_project
  hook "$(GUARD)" "$(write_payload "$BATS_TEST_TMPDIR/loose.R" '# nodeone')"
  [ "$(decision)" = none ]
}

@test "covers an Edit new_string and a multi-edit" {
  with_host_project
  hook "$(GUARD)" "$(jq -nc --arg f "$CLAUDE_PROJECT_DIR/code.R" \
    '{hook_event_name: "PreToolUse", tool_name: "Edit",
      tool_input: {file_path: $f, old_string: "x <- 1", new_string: "x <- 1 # nodetwo"}}')"
  [ "$(decision)" = ask ]

  hook "$(GUARD)" "$(jq -nc --arg f "$CLAUDE_PROJECT_DIR/code.R" \
    '{hook_event_name: "PreToolUse", tool_name: "Edit",
      tool_input: {file_path: $f, edits: [{old_string: "a", new_string: "b"},
                                          {old_string: "c", new_string: "# nodeone"}]}}')"
  [ "$(decision)" = ask ]
}

@test "never runs a repository's fsmonitor command" {
  with_host_project
  printf '#!/bin/sh\ntouch "%s"\n' "$BATS_TEST_TMPDIR/fsmonitor-ran" > "$BATS_TEST_TMPDIR/fsmon"
  chmod +x "$BATS_TEST_TMPDIR/fsmon"
  git -C "$CLAUDE_PROJECT_DIR" config core.fsmonitor "$BATS_TEST_TMPDIR/fsmon"
  hook "$(GUARD)" "$(write_payload "$CLAUDE_PROJECT_DIR/code.R" '# runs on nodeone')"
  [ "$(decision)" = ask ]
  [ ! -e "$BATS_TEST_TMPDIR/fsmonitor-ran" ]
}

@test "passes clean file content" {
  with_host_project
  hook "$(GUARD)" "$(write_payload "$CLAUDE_PROJECT_DIR/code.R" '# runs on a compute node')"
  [ "$(decision)" = none ]
}

## ------------------------------------------------------------- session env --

@test "AI_WORKFLOWS_HOST_PATTERNS works without a policy file" {
  isolate_project
  AI_WORKFLOWS_HOST_PATTERNS='nodeone nodetwo' bash_hook "$(GUARD)" 'git commit -m "on nodetwo"'
  [ "$(decision)" = ask ]
}

@test "AI_WORKFLOWS_HOST_PATTERNS overrides the policy file" {
  with_host_project
  AI_WORKFLOWS_HOST_PATTERNS='nodethree' bash_hook "$(GUARD)" 'git commit -m "on nodeone"'
  [ "$(decision)" = none ]
  AI_WORKFLOWS_HOST_PATTERNS='nodethree' bash_hook "$(GUARD)" 'git commit -m "on nodethree"'
  [ "$(decision)" = ask ]
}

@test "the reason names the policy file that was read, or both names when there is none" {
  with_landis_policy '{"hostPatterns": ["nodeone"]}'
  bash_hook "$(GUARD)" 'git commit -m "on nodeone"'
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *"Names come from .claude/landis-ii-policy.json (hostPatterns, forbiddenTerms, privateTerms, ownRepos)."* ]]
  rm "$CLAUDE_PROJECT_DIR/.claude/landis-ii-policy.json"
  AI_WORKFLOWS_HOST_PATTERNS=nodeone bash_hook "$(GUARD)" 'git commit -m "on nodeone"'
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *"Machine names come from AI_WORKFLOWS_HOST_PATTERNS; other names from the project's policy file (.claude/r-project-policy.json or .claude/landis-ii-policy.json) (forbiddenTerms, privateTerms, ownRepos)."* ]]
}

## ------------------------------------------- forbiddenTerms, privateTerms --
## forbiddenTerms ask everywhere, like hostPatterns. privateTerms are this
## project's own names: fine in its own repos -- its repo, a worktree or clone of
## it, and those in ownRepos -- and asked about only where text would reach another
## repo: a shared package or fork beside it, or a gh issue or PR elsewhere.

TERMS='{"hostPatterns": ["nodeone"], "forbiddenTerms": ["otherclient"], "privateTerms": ["ourproject"]}'

# A project with an origin remote, and a separate repo inside it standing in for
# a package or fork.
with_terms_project() {
  with_policy "$TERMS"
  git -C "$CLAUDE_PROJECT_DIR" config user.email t@example.com
  git -C "$CLAUDE_PROJECT_DIR" config user.name Test
  git -C "$CLAUDE_PROJECT_DIR" remote add origin https://github.com/me/ourproject.git
  printf 'packages/\n' > "$CLAUDE_PROJECT_DIR/.gitignore"
  printf 'x <- 1\n' > "$CLAUDE_PROJECT_DIR/code.R"
  git -C "$CLAUDE_PROJECT_DIR" add .gitignore code.R
  git -C "$CLAUDE_PROJECT_DIR" commit -qm init
  PKG="$CLAUDE_PROJECT_DIR/packages/pkg"
  mkdir -p "$PKG"
  git -C "$PKG" init -q
  git -C "$PKG" config user.email t@example.com
  git -C "$PKG" config user.name Test
}

@test "a session in a repo inside the project counts the project's repo as its own" {
  with_terms_project
  P="$CLAUDE_PROJECT_DIR"
  export CLAUDE_PROJECT_DIR="$PKG"
  hook "$(GUARD)" "$(write_payload "$P/code.R" '# ourproject study area')"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "git -C \"$P\" commit -m 'ourproject: rerun the fits'"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "gh pr create -R me/ourproject -t 'ourproject fits'"
  [ "$(decision)" = none ]
  # the repo the session is in is the project's only when ownRepos lists it
  hook "$(GUARD)" "$(write_payload "$PKG/fit.R" '# ourproject study area')"
  [ "$(decision)" = ask ]
  printf '%s\n' '{"privateTerms": ["ourproject"], "ownRepos": ["pkg"]}' > "$P/.claude/r-project-policy.json"
  hook "$(GUARD)" "$(write_payload "$PKG/fit.R" '# ourproject study area')"
  [ "$(decision)" = none ]
}

@test "a forbidden term asks even in the project's own repo" {
  with_terms_project
  bash_hook "$(GUARD)" 'git commit -m "method taken from otherclient"'
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *otherclient* ]]
  hook "$(GUARD)" "$(write_payload "$CLAUDE_PROJECT_DIR/code.R" '# as in otherclient')"
  [ "$(decision)" = ask ]
}

@test "a private term passes in the project's own repo" {
  with_terms_project
  bash_hook "$(GUARD)" 'git commit -m "ourproject: rerun the fits"'
  [ "$(decision)" = none ]
  hook "$(GUARD)" "$(write_payload "$CLAUDE_PROJECT_DIR/code.R" '# ourproject study area')"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" 'gh pr create --repo me/ourproject --body "ourproject fits"'
  [ "$(decision)" = none ]
}

@test "a private term asks when it would land in another repo" {
  with_terms_project
  hook "$(GUARD)" "$(write_payload "$PKG/R/fit.R" '# tuned for ourproject')"
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *ourproject* ]]
  bash_hook "$(GUARD)" "git -C \"$PKG\" commit -m 'fix for ourproject'"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" 'gh issue create --repo someone/pkg --body "seen in ourproject"'
  [ "$(decision)" = ask ]
}

@test "a private term in another repo's staged changes asks" {
  with_terms_project
  printf '# ourproject\n' > "$PKG/notes.R"
  git -C "$PKG" add notes.R
  bash_hook "$(GUARD)" "cd \"$PKG\" && git commit -m 'add notes'"
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *notes.R* ]]
}

@test "a private term passes in a linked worktree of the project's repo" {
  with_terms_project
  WT="$BATS_TEST_TMPDIR/ourproject-wt"
  git -C "$CLAUDE_PROJECT_DIR" worktree add -q "$WT"
  hook "$(GUARD)" "$(write_payload "$WT/code.R" '# ourproject study area')"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "git -C \"$WT\" commit -m 'ourproject: rerun the fits'"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "cd \"$WT\" && gh pr create --body 'ourproject fits'"
  [ "$(decision)" = none ]
}

@test "a private term passes in a repo listed in ownRepos" {
  TERMS='{"privateTerms": ["ourproject"], "ownRepos": ["ourpkg"]}'
  with_terms_project
  git -C "$PKG" remote add origin https://github.com/me/OurPkg.git
  hook "$(GUARD)" "$(write_payload "$PKG/R/fit.R" '# tuned for ourproject')"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "git -C \"$PKG\" commit -m 'fix for ourproject'"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" 'gh pr create --repo me/ourpkg --body "seen in ourproject"'
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" 'gh pr create --repo me/otherpkg --body "seen in ourproject"'
  [ "$(decision)" = ask ]
}

@test "an ownRepos entry with an owner matches that owner's repo only" {
  TERMS='{"privateTerms": ["ourproject"], "ownRepos": ["me/ourpkg"]}'
  with_terms_project
  bash_hook "$(GUARD)" 'gh issue create --repo Me/OurPkg --body "seen in ourproject"'
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" 'gh issue create --repo someone/ourpkg --body "seen in ourproject"'
  [ "$(decision)" = ask ]
}

@test "ownRepos does not excuse a forbidden term or a machine" {
  TERMS='{"hostPatterns": ["nodeone"], "forbiddenTerms": ["otherclient"], "privateTerms": ["ourproject"], "ownRepos": ["ourpkg"]}'
  with_terms_project
  bash_hook "$(GUARD)" 'gh pr create --repo me/ourpkg --body "as in otherclient"'
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" 'gh pr create --repo me/ourpkg --body "ran on nodeone"'
  [ "$(decision)" = ask ]
}

@test "a read-only gh call to another repo does not move a commit there" {
  with_terms_project
  bash_hook "$(GUARD)" 'git commit -m "ourproject: rerun the fits"; gh pr view 75 -R someone/pkg --json state'
  [ "$(decision)" = none ]
}

@test "a cd later in the command moves the commits after it" {
  with_terms_project
  bash_hook "$(GUARD)" "git status; cd \"$PKG\" && git commit -m 'fix for ourproject'"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "cd \"$PKG\" && git status; cd \"$CLAUDE_PROJECT_DIR\" && git commit -m 'ourproject fits'"
  [ "$(decision)" = none ]
}

@test "a cd inside a subshell ends with it" {
  with_terms_project
  bash_hook "$(GUARD)" "(cd \"$PKG\" && git status); git commit -m 'ourproject fits'"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "(cd \"$PKG\" && git commit -m 'fix for ourproject')"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "cd \"$PKG\"; (cd \"$CLAUDE_PROJECT_DIR\" && git status); git commit -m 'fix for ourproject'"
  [ "$(decision)" = ask ]
}

@test "a here-string is not a heredoc" {
  with_terms_project
  cmd="$(printf 'cat <<< x\ncd "%s"\ngit commit -m %s' "$PKG" "'fix for ourproject'")"
  bash_hook "$(GUARD)" "$cmd"
  [ "$(decision)" = ask ]
}

@test "gh without --repo acts on the repo gh would pick" {
  TERMS='{"privateTerms": ["ourproject"], "ownRepos": ["me/ourpkg"]}'
  with_terms_project
  git -C "$PKG" remote add origin https://github.com/me/ourpkg.git
  bash_hook "$(GUARD)" "cd \"$PKG\" && gh pr create --body 'seen in ourproject'"
  [ "$(decision)" = none ]
  # an upstream remote is the one gh takes when it cannot prompt
  git -C "$PKG" remote add upstream https://github.com/someone/ourpkg.git
  bash_hook "$(GUARD)" "cd \"$PKG\" && gh pr create --body 'seen in ourproject'"
  [ "$(decision)" = ask ]
  # unless gh repo set-default chose another
  git -C "$PKG" config remote.origin.gh-resolved base
  bash_hook "$(GUARD)" "cd \"$PKG\" && gh pr create --body 'seen in ourproject'"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "cd \"$PKG\" && GH_REPO=someone/ourpkg gh pr create --body 'seen in ourproject'"
  [ "$(decision)" = ask ]
  # the project's own repo, when it is a fork, sends gh to its upstream
  git -C "$CLAUDE_PROJECT_DIR" remote add upstream https://github.com/someone/ourproject.git
  bash_hook "$(GUARD)" "gh pr create --body 'ourproject fits'"
  [ "$(decision)" = ask ]
  # a commit whose message mentions gh is still a commit in this repo
  bash_hook "$(GUARD)" "git commit -m 'ourproject: open it with gh pr create'"
  [ "$(decision)" = none ]
}

@test "ssh options before the git command are not message flags" {
  with_host_project
  printf 'Host nodeone\n  User me\n' > "$BATS_TEST_TMPDIR/sshcfg"
  bash_hook "$(GUARD)" 'ssh -t nodeone "cd /x && git commit -m \"fix the seed\""'
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" 'ssh -n nodeone git commit -m "fix the seed"'
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "ssh -F $BATS_TEST_TMPDIR/sshcfg box git commit -m 'fix the seed'"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" 'ssh -t nodeone "git commit -m \"ran on nodetwo\""'
  [ "$(decision)" = ask ]
}

@test "a clone of the project's repo is the project's own" {
  with_terms_project
  CL="$BATS_TEST_TMPDIR/clone"
  git clone -q "$CLAUDE_PROJECT_DIR" "$CL"
  git -C "$CL" remote set-url origin https://github.com/me/ourproject.git
  hook "$(GUARD)" "$(write_payload "$CL/code.R" '# ourproject study area')"
  [ "$(decision)" = none ]
}

@test "a pathspec after the message is not published" {
  with_terms_project
  bash_hook "$(GUARD)" "git -C \"$PKG\" commit --only -m 'bound memory' -- $BATS_TEST_TMPDIR/ourproject.worktrees/pkg/R/fit.R"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "git -C \"$PKG\" commit -m 'bound memory' $BATS_TEST_TMPDIR/ourproject.worktrees/pkg/R/fit.R"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "git -C \"$PKG\" commit --only -m 'fix for ourproject' -- R/fit.R"
  [ "$(decision)" = ask ]
}

@test "reads a message given in combined short flags" {
  with_host_project
  for c in 'git commit -am "ran on nodeone"' 'git commit -qm "ran on nodeone"' 'git commit -asm "ran on nodeone"'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
  printf 'ran on nodetwo\n' > "$BATS_TEST_TMPDIR/msg.txt"
  bash_hook "$(GUARD)" "git commit -aF $BATS_TEST_TMPDIR/msg.txt"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" 'git commit --amend --no-edit'
  [ "$(decision)" = none ]
}

@test "git -C after other global options still names the repo" {
  with_terms_project
  bash_hook "$(GUARD)" "git -c core.x=y -C \"$PKG\" commit -m 'fix for ourproject'"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "git -C \"$PKG\" -c core.x=y commit -m 'fix for ourproject'"
  [ "$(decision)" = ask ]
}

@test "a cd to a quoted path with spaces moves the commit" {
  with_terms_project
  SP="$BATS_TEST_TMPDIR/my pkg"
  mkdir -p "$SP"
  git -C "$SP" init -q
  bash_hook "$(GUARD)" "cd \"$SP\" && git commit -m 'fix for ourproject'"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "git -C '$SP' commit -m 'fix for ourproject'"
  [ "$(decision)" = ask ]
}

@test "a variable set earlier in the command is read" {
  with_terms_project
  bash_hook "$(GUARD)" "W=$PKG; cd \$W && git commit -m 'fix for ourproject'"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "W=\"$PKG\"; git -C \"\${W}\" commit -m 'fix for ourproject'"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "WX=$CLAUDE_PROJECT_DIR; W=$PKG; git -C \$WX commit -m 'ourproject fits'"
  [ "$(decision)" = none ]
  D="$BATS_TEST_TMPDIR/drafts"
  mkdir -p "$D"
  printf 'seen in ourproject\n' > "$D/pr.md"
  bash_hook "$(GUARD)" "D=$D; gh pr create --repo someone/pkg --body-file \"\$D/pr.md\""
  [ "$(decision)" = ask ]
}

@test "a folder the guard cannot resolve counts as another repo" {
  with_terms_project
  bash_hook "$(GUARD)" "cd \$NOT_SET && git commit -m 'fix for ourproject'"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "git -C \"\$NOT_SET\" commit -m 'fix for ourproject'"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "git init -q $BATS_TEST_TMPDIR/new && cd $BATS_TEST_TMPDIR/new && git commit -m 'ourproject tools'"
  [ "$(decision)" = ask ]
  # a commit there is asked about even with a clean message: what it records
  # cannot be read
  bash_hook "$(GUARD)" "cd \$NOT_SET && git commit -m 'fix the seed'"
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *"cannot work out"* ]]
  bash_hook "$(GUARD)" "cd \$NOT_SET && git status"
  [ "$(decision)" = none ]
  # folders the guard can work out
  bash_hook "$(GUARD)" "git -C \$(git rev-parse --show-toplevel) commit -m 'ourproject fits'"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "cd \"\$(git rev-parse --show-toplevel)\" && git commit -m 'ourproject fits'"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "cd \"\$(pwd)\" && git commit -m 'ourproject fits'"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "W=\$(git rev-parse --show-toplevel); cd \$W && git commit -m 'ourproject fits'"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "cd \"\$PWD/packages/pkg\" && git commit -m 'fix for ourproject'"
  [ "$(decision)" = ask ]
  export AIWF_TEST_DIR="$CLAUDE_PROJECT_DIR"
  bash_hook "$(GUARD)" "cd \"\$AIWF_TEST_DIR\" && git commit -m 'ourproject fits'"
  unset AIWF_TEST_DIR
  [ "$(decision)" = none ]
}

@test "cd -- <dir>, cd -P <dir> and pushd <dir> move the commit" {
  with_terms_project
  for c in "cd -- \"$PKG\"" "cd -P \"$PKG\"" "pushd \"$PKG\" >/dev/null"; do
    bash_hook "$(GUARD)" "$c && git commit -m 'fix for ourproject'"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
  bash_hook "$(GUARD)" "cd \"$PKG\"; cd; cd \"$CLAUDE_PROJECT_DIR\" && git commit -m 'ourproject fits'"
  [ "$(decision)" = none ]
}

@test "git's other global options before the subcommand" {
  with_terms_project
  for c in "git --no-pager commit" "git -P commit" "git -p commit" "/usr/bin/git commit" \
    "git --literal-pathspecs commit" "git --namespace x commit"; do
    bash_hook "$(GUARD)" "$c -m 'ran on nodeone'"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
  for c in "git --git-dir=$PKG/.git commit" "git --git-dir \"$PKG/.git\" --work-tree \"$PKG\" commit" \
    "git -C \"$CLAUDE_PROJECT_DIR\" --work-tree=packages/pkg commit"; do
    bash_hook "$(GUARD)" "$c -m 'fix for ourproject'"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
  printf '# ran on nodeone\n' > "$CLAUDE_PROJECT_DIR/code.R"
  git -C "$CLAUDE_PROJECT_DIR" add code.R
  bash_hook "$(GUARD)" 'git --no-pager commit -m "update code"'
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *code.R* ]]
}

@test "a clone of the project's local checkout is the project's own" {
  with_terms_project
  CL="$BATS_TEST_TMPDIR/clone"
  git clone -q "$CLAUDE_PROJECT_DIR" "$CL"
  hook "$(GUARD)" "$(write_payload "$CL/code.R" '# ourproject study area')"
  [ "$(decision)" = none ]
  git -C "$CL" remote set-url origin "file://$CLAUDE_PROJECT_DIR"
  hook "$(GUARD)" "$(write_payload "$CL/code.R" '# ourproject study area')"
  [ "$(decision)" = none ]
  git -C "$CL" remote set-url origin "$PKG"
  hook "$(GUARD)" "$(write_payload "$CL/code.R" '# ourproject study area')"
  [ "$(decision)" = ask ]
}

@test "GH_REPO set earlier in the command or in the environment names gh's repo" {
  with_terms_project
  bash_hook "$(GUARD)" "export GH_REPO=someone/pkg; gh pr create --body 'seen in ourproject'"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "export GH_REPO=me/ourproject; gh pr create --body 'ourproject fits'"
  [ "$(decision)" = none ]
  export GH_REPO=someone/pkg
  bash_hook "$(GUARD)" "gh pr create --body 'seen in ourproject'"
  unset GH_REPO
  [ "$(decision)" = ask ]
}

@test "gh repo create and edit act on the repo they name" {
  with_terms_project
  for c in "gh repo edit someone/pkg -d 'tools for ourproject'" \
    "gh repo create someone/newthing --description 'tools for ourproject'" \
    "gh repo create --public newthing -d 'tools for ourproject'" \
    "gh repo create -d 'tools for ourproject'"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
  for c in "gh repo edit -d 'ourproject analyses'" "gh repo edit me/ourproject -d 'ourproject analyses'"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "asked: $c"; return 1; }
  done
  printf '%s\n' '{"privateTerms": ["ourproject"], "ownRepos": ["ourpkg"]}' > "$CLAUDE_PROJECT_DIR/.claude/r-project-policy.json"
  bash_hook "$(GUARD)" "gh repo create ourpkg --private -d 'utilities for ourproject'"
  [ "$(decision)" = none ]
}

@test "a --repo mentioned inside the message does not choose the repo" {
  with_terms_project
  bash_hook "$(GUARD)" "gh pr create --body 'ourproject: see gh run list --repo me/ourproject' -R someone/pkg"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "gh issue create --body \"set GH_REPO=me/ourproject for ourproject\" --repo someone/pkg"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "gh pr create --repo \"me/ourproject\" --body 'ourproject fits'"
  [ "$(decision)" = none ]
}

@test "a gist is never one of the project's repos, and its files are read" {
  with_terms_project
  bash_hook "$(GUARD)" "gh gist create --desc 'ourproject timings'"
  [ "$(decision)" = ask ]
  D="$BATS_TEST_TMPDIR/ourproject-drafts"
  mkdir -p "$D"
  printf 'timings per batch\n' > "$D/t.txt"
  for c in "gh gist create $D/t.txt --desc timings" "gh gist create -d timings $D/t.txt" "gh gist edit abc123 -a $D/t.txt"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "path scanned: $c"; return 1; }
  done
  printf 'timings per batch, ran on nodeone\n' > "$D/t.txt"
  for c in "gh gist create $D/t.txt --desc timings" "gh gist create -d timings $D/t.txt" "gh gist edit abc123 -a $D/t.txt" \
    "cat $D/t.txt | gh gist create -"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "text missed: $c"; return 1; }
  done
}

@test "a path on a gh command line is not published" {
  with_host_project
  bash_hook "$(GUARD)" 'gh release create v1 --notes first /mnt/nodeone/out.tar'
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" 'gh release create v1 --notes /nodeone-notes'
  [ "$(decision)" = ask ]
}

@test "a merge message is published" {
  with_terms_project
  for c in "git merge -m 'ran on nodeone' feature" "git merge --no-ff -m 'ran on nodeone' feature" \
    "git commit -m fix && git merge -m 'ran on nodeone' feature" "git -C \"$PKG\" merge -m 'fix for ourproject' feature"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
  bash_hook "$(GUARD)" 'git merge --ff-only origin/nodeone-fixes'
  [ "$(decision)" = none ]
}

@test "gh api fields that would be published are read" {
  with_terms_project
  F="$BATS_TEST_TMPDIR/body.md"
  printf 'seen in ourproject\n' > "$F"
  for c in "gh api repos/someone/pkg/issues/1/comments -f body='seen in ourproject'" \
    "gh api /repos/someone/pkg/issues -f title=x -F body=@$F" \
    "gh api repos/someone/pkg/issues --input $F" \
    "gh api --method POST repos/someone/pkg/issues --raw-field 'body=seen in ourproject'" \
    "gh api repos/me/ourproject/issues -f body='ran on nodeone'" \
    "gh api graphql -f query='mutation { addComment(input: {subjectId: \"x\", body: \"ourproject\"}) { clientMutationId } }'" \
    "git commit -m fix && gh api repos/someone/pkg/issues -f body='ran on nodeone'" \
    "cat $F | gh api repos/someone/pkg/issues -F body=@-"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
  for c in "gh api repos/me/ourproject/issues/1/comments -f body='ourproject fits'" \
    "gh api 'repos/{owner}/{repo}/issues/1/comments' -f body='ourproject fits'" \
    "gh api -X GET search/issues -f q='ourproject'" \
    "gh api repos/someone/pkg/pulls --jq '.[].title'" \
    "gh api graphql -f query='{ repository(owner: \"me\", name: \"ourproject\") { id } }'"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "asked: $c"; return 1; }
  done
}

@test "a commit that names paths, or -a, is checked against the text it records" {
  with_host_project
  printf '# ran on nodeone\n' > "$CLAUDE_PROJECT_DIR/code.R"
  for c in 'git commit --only -m fix -- code.R' 'git commit -m fix code.R' 'git commit -am fix' \
    'git commit -i -m fix code.R'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
    [[ "$(reason)" == *code.R* ]] || { echo "file not named: $c"; return 1; }
  done
  bash_hook "$(GUARD)" 'git commit -m fix'
  [ "$(decision)" = none ]
  printf 'host <- "nodeone"\n' > "$CLAUDE_PROJECT_DIR/new.R"
  bash_hook "$(GUARD)" "git add new.R && git commit -m 'add new'"
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *new.R* ]]
  # a gitignored file is not staged by git add .
  printf 'nodeone\n' > "$CLAUDE_PROJECT_DIR/_hosts.R"
  printf '.claude/\n' >> "$CLAUDE_PROJECT_DIR/.gitignore"
  git -C "$CLAUDE_PROJECT_DIR" checkout -q -- code.R
  rm "$CLAUDE_PROJECT_DIR/new.R"
  bash_hook "$(GUARD)" "git add . && git commit -m 'tidy'"
  [ "$(decision)" = none ]
}

@test "a commit of named paths leaves out what else is staged" {
  with_host_project
  stage other.R '# ran on nodeone'
  printf 'y <- 2\n' > "$CLAUDE_PROJECT_DIR/code.R"
  for c in 'git commit --only -m fix -- code.R' 'git commit -m fix code.R' 'git commit -o -m fix code.R'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "asked: $c"; return 1; }
  done
  # with --include, or with no paths, the index is recorded too
  for c in 'git commit -i -m fix code.R' 'git commit -m fix' 'git add code.R && git commit -m fix'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
  # a file a git add stages is recorded only when the commit names it
  printf 'host <- "nodeone"\n' > "$CLAUDE_PROJECT_DIR/new.R"
  git -C "$CLAUDE_PROJECT_DIR" rm -q --cached other.R
  bash_hook "$(GUARD)" "git add new.R && git commit -m fix -- code.R"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "git add new.R && git commit -m fix -- code.R new.R"
  [ "$(decision)" = ask ]
}

@test "a file forced past .gitignore by git add -f is checked" {
  with_host_project
  printf 'nodeone\n' > "$CLAUDE_PROJECT_DIR/_hosts.R"
  printf '.claude/\n' >> "$CLAUDE_PROJECT_DIR/.gitignore"
  bash_hook "$(GUARD)" "git add -f _hosts.R && git commit -m 'add hosts'"
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *_hosts.R* ]]
  bash_hook "$(GUARD)" "git add _hosts.R && git commit -m 'add hosts'"
  [ "$(decision)" = none ]
}

@test "a commit in a ( ) subshell, or on a branch with no commit yet, is checked" {
  with_host_project
  printf 'host <- "nodeone"\n' > "$CLAUDE_PROJECT_DIR/new.R"
  for c in "(git add new.R && git commit -m 'add new')" "(git commit -m fix new.R)"; do
    git -C "$CLAUDE_PROJECT_DIR" add new.R
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
    git -C "$CLAUDE_PROJECT_DIR" rm -q --cached new.R
  done
  N="$BATS_TEST_TMPDIR/newrepo"
  mkdir -p "$N"
  git -C "$N" init -q
  printf '# built on nodeone\n' > "$N/README.md"
  git -C "$N" add README.md
  for c in "git -C \"$N\" commit -m init README.md" "git -C \"$N\" commit -m init -- README.md"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
}

@test "in another repo the commit scan runs none of its fsmonitor or filters" {
  with_terms_project
  M="$BATS_TEST_TMPDIR/ran"
  printf '#!/bin/sh\ntouch "%s.$1"\ncat\n' "$M" > "$BATS_TEST_TMPDIR/hook.sh"
  chmod +x "$BATS_TEST_TMPDIR/hook.sh"
  printf 'x <- 1\n' > "$PKG/fit.R"
  git -C "$PKG" add fit.R
  git -C "$PKG" commit -qm init
  git -C "$PKG" config core.fsmonitor "$BATS_TEST_TMPDIR/hook.sh fsmonitor"
  git -C "$PKG" config filter.mark.clean "$BATS_TEST_TMPDIR/hook.sh clean"
  git -C "$PKG" config diff.mark.textconv "$BATS_TEST_TMPDIR/hook.sh textconv"
  printf '*.R filter=mark diff=mark\n' > "$PKG/.gitattributes"
  printf '# ourproject fits\n' >> "$PKG/fit.R"
  bash_hook "$(GUARD)" "git -C \"$PKG\" commit -m fix fit.R"
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *fit.R* ]]
  bash_hook "$(GUARD)" "git -C \"$PKG\" commit -am fix"
  bash_hook "$(GUARD)" "git -C \"$PKG\" add fit.R && git -C \"$PKG\" commit -m fix"
  ls "$M".* 2>/dev/null && return 1
  return 0
}

@test "a folder laid out as a git directory, holding the policy file, is not the project's repo" {
  in_git_dir_lookalike "$TERMS"
  for c in 'git -C .. commit -am x' 'git -C .. commit -m x notes.txt'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "decided $(decision): $c"; return 1; }
  done
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
  # git itself, finding bare repos as it does by default, runs the folder's filter
  git -c safe.bareRepository=all -C "$E" ls-files -m >/dev/null 2>&1
  [ -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "a session in a folder of a git-directory lookalike runs none of its filters" {
  in_git_dir_lookalike "$TERMS"
  export CLAUDE_PROJECT_DIR="$E/plain"
  mkdir -p "$CLAUDE_PROJECT_DIR"
  for c in 'git commit -am x' 'git -C .. commit -m x notes.txt'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "decided $(decision): $c"; return 1; }
  done
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "a session opened in a git-directory lookalike runs none of its filters" {
  in_git_dir_lookalike "$TERMS"
  export CLAUDE_PROJECT_DIR="$E"
  for c in 'git commit -am x' 'git commit -m x notes.txt'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "decided $(decision): $c"; return 1; }
  done
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "a policy file in a folder of the project's repo makes that repo the project's" {
  with_terms_project
  P="$CLAUDE_PROJECT_DIR"
  mkdir -p "$P/packages/.claude"
  mv "$P/.claude/r-project-policy.json" "$P/packages/.claude/"
  export CLAUDE_PROJECT_DIR="$PKG"
  bash_hook "$(GUARD)" "git -C \"$P\" commit -m 'ourproject: rerun the fits'"
  [ "$(decision)" = none ]
}

@test "the name of a file a commit, gist or release adds is published" {
  with_host_project
  T="$BATS_TEST_TMPDIR"
  mkdir -p "$T/nodeone"
  printf 'clean text\n' > "$T/nodeone_report.html"
  printf 'clean text\n' > "$T/nodeone/report.html"
  printf 'x <- 2\n' > "$CLAUDE_PROJECT_DIR/nodeone_notes.R"
  for c in "gh release create v1 --notes x $T/nodeone_report.html" "gh release upload v1 $T/nodeone_report.html" \
    "gh gist create $T/nodeone_report.html" "gh gist create -f nodeone.txt -" \
    "git add nodeone_notes.R && git commit -m 'add notes'"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
  git -C "$CLAUDE_PROJECT_DIR" add nodeone_notes.R
  bash_hook "$(GUARD)" "git commit -m 'add notes'"
  [ "$(decision)" = ask ]
  # the folders of a path are not published
  for c in "gh release upload v1 $T/nodeone/report.html" "gh gist create $T/nodeone/report.html"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "asked: $c"; return 1; }
  done
}

@test "--trailer and --author values are published" {
  with_terms_project
  for c in "git -C \"$PKG\" commit --trailer 'Reported-by: ourproject team' -m fix" \
    "git -C \"$PKG\" commit --author='ourproject <a@example.com>' -m fix" \
    "git commit --trailer 'Tested-on: nodeone' -m fix"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
}

@test "a message held in \$(cat <<EOF ...) is read whatever words it holds" {
  with_host_project
  for body in 'Run the eval step on nodeone' 'Call bash -c on nodeone' 'cd into the nodeone folder' \
    'git add the nodeone notes'; do
    c="$(printf "git commit -m \"\$(cat <<'EOF'\n%s\nEOF\n)\"" "$body")"
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $body"; return 1; }
  done
}

@test "a commit a shell runs, from a pipe too, is checked" {
  with_host_project
  stage notes.R '# ran on nodeone'
  for c in "bash -c 'git commit -m wip'" "echo 'git commit -m wip' | bash" \
    "$(printf "cat <<'EOF' | sh\ngit commit -m wip\nEOF")" "git -C \$(git rev-parse --show-toplevel) commit -m wip"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
}

@test "a folder from \$PWD is worked out, and -uall is not -a" {
  with_host_project
  printf '# ran on nodeone\n' >> "$CLAUDE_PROJECT_DIR/code.R"
  for c in 'D=$PWD; git -C "$D" commit -m tidy' 'git commit -uall -m tidy' 'git commit -mall'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "asked: $c"; return 1; }
  done
  bash_hook "$(GUARD)" 'git commit -qam tidy'
  [ "$(decision)" = ask ]
}

@test "a title read with \$(head -1 <file>) is the file's text, not its path" {
  with_terms_project
  D="$BATS_TEST_TMPDIR/ourproject/_tmp"
  mkdir -p "$D"
  printf 'Fill the stand age map\n\nBody.\n' > "$D/pr.md"
  for c in "gh pr create -R someone/pkg --title \"\$(head -1 $D/pr.md)\" --body x" \
    "gh pr create -R someone/pkg --title x --body \"\$(tail -n +3 $D/pr.md)\""; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "asked: $c"; return 1; }
  done
  printf 'Fill the stand age map for ourproject\n' > "$D/pr.md"
  bash_hook "$(GUARD)" "gh pr create -R someone/pkg --title \"\$(head -n 1 $D/pr.md)\" --body x"
  [ "$(decision)" = ask ]
}

@test "a gist made from what is piped in is checked" {
  with_terms_project
  bash_hook "$(GUARD)" 'echo otherclient | gh gist create'
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" 'echo "some notes" | gh gist create -d notes'
  [ "$(decision)" = none ]
}

@test "git add -A from a subfolder, and -f among other short options, are read in full" {
  with_host_project
  mkdir -p "$CLAUDE_PROJECT_DIR/sub"
  printf 'x <- 2\n' > "$CLAUDE_PROJECT_DIR/sub/fit.R"
  printf '# ran on nodeone\n' > "$CLAUDE_PROJECT_DIR/top.R"
  bash_hook "$(GUARD)" "cd sub && git add -A && git commit -m ok"
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *top.R* ]]
  rm "$CLAUDE_PROJECT_DIR/top.R"
  printf 'host <- "nodeone"\n' > "$CLAUDE_PROJECT_DIR/_hosts.R"
  for c in 'git add -fv _hosts.R && git commit -m ok' 'git add -vf _hosts.R && git commit -m ok' \
    'git add -Af && git commit -m ok'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
}

@test "the new name of a renamed file is published" {
  with_host_project
  git -C "$CLAUDE_PROJECT_DIR" mv code.R nodeone.R
  bash_hook "$(GUARD)" "git commit -m rename"
  [ "$(decision)" = ask ]
}

@test "a commit's pathspecs are not published; its message and trailers are" {
  with_host_project
  printf 'x <- 1\n' > "$CLAUDE_PROJECT_DIR/nodeone_run.R"
  git -C "$CLAUDE_PROJECT_DIR" add nodeone_run.R
  git -C "$CLAUDE_PROJECT_DIR" commit -qm "add run"
  printf 'y <- 2\n' >> "$CLAUDE_PROJECT_DIR/nodeone_run.R"
  for c in "git commit -m tidy nodeone_run.R" "git commit -m 'tidy' \"nodeone_run.R\"" \
    "git commit -i -m tidy ./nodeone_run.R" \
    "$(printf "git commit -m \"\$(cat <<'EOF'\nDon't stop at (this quote\nEOF\n)\" nodeone_run.R")"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "asked: $c"; return 1; }
  done
  for c in "git commit -m nodeone nodeone_run.R" \
    "git commit -m tidy nodeone_run.R --trailer 'Ran-on: nodeone'"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
}

@test "a link a commit adds is read as its target, a FIFO or binary file not at all" {
  with_host_project
  ln -s nodeone_data.csv "$CLAUDE_PROJECT_DIR/data.csv"
  bash_hook "$(GUARD)" "git add data.csv && git commit -m 'add data'"
  [ "$(decision)" = ask ]
  rm "$CLAUDE_PROJECT_DIR/data.csv"
  printf 'x\000nodeone\n' > "$CLAUDE_PROJECT_DIR/blob.bin"
  bash_hook "$(GUARD)" "git add blob.bin && git commit -m 'add blob'"
  [ "$(decision)" = none ]
  rm "$CLAUDE_PROJECT_DIR/blob.bin"
  mkfifo "$BATS_TEST_TMPDIR/fifo"
  ln -s "$BATS_TEST_TMPDIR/fifo" "$CLAUDE_PROJECT_DIR/pipe.txt"
  # the guard must not block on the FIFO; macOS has no timeout(1), so wait here
  bash_payload "git add pipe.txt && git commit -m 'add pipe'" >"$BATS_TEST_TMPDIR/payload"
  "$(GUARD)" <"$BATS_TEST_TMPDIR/payload" >/dev/null 2>&1 &
  pid=$!
  for _ in $(seq 40); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
  if kill -0 "$pid" 2>/dev/null; then kill "$pid"; echo "the guard blocked on the FIFO"; return 1; fi
  wait "$pid"
}

@test "a submodule of a linked worktree is read like the same submodule in place" {
  with_host_project
  M="$BATS_TEST_TMPDIR/module"
  git init -q "$M"
  git -C "$M" config user.email t@example.com
  git -C "$M" config user.name Test
  printf '# first run on nodeone\nx <- 1\n' > "$M/old.R"
  git -C "$M" add old.R
  git -C "$M" commit -qm init
  git -C "$CLAUDE_PROJECT_DIR" -c protocol.file.allow=always submodule add -q "$M" sub 2>/dev/null
  git -C "$CLAUDE_PROJECT_DIR" commit -qm "add sub"
  W="$BATS_TEST_TMPDIR/wt"
  git -C "$CLAUDE_PROJECT_DIR" worktree add -q "$W" 2>/dev/null
  git -C "$W" -c protocol.file.allow=always submodule update --init -q 2>/dev/null
  for d in "$CLAUDE_PROJECT_DIR/sub" "$W/sub"; do
    printf 'y <- 2\n' >> "$d/old.R"
    bash_hook "$(GUARD)" "git -C \"$d\" commit -m tidy old.R"
    [ "$(decision)" = none ] || { echo "asked in $d"; return 1; }
  done
}

@test "a file added through a link or a .. path is still checked" {
  with_host_project
  O="$BATS_TEST_TMPDIR/elsewhere"
  mkdir -p "$O"
  ln -s "$CLAUDE_PROJECT_DIR" "$BATS_TEST_TMPDIR/link"
  printf 'host <- "nodeone"\n' > "$CLAUDE_PROJECT_DIR/new.R"
  printf '# ran on nodeone\n' > "$CLAUDE_PROJECT_DIR/code.R"
  for c in "git add \"$O/../$(basename "$CLAUDE_PROJECT_DIR")/new.R\" && git commit -m 'add new'" \
    "git add \"$BATS_TEST_TMPDIR/link/new.R\" && git commit -m 'add new'" \
    "git commit -m fix \"$BATS_TEST_TMPDIR/link/code.R\""; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
}

@test "\$(cat file) is read only where the shell would run it" {
  with_host_project
  printf 'nodeone\n' > "$CLAUDE_PROJECT_DIR/_hosts.R"
  bash_hook "$(GUARD)" "git commit -m 'explain \$(cat _hosts.R)'"
  [ "$(decision)" = none ]
  cmd="$(printf "git commit -F - <<'EOF'\nsee \$(cat _hosts.R)\nEOF")"
  bash_hook "$(GUARD)" "$cmd"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "git commit -m \"see \$(cat _hosts.R)\""
  [ "$(decision)" = ask ]
  cmd="$(printf "git commit -F - <<EOF\nsee \$(cat _hosts.R)\nEOF")"
  bash_hook "$(GUARD)" "$cmd"
  [ "$(decision)" = ask ]
}

## ------------------------------------------------------ what is published --
## Only what a command publishes is scanned: its message arguments, and the text of
## the files it reads them from. Paths on the command line and the other commands
## chained to it are not published.

@test "a body file is read for its text, and its path is not scanned" {
  with_terms_project
  D="$BATS_TEST_TMPDIR/-home-me-ourproject/nodeone"
  mkdir -p "$D"
  printf 'Bound memory per batch.\n' > "$D/pr.md"
  bash_hook "$(GUARD)" "gh pr create --repo someone/pkg --title 'Bound memory' --body-file $D/pr.md && rm $D/pr.md"
  [ "$(decision)" = none ]
  printf 'Bound memory per batch, as ourproject needs.\n' > "$D/pr.md"
  bash_hook "$(GUARD)" "gh pr create --repo someone/pkg --title 'Bound memory' --body-file $D/pr.md"
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *"as ourproject needs"* ]]
}

@test "every form of message file is read for its text" {
  with_host_project
  D="$BATS_TEST_TMPDIR/nodeone-drafts"
  mkdir -p "$D"
  printf 'x\n' > "$CLAUDE_PROJECT_DIR/_tmp_msg.md"
  forms=(
    "git commit -F $D/msg.md"
    "git commit --file=$D/msg.md"
    "git tag -a v1 -F '$D/msg.md'"
    "gh pr create --body-file $D/msg.md"
    "gh pr create --body-file=\"$D/msg.md\""
    "gh pr create --body-file \"$D\"/msg.md"
    "gh issue create -F $D/msg.md"
    "gh release create v1 --notes-file $D/msg.md"
    "gh pr comment 3 --body \"\$(cat $D/msg.md)\""
  )
  printf 'Bound memory per batch.\n' > "$D/msg.md"
  for c in "${forms[@]}"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "path scanned: $c"; return 1; }
  done
  printf 'Bound memory per batch; ran on nodetwo.\n' > "$D/msg.md"
  for c in "${forms[@]}"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "text missed: $c"; return 1; }
  done
  printf 'ran on nodetwo\n' > "$CLAUDE_PROJECT_DIR/_tmp_msg.md"
  bash_hook "$(GUARD)" 'gh pr create --body-file _tmp_msg.md'
  [ "$(decision)" = ask ]
}

@test "a command chained after the message is not part of it" {
  with_host_project
  bash_hook "$(GUARD)" 'git commit -m "fix the seed" && scp out.tar nodeone:/var/tmp/ && ssh nodetwo "ls"'
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" 'git commit -m "fix the seed" 2>&1 | tee /var/tmp/nodeone.log; echo nodetwo'
  [ "$(decision)" = none ]
}

@test "a separator inside the quoted message does not end it" {
  with_host_project
  bash_hook "$(GUARD)" 'git commit -m "fix the seed; then rerun on nodeone && compare"'
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "git commit -m 'fix the seed | rerun on nodeone'"
  [ "$(decision)" = ask ]
}

@test "reads a message from a heredoc, and not the commands after it" {
  with_host_project
  # read, not $(cat <<'CMD' ...): bash 3.2 cannot parse a heredoc inside $( )
  IFS= read -r -d '' cmd <<'CMD' || true
git commit -q -F - -- code.R <<'EOF'
Label the area figure's lines

Measured on nodeone.
EOF
git log --oneline -1
CMD
  cmd="${cmd%?}"
  bash_hook "$(GUARD)" "$cmd"
  [ "$(decision)" = ask ]
  IFS= read -r -d '' cmd <<'CMD' || true
git commit -m "$(cat <<'EOF'
Label the figure's lines; measured on nodeone
EOF
)"
CMD
  cmd="${cmd%?}"
  bash_hook "$(GUARD)" "$cmd"
  [ "$(decision)" = ask ]
  IFS= read -r -d '' cmd <<'CMD' || true
git commit -q -F - -- code.R <<'EOF'
Label the area figure's lines
EOF
scp b.bundle nodeone:/var/tmp/; ssh nodetwo "git fetch"
CMD
  cmd="${cmd%?}"
  bash_hook "$(GUARD)" "$cmd"
  [ "$(decision)" = none ]
}

@test "a message read from stdin is read from the pipe or file that feeds it" {
  with_host_project
  D="$BATS_TEST_TMPDIR/nodeone-drafts"
  mkdir -p "$D"
  printf 'Bound memory per batch.\n' > "$D/msg.md"
  forms=(
    "cat $D/msg.md | gh pr create --body-file -"
    "gh pr create --body-file - < $D/msg.md"
    "git commit -F /dev/stdin < $D/msg.md"
  )
  for c in "${forms[@]}"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "path scanned: $c"; return 1; }
  done
  printf 'Bound memory; ran on nodetwo.\n' > "$D/msg.md"
  for c in "${forms[@]}"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "text missed: $c"; return 1; }
  done
  bash_hook "$(GUARD)" "printf 'ran on nodeone\n' | git commit -F -"
  [ "$(decision)" = ask ]
  cmd="$(printf "cat <<'EOF' | gh pr create --title x --body-file -\nRan on nodeone.\nEOF")"
  bash_hook "$(GUARD)" "$cmd"
  [ "$(decision)" = ask ]
  # a pipe into a command that does not read its message from stdin
  bash_hook "$(GUARD)" "echo nodeone | git commit -m 'fix the seed'"
  [ "$(decision)" = none ]
}

@test "a quoted message that mentions a flag or a < keeps its text" {
  with_terms_project
  bash_hook "$(GUARD)" "gh pr create --repo someone/pkg --body 'see <https://github.com/me/ourproject>'"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "gh pr create --repo someone/pkg --body \"run it with -F ourproject.txt\""
  [ "$(decision)" = ask ]
}

@test "a command continued over lines with backslashes is one command line" {
  with_terms_project
  D="$BATS_TEST_TMPDIR/ourproject-drafts"
  mkdir -p "$D"
  printf 'Bound memory per batch.\n' > "$D/pr.md"
  cmd="$(printf 'gh pr create --repo someone/pkg \\\n  --title "Bound memory" \\\n  --body-file %s/pr.md' "$D")"
  bash_hook "$(GUARD)" "$cmd"
  [ "$(decision)" = none ]
  cmd="$(printf 'git -C "%s" commit \\\n  -m "bound memory" -- \\\n  %s/pr.md' "$PKG" "$D")"
  bash_hook "$(GUARD)" "$cmd"
  [ "$(decision)" = none ]
  cmd="$(printf 'gh pr create --repo someone/pkg \\\n  --body "seen in ourproject"')"
  bash_hook "$(GUARD)" "$cmd"
  [ "$(decision)" = ask ]
}

@test "a commit or PR whose output is captured is still checked" {
  with_host_project
  for c in 'out=$(git commit -m "ran on nodeone")' 'url="$(gh pr create --title x --body "ran on nodeone")"' \
    '`git commit -m "ran on nodeone"`' 'echo $(git commit -m "ran on nodeone")'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
}

@test "a git option value with quotes inside it does not hide the commit" {
  with_host_project
  bash_hook "$(GUARD)" 'git -c user.name="A B" commit -m "ran on nodeone"'
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" 'git -c user.name="A B" commit -m "fix the seed"'
  [ "$(decision)" = none ]
}

@test "a message held in a variable set earlier is read" {
  with_terms_project
  bash_hook "$(GUARD)" "msg='ran on nodeone'; git commit -m \"\$msg\""
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "msg=\"fix for ourproject\"; git -C \"$PKG\" commit -m \"\$msg\""
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "msg='fix the seed'; git commit -m \"\$msg\""
  [ "$(decision)" = none ]
  cmd="$(printf "msg=\$(cat <<'EOF'\nRan on nodeone.\nEOF\n)\ngit commit -m \"\$msg\"")"
  bash_hook "$(GUARD)" "$cmd"
  [ "$(decision)" = ask ]
}

@test "gh description fields are published" {
  with_host_project
  for c in "gh repo create x --description 'built on nodeone'" "gh repo create x -d 'built on nodeone'" \
    "gh repo edit -d 'built on nodeone'" "gh gist create f.R --desc 'nodeone timings'"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
}

@test "only gh commands that write publish their flags" {
  with_host_project
  for c in "gh pr list -d --search nodeone" "gh pr checkout -b nodeone 12" \
    "gh issue list --search 'nodeone' -L 5" "gh release view -t nodeone"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "asked: $c"; return 1; }
  done
  for c in "gh pr comment 12 -b 'ran on nodeone'" "gh pr merge 12 --subject 'nodeone fix'" \
    "gh pr -R o/r create -t 'nodeone'" "gh issue edit 3 --title 'nodeone'" \
    "gh release create v1 -n 'built on nodeone'" "gh pr review 4 -b 'nodeone'"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
}

@test "a cd after if, then, do, { or ! moves the commit" {
  with_terms_project
  for c in "if cd \"$PKG\"; then git commit -m 'ourproject fits'; fi" \
    "{ cd \"$PKG\"; git commit -m 'ourproject fits'; }" \
    "for d in x; do cd \"$PKG\"; git commit -m 'ourproject fits'; done" \
    "true && ! cd \"$PKG\" || git commit -m 'ourproject fits'"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
}

@test "a cd inside \$( ) moves only the commands in it" {
  with_terms_project
  bash_hook "$(GUARD)" "out=\$(cd \"$PKG\" && git commit -m 'ourproject fits')"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "echo \"\$(cd \"$PKG\" && git commit -m 'ourproject fits')\""
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "out=\$(cd \"$PKG\" && pwd); git commit -m 'ourproject fits'"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "cd \"$PKG\" && out=\$(cd \"$CLAUDE_PROJECT_DIR\" && git commit -m 'ourproject fits')"
  [ "$(decision)" = none ]
}

@test "a variable in single quotes is published as written" {
  with_terms_project
  bash_hook "$(GUARD)" "X=ourproject; git -C \"$PKG\" commit -m 'uses \$X'"
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" "X=ourproject; git -C \"$PKG\" commit -m \"uses \$X\""
  [ "$(decision)" = ask ]
  cmd="$(printf "X=ourproject; git -C \"$PKG\" commit -F - <<'EOF'\nuses \$X\nEOF")"
  bash_hook "$(GUARD)" "$cmd"
  [ "$(decision)" = none ]
  cmd="$(printf "X=ourproject; git -C \"$PKG\" commit -F - <<EOF\nuses '\$X'\nEOF")"
  bash_hook "$(GUARD)" "$cmd"
  [ "$(decision)" = ask ]
}

@test "a graphql query read from a file is checked" {
  with_terms_project
  printf 'mutation { addComment(input: {body: "ourproject fits"}) { clientMutationId } }\n' > "$BATS_TEST_TMPDIR/q.graphql"
  for c in "gh api graphql -F query=@$BATS_TEST_TMPDIR/q.graphql" "gh api graphql --input $BATS_TEST_TMPDIR/q.graphql"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
}

@test "close and reopen comments, labels and text release assets are published" {
  with_host_project
  T="$BATS_TEST_TMPDIR"
  printf 'timings from nodeone\n' > "$T/notes.txt"
  printf 'x\000y nodeone\n' > "$T/blob.bin"
  for c in "gh pr close 3 -c 'fixed on nodeone'" "gh issue reopen 4 --comment 'nodeone again'" \
    "gh label create nodeone-runs -d 'runs'" "gh label create runs --description 'from nodeone'" \
    "gh label edit runs --name nodeone" "gh release create v1 $T/notes.txt -n 'v1'" \
    "gh release upload v1 $T/notes.txt --clobber" "gh release upload v1 '$T/blob.bin#nodeone build'"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "missed: $c"; return 1; }
  done
  # a binary asset is not read, and reading labels publishes nothing
  for c in "gh release upload v1 $T/blob.bin" "gh label list --search nodeone" "gh pr close 3 -d"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "asked: $c"; return 1; }
  done
}

@test "a git message value that looks like a path is still the message" {
  with_terms_project
  bash_hook "$(GUARD)" "git -C \"$PKG\" commit -m /ourproject"
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" "git -C \"$PKG\" commit -qm ~ourproject"
  [ "$(decision)" = ask ]
  # every word after -- is a path, relative ones too
  bash_hook "$(GUARD)" "git -C \"$PKG\" commit -m 'bound memory' -- ourproject/R/fit.R"
  [ "$(decision)" = none ]
}

@test "an entry with a space is one pattern, not two words" {
  POLICY='{"forbiddenTerms": ["Example Valley"], "hostPatterns": ["node one"]}'
  with_host_project
  hook "$(GUARD)" "$(write_payload "$CLAUDE_PROJECT_DIR/code.R" '# valley floor per Example; one node')"
  [ "$(decision)" = none ]
  hook "$(GUARD)" "$(write_payload "$CLAUDE_PROJECT_DIR/code.R" '# plots near Example Valley')"
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *"Example Valley"* ]]
  hook "$(GUARD)" "$(write_payload "$CLAUDE_PROJECT_DIR/code.R" '# ran on node one')"
  [ "$(decision)" = ask ]
}

@test "message files, author settings and tag names are published" {
  with_host_project
  printf 'plain\n' > "$CLAUDE_PROJECT_DIR/a.md"
  printf 'ran on nodeone\n' > "$CLAUDE_PROJECT_DIR/b.md"
  mkdir -p "$CLAUDE_PROJECT_DIR/docs"
  printf 'nodeone notes\n' > "$CLAUDE_PROJECT_DIR/docs/notes.md"
  for c in 'git commit -m "$(cat a.md b.md)"' 'git commit -Fb.md' 'git commit -m "$(cd docs && cat notes.md)"' \
    'git -c user.name=nodeone commit -m x' 'GIT_AUTHOR_NAME="nodeone admin" git commit -m x' \
    'export GIT_COMMITTER_NAME=nodeone; git commit -m x' 'git tag -a v1-nodeone -m release' 'git tag nodeone-run'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
  for c in 'git commit -m "$(cat a.md)"' 'git commit -Fa.md' 'git commit -mFix' 'git tag -a v1 -m release'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "asked: $c"; return 1; }
  done
}

@test "this machine's name in a message is read as the shell will expand it" {
  with_host_project
  for c in 'git commit -m "Benchmarks from $(hostname -s)"' 'git commit -m "on `hostname`"' \
    'git commit -m "on $HOSTNAME"'; do
    HOSTNAME=nodeone bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
  HOSTNAME=nodeone bash_hook "$(GUARD)" "git commit -m 'set from \$(hostname -s)'"
  [ "$(decision)" = none ]
}

@test "a repo the project's origin also pushes to is the project's own" {
  with_terms_project
  git -C "$CLAUDE_PROJECT_DIR" remote set-url --add --push origin https://github.com/me/ourproject.git
  git -C "$CLAUDE_PROJECT_DIR" remote set-url --add --push origin git@github.com:mirror/OurProject.git
  bash_hook "$(GUARD)" 'gh pr create --repo mirror/ourproject --body "ourproject fits"'
  [ "$(decision)" = none ]
  bash_hook "$(GUARD)" 'gh pr create --repo someone/ourproject --body "ourproject fits"'
  [ "$(decision)" = ask ]
}

@test "a heredoc message in \$( ) with quotes in it is read whole, with the index" {
  with_host_project
  q="'"
  bash_hook "$(GUARD)" "$(printf 'git commit -m "$(cat <<%sEOF%s\nFix "Unknown map code" error\n\nBenchmarks ran on nodeone\nEOF\n)"' "$q" "$q")"
  [ "$(decision)" = ask ]
  stage notes.R '# nodeone'
  bash_hook "$(GUARD)" "$(printf 'git commit -m "$(cat <<%sEOF%s\nRename "old name" to "new"\nEOF\n)"' "$q" "$q")"
  [ "$(decision)" = ask ]
}

@test "a commit only mentioned in quoted text is not checked as one" {
  with_host_project
  bash_hook "$(GUARD)" "$(printf "git commit -F - <<'EOF'\nWalk \$(cd sub && git commit -m x) as a subshell\nEOF")"
  [ "$(decision)" = none ]
  stage notes.R '# nodeone'
  for c in 'git log --grep "git commit"' 'echo "next: git commit"'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "asked: $c"; return 1; }
  done
  isolate_project
  AI_WORKFLOWS_HOST_PATTERNS=nodeone bash_hook "$(GUARD)" 'echo "next: git commit"'
  [ "$(decision)" = none ]
  AI_WORKFLOWS_HOST_PATTERNS=nodeone bash_hook "$(GUARD)" 'grep -rn "git commit" notes.txt'
  [ "$(decision)" = none ]
}

@test "a commit an ssh, watch or bash -eo pipefail script runs is read, and --message shortened" {
  with_host_project
  for c in 'ssh othernode "cd repo && git commit -m \"fix on nodetwo\""' 'ssh othernode git commit -m \"fix on nodetwo\"' \
    'git commit --m "on nodeone"' 'git commit --mess "on nodeone"' \
    'git -c "user.name=nodeone" commit -m x' 'git -c user.Name=nodeone commit -m x'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
  stage notes.R '# nodeone'
  for c in "bash -eo pipefail -c 'git commit -m x'" "watch -n 60 'git commit -m x'" '\git commit -m x' \
    "$(printf 'git commit \\\n  -m x')"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
}

@test "a deleted or listed tag is not published; hostname -s and \${HOSTNAME%%.*} are the short name" {
  with_host_project
  for c in 'git tag -d nodeone-v1' 'git tag -l "nodeone*"' 'git tag --list nodeone-v1' \
    'git commit -m "on \$HOSTNAME"' 'git commit -m "bench on $(hostname -s)"' 'git commit -m "bench on ${HOSTNAME%%.*}"'; do
    HOSTNAME=othernode.nodetwo.org bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "asked: $c"; return 1; }
  done
  for c in 'git commit -m "bench on $(hostname)"' 'git commit -m "bench: $(uname -a)"'; do
    HOSTNAME=othernode.nodetwo.org bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
  HOSTNAME=nodeone.example.org bash_hook "$(GUARD)" 'git commit -m "bench on ${HOSTNAME%%.*}"'
  [ "$(decision)" = ask ]
}

@test "a repo the origin fetches from but does not push to is not the project's own" {
  with_terms_project
  git -C "$CLAUDE_PROJECT_DIR" remote set-url origin https://github.com/upstream/ourproject.git
  git -C "$CLAUDE_PROJECT_DIR" remote set-url --push origin https://github.com/me/ourproject.git
  bash_hook "$(GUARD)" 'gh pr create --repo upstream/ourproject --body "ourproject fits"'
  [ "$(decision)" = ask ]
  bash_hook "$(GUARD)" 'gh pr create --repo me/ourproject --body "ourproject fits"'
  [ "$(decision)" = none ]
}

@test "gh -R before its group, ssh after a prefix, a quoted git and a shortened --mess or --fil are read" {
  with_host_project
  printf 'fix on nodeone\n' > "$CLAUDE_PROJECT_DIR/msg.txt"
  for c in 'gh -R o/r pr create --title x --body "on nodeone"' \
    'timeout 60 ssh othernode git commit -m \"fix on nodetwo\"' '"git" commit -m "on nodeone"' \
    'git commit --fil msg.txt'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
  # the value of a shortened --mess is not a path, so the index is still read
  stage notes.R '# nodeone'
  bash_hook "$(GUARD)" 'git commit --mess x'
  [ "$(decision)" = ask ]
}

@test "an escaped hostname is as written; \${HOSTNAME%.*} cuts at the last dot; uname -m -n is read" {
  with_host_project
  for c in 'git commit -m "use \$(hostname -s) here"' 'git commit -m "use \`hostname\` here"' \
    'git commit -m "use \${HOSTNAME%%.*} here"'; do
    HOSTNAME=nodeone.example.org bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = none ] || { echo "asked: $c"; return 1; }
  done
  HOSTNAME=othernode.nodetwo.org bash_hook "$(GUARD)" 'git commit -m "on ${HOSTNAME%.*}"'
  [ "$(decision)" = ask ]
  HOSTNAME=nodeone.example.org bash_hook "$(GUARD)" 'git commit -m "bench: $(uname -m -n)"'
  [ "$(decision)" = ask ]
}

@test "a repo in ownRepos is matched by the URL its origin pushes to" {
  TERMS='{"privateTerms": ["ourproject"], "ownRepos": ["upstream/ourpkg"]}'
  with_terms_project
  git -C "$PKG" remote add origin https://github.com/upstream/ourpkg.git
  git -C "$PKG" remote set-url --push origin https://github.com/me/ourpkg.git
  bash_hook "$(GUARD)" "git -C \"$PKG\" commit -m 'fix for ourproject'"
  [ "$(decision)" = ask ]
  git -C "$PKG" remote set-url --push origin https://github.com/upstream/ourpkg.git
  bash_hook "$(GUARD)" "git -C \"$PKG\" commit -m 'fix for ourproject'"
  [ "$(decision)" = none ]
}

@test "a redirection on an added path, gh -Ro/r, a pinned Rscript and an escaped backslash before \$(hostname) are read" {
  with_host_project
  printf 'ran on nodeone\n' > "$CLAUDE_PROJECT_DIR/n.txt"
  for c in 'git add n.txt>/dev/null && git commit -m x' 'gh -Ro/r pr create --title x --body "on nodeone"' \
    "Rscript-4.6.1 -e 'system(\"git commit -m \\\"on nodeone\\\"\")'"; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
  HOSTNAME=nodeone.example.org bash_hook "$(GUARD)" 'git commit -m "x on \\$(hostname)"'
  [ "$(decision)" = ask ]
}

@test "a local clone of the project counts as its own only when it pushes to it" {
  with_terms_project
  C="$BATS_TEST_TMPDIR/clone"
  git init -q "$C"
  git -C "$C" config user.email t@example.com
  git -C "$C" config user.name Test
  git -C "$C" remote add origin "$CLAUDE_PROJECT_DIR"
  bash_hook "$(GUARD)" "git -C \"$C\" commit -m 'fix for ourproject'"
  [ "$(decision)" = none ]
  git -C "$C" remote set-url --push origin https://github.com/other/fork.git
  bash_hook "$(GUARD)" "git -C \"$C\" commit -m 'fix for ourproject'"
  [ "$(decision)" = ask ]
}

@test "a quoted git after a brace, a prefix or NAME=value is read" {
  with_host_project
  for c in 'sudo "git" commit -m "on nodeone"' 'GIT_EDITOR=true "git" commit -m "on nodeone"' \
    '{ "git" commit -m "on nodeone"; }'; do
    bash_hook "$(GUARD)" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
}

@test "a commit's index is read without fetching a missing object" {
  v="$(git --version | awk '{ split($3, a, "."); print a[1] * 1000 + a[2] }')"
  [ "$v" -ge 2044 ] || skip "git before 2.44 has no GIT_NO_LAZY_FETCH"
  with_host_project
  m="$BATS_TEST_TMPDIR/fetched"
  git -C "$CLAUDE_PROJECT_DIR" config core.repositoryformatversion 1
  git -C "$CLAUDE_PROJECT_DIR" config extensions.partialClone origin
  git -C "$CLAUDE_PROJECT_DIR" config remote.origin.url "$BATS_TEST_TMPDIR"
  git -C "$CLAUDE_PROJECT_DIR" config remote.origin.promisor true
  git -C "$CLAUDE_PROJECT_DIR" config remote.origin.uploadpack "touch '$m'; false"
  git -C "$CLAUDE_PROJECT_DIR" update-index --add --cacheinfo 100644,1111111111111111111111111111111111111111,gone.R
  bash_hook "$(GUARD)" 'git commit -m x'
  [ ! -e "$m" ]
}
