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
  [[ "$(reason)" == *"Names come from .claude/landis-ii-policy.json (hostPatterns, forbiddenTerms, privateTerms)."* ]]
  rm "$CLAUDE_PROJECT_DIR/.claude/landis-ii-policy.json"
  AI_WORKFLOWS_HOST_PATTERNS=nodeone bash_hook "$(GUARD)" 'git commit -m "on nodeone"'
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *"Machine names come from AI_WORKFLOWS_HOST_PATTERNS; other names from the project's policy file (.claude/r-project-policy.json or .claude/landis-ii-policy.json) (forbiddenTerms, privateTerms)."* ]]
}

## ------------------------------------------- forbiddenTerms, privateTerms --
## forbiddenTerms ask everywhere, like hostPatterns. privateTerms are this
## project's own names: fine in its repo, asked about only where text would reach
## another repo -- a package or fork beside it, or a gh issue or PR elsewhere.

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
