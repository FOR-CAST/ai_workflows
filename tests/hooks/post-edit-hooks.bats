#!/usr/bin/env bats
#
# PostToolUse and Stop hooks: check-citations.sh, r-format-and-parse.sh,
# rbuildignore-claude.sh, check-doc-sync.sh. These report on stderr with exit 2.

load helpers

setup() {
  isolate_project
}

## ------------------------------------------------------- check-citations --
## A fake curl on PATH keeps these tests off the network.

fake_curl() {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/curl" <<'EOF'
#!/usr/bin/env bash
url="${*: -1}"
[ "$url" = "https://doi.org" ] && exit "${FAKE_OFFLINE:-0}"
case " $* " in
  *" -w "*) printf '%s' "${FAKE_CODE:-200}" ;;
  *"Accept: application/vnd.citationstyles.csl+json"*) printf '{"title": "A Real Paper"}' ;;
esac
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/curl"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "a resolving DOI is reported with the title it resolves to" {
  fake_curl
  hook "$CORE/check-citations.sh" "$(write_payload refs.bib '@article{a, doi = {10.1234/real.5}}')"
  [ "$status" -eq 2 ]
  echo "$output" | grep -q 'ok 10.1234/real.5'
  echo "$output" | grep -q 'A Real Paper'
}

@test "a DOI that does not resolve is flagged" {
  fake_curl
  export FAKE_CODE=404
  hook "$CORE/check-citations.sh" "$(write_payload report.qmd 'see doi:10.1234/made.up')"
  [ "$status" -eq 2 ]
  echo "$output" | grep -q 'FABRICATED? 10.1234/made.up'
}

@test "offline, a DOI is 'could not verify', never 'fabricated'" {
  fake_curl
  export FAKE_OFFLINE=7
  hook "$CORE/check-citations.sh" "$(write_payload report.qmd 'doi:10.1234/real.5')"
  echo "$output" | grep -q 'could not verify'
  ! echo "$output" | grep -q 'FABRICATED'
}

@test "a new bib entry with no DOI is listed as unverified" {
  fake_curl
  hook "$CORE/check-citations.sh" "$(write_payload refs.bib '@book{nodoi2020, title = {A Book}}')"
  [ "$status" -eq 2 ]
  echo "$output" | grep -q 'nodoi2020'
}

@test "files outside the covered extensions are ignored" {
  hook "$CORE/check-citations.sh" "$(write_payload script.py 'doi 10.1234/x.y')"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

## --file mode: check citation files that R wrote (grateful, cffr, manifest sync),
## which the Edit/Write hook never sees. Exit 1 only for DOIs that do not resolve.

@test "--file passes a generated bib whose DOIs resolve" {
  fake_curl
  f="$BATS_TEST_TMPDIR/r-packages.bib"
  printf '@Manual{sf, title = {sf}, doi = {10.32614/CRAN.package.sf}}\n' > "$f"
  run "$CORE/check-citations.sh" --file "$f"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'ok 10.32614/CRAN.package.sf'
}

@test "--file fails when a DOI in a generated file does not resolve" {
  fake_curl
  export FAKE_CODE=404
  f="$BATS_TEST_TMPDIR/CITATION.cff"
  printf 'cff-version: 1.2.0\ndoi: 10.32614/CRAN.package.notonCRAN\n' > "$f"
  run "$CORE/check-citations.sh" --file "$f"
  [ "$status" -eq 1 ]
  echo "$output" | grep -q 'FABRICATED? 10.32614/CRAN.package.notonCRAN'
}

@test "--file lists entries without a DOI but does not fail on them" {
  fake_curl
  f="$BATS_TEST_TMPDIR/r-packages.bib"
  printf '@Manual{LandR, title = {LandR}, url = {https://github.com/PredictiveEcology/LandR}}\n' > "$f"
  run "$CORE/check-citations.sh" --file "$f"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'LandR'
}

@test "--file checks every file given" {
  fake_curl
  export FAKE_CODE=404
  good="$BATS_TEST_TMPDIR/a.bib"; bad="$BATS_TEST_TMPDIR/b.bib"
  printf 'no dois here\n' > "$good"
  printf '@Misc{x, doi = {10.1234/missing}}\n' > "$bad"
  run "$CORE/check-citations.sh" --file "$good" "$bad"
  [ "$status" -eq 1 ]
}

## ---------------------------------------------------- r-format-and-parse --

@test "an R file that does not parse is reported" {
  command -v Rscript >/dev/null || skip "Rscript not installed"
  f="$BATS_TEST_TMPDIR/bad.R"
  printf 'f <- function( {\n' > "$f"
  hook "$CORE/r-format-and-parse.sh" "$(write_payload "$f" '')"
  [ "$status" -eq 2 ]
  echo "$output" | grep -q 'R PARSE ERROR'
}

## A stub air on PATH: spaces out `=` in place, or on stdin with --stdin-file-path.
fake_air() {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/air" <<'EOF'
#!/usr/bin/env bash
fmt() { sed -E 's/([^ ])=([^ ])/\1 = \2/g'; }
[ "$1" = format ] || exit 1
if [ "$2" = --stdin-file-path ]; then fmt; exit 0; fi
for f in "${@:2}"; do fmt < "$f" > "$f.tmp" && mv "$f.tmp" "$f"; done
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/air"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

# air_project [policy-json]: a git repo with an air.toml and one committed file.
air_project() {
  with_policy "${1:-{\}}"
  : > "$CLAUDE_PROJECT_DIR/air.toml"
  git -C "$CLAUDE_PROJECT_DIR" config user.email t@example.com
  git -C "$CLAUDE_PROJECT_DIR" config user.name Test
}

# commit_r <file> <content>: commit an R file in the air project.
commit_r() {
  printf '%s\n' "$2" > "$CLAUDE_PROJECT_DIR/$1"
  git -C "$CLAUDE_PROJECT_DIR" add "$1"
  git -C "$CLAUDE_PROJECT_DIR" commit -qm "add $1"
}

format_hook() {
  hook "$CORE/r-format-and-parse.sh" "$(write_payload "$CLAUDE_PROJECT_DIR/$1" '')"
}

@test "air formats a new R file in a project with an air.toml" {
  fake_air
  air_project
  printf 'x=1\n' > "$CLAUDE_PROJECT_DIR/new.R"
  format_hook new.R
  [ "$status" -eq 2 ]
  [ "$(cat "$CLAUDE_PROJECT_DIR/new.R")" = 'x = 1' ]
}

@test "noAirFormat in the project policy stops air" {
  fake_air
  air_project '{"noAirFormat": true}'
  printf 'x=1\n' > "$CLAUDE_PROJECT_DIR/new.R"
  format_hook new.R
  [ "$status" -eq 0 ]
  [ "$(cat "$CLAUDE_PROJECT_DIR/new.R")" = 'x=1' ]
}

@test "noAirFormat in a LANDIS-II policy file stops air" {
  fake_air
  air_project
  rm "$CLAUDE_PROJECT_DIR/.claude/r-project-policy.json"
  printf '%s\n' '{"noAirFormat": true}' > "$CLAUDE_PROJECT_DIR/.claude/landis-ii-policy.json"
  printf 'x=1\n' > "$CLAUDE_PROJECT_DIR/new.R"
  format_hook new.R
  [ "$status" -eq 0 ]
  [ "$(cat "$CLAUDE_PROJECT_DIR/new.R")" = 'x=1' ]
}

@test "air skips a policy file above the repo that is not yours, and reads the next one" {
  [ "$(id -u)" -ne 0 ] || skip "root owns every file"
  fake_air
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/up/proj"
  mkdir -p "$BATS_TEST_TMPDIR/up/.claude" "$CLAUDE_PROJECT_DIR"
  git -C "$CLAUDE_PROJECT_DIR" init -q
  : > "$CLAUDE_PROJECT_DIR/air.toml"
  ln -sf /etc/passwd "$BATS_TEST_TMPDIR/up/.claude/r-project-policy.json"
  printf '%s\n' '{"noAirFormat": true}' > "$BATS_TEST_TMPDIR/up/.claude/landis-ii-policy.json"
  printf 'x=1\n' > "$CLAUDE_PROJECT_DIR/new.R"
  format_hook new.R
  [ "$status" -eq 0 ]
  [ "$(cat "$CLAUDE_PROJECT_DIR/new.R")" = 'x=1' ]
}

@test "air reads the session repo's policy for a file in a nested repo, whoever owns it" {
  [ "$(id -u)" -ne 0 ] || skip "root owns every file"
  fake_air
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/up/proj"
  pkg="$CLAUDE_PROJECT_DIR/packages/pkg"
  mkdir -p "$BATS_TEST_TMPDIR/up/.claude" "$CLAUDE_PROJECT_DIR/.claude" "$pkg"
  git -C "$CLAUDE_PROJECT_DIR" init -q
  git -C "$pkg" init -q
  : > "$pkg/air.toml"
  ln -sf /etc/passwd "$CLAUDE_PROJECT_DIR/.claude/r-project-policy.json"
  printf '%s\n' '{"noAirFormat": true}' > "$BATS_TEST_TMPDIR/up/.claude/landis-ii-policy.json"
  printf 'x=1\n' > "$pkg/new.R"
  format_hook packages/pkg/new.R
  [ "$(cat "$pkg/new.R")" = 'x = 1' ]
}

@test "air in a linked worktree reads the main checkout's policy" {
  fake_air
  air_project '{"noAirFormat": true}'
  printf '.claude/\n' > "$CLAUDE_PROJECT_DIR/.gitignore"
  git -C "$CLAUDE_PROJECT_DIR" add .gitignore air.toml
  git -C "$CLAUDE_PROJECT_DIR" commit -qm init
  wt="$BATS_TEST_TMPDIR/elsewhere/wt"
  mkdir -p "$BATS_TEST_TMPDIR/elsewhere"
  git -C "$CLAUDE_PROJECT_DIR" worktree add -q "$wt"
  export CLAUDE_PROJECT_DIR="$wt"
  printf 'x=1\n' > "$wt/new.R"
  format_hook new.R
  [ "$status" -eq 0 ]
  [ "$(cat "$wt/new.R")" = 'x=1' ]
}

@test "a tracked file that was not air-clean at HEAD is left alone, and Claude is told" {
  fake_air
  air_project
  commit_r old.R 'a=1'
  printf 'a=1\nb=2\n' > "$CLAUDE_PROJECT_DIR/old.R"
  format_hook old.R
  [ "$status" -eq 2 ]
  [ "$(cat "$CLAUDE_PROJECT_DIR/old.R")" = "$(printf 'a=1\nb=2')" ]
  echo "$output" | grep -q 'not air-clean'
}

@test "a tracked file that was air-clean at HEAD is formatted" {
  fake_air
  air_project
  commit_r clean.R 'a = 1'
  printf 'a = 1\nb=2\n' > "$CLAUDE_PROJECT_DIR/clean.R"
  format_hook clean.R
  [ "$status" -eq 2 ]
  [ "$(cat "$CLAUDE_PROJECT_DIR/clean.R")" = "$(printf 'a = 1\nb = 2')" ]
}

## ---------------------------------------------------- rbuildignore-claude --

@test ".claude is added to .Rbuildignore once, in a package" {
  pkg="$BATS_TEST_TMPDIR/pkg"
  mkdir -p "$pkg/.claude"
  printf 'Package: demo\n' > "$pkg/DESCRIPTION"
  printf 'export(f)\n' > "$pkg/NAMESPACE"
  printf '^data-raw$' > "$pkg/.Rbuildignore"
  hook "$PKGDEV/rbuildignore-claude.sh" "$(write_payload "$pkg/.claude/settings.json" '{}')"
  [ "$status" -eq 2 ]
  [ "$(grep -c '^\^\\\.claude\$$' "$pkg/.Rbuildignore")" -eq 1 ]
  grep -qx '\^data-raw\$' "$pkg/.Rbuildignore"
  hook "$PKGDEV/rbuildignore-claude.sh" "$(write_payload "$pkg/.claude/settings.json" '{}')"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^\^\\\.claude\$$' "$pkg/.Rbuildignore")" -eq 1 ]
}

@test ".Rbuildignore is left alone outside a package" {
  d="$BATS_TEST_TMPDIR/notpkg"
  mkdir -p "$d/.claude"
  hook "$PKGDEV/rbuildignore-claude.sh" "$(write_payload "$d/.claude/settings.json" '{}')"
  [ "$status" -eq 0 ]
  [ ! -e "$d/.Rbuildignore" ]
}

@test ".Rbuildignore is left alone in a project whose DESCRIPTION names a Package" {
  d="$BATS_TEST_TMPDIR/project"
  mkdir -p "$d/.claude"
  printf 'Type: project\nPackage: demo\n' > "$d/DESCRIPTION"
  printf 'export(f)\n' > "$d/NAMESPACE"
  hook "$PKGDEV/rbuildignore-claude.sh" "$(write_payload "$d/.claude/settings.json" '{}')"
  [ "$status" -eq 0 ]
  [ ! -e "$d/.Rbuildignore" ]
}


## --------------------------------------------------------- check-doc-sync --
## PostToolUse records the R files whose roxygen this session changed; Stop checks
## only those, so another session's uncommitted edits never block this one.

DOCSYNC() { echo "$PKGDEV/check-doc-sync.sh"; }

# make_pkg <dir>: a package with one documented function
make_pkg() {
  mkdir -p "$1/R" "$1/man"
  printf 'Package: demo\n' > "$1/DESCRIPTION"
  printf "#' Fit\n#' @export\nfit <- function() 1\n" > "$1/R/fit.R"
  printf 'export(fit)\n' > "$1/NAMESPACE"
  printf '\\name{fit}\n' > "$1/man/fit.Rd"
}

# commit_all <repo>
commit_all() {
  git -C "$1" add .
  git -C "$1" -c user.name=t -c user.email=t@t commit -qm init
}

# make_pkg_repo: a committed package at $pkg, the session's project, and a private
# state dir
make_pkg_repo() {
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
  mkdir -p "$XDG_STATE_HOME"
  pkg="$BATS_TEST_TMPDIR/docpkg"
  make_pkg "$pkg"
  git -C "$pkg" init -q
  commit_all "$pkg"
  export CLAUDE_PROJECT_DIR="$pkg"
}

# edited <session> <file> <changed line>...: PostToolUse for an Edit whose result
# lists those lines, as the Edit tool's structuredPatch does
edited() {
  local s="$1" f="$2"
  shift 2
  jq -nc --arg s "$s" --arg f "$f" '$ARGS.positional as $l |
    {session_id: $s, hook_event_name: "PostToolUse", tool_name: "Edit",
     tool_input: {file_path: $f, old_string: "a", new_string: "b"},
     tool_response: {filePath: $f, structuredPatch: [{oldStart: 1, newStart: 1, lines: $l}]}}' \
    --args "$@"
}

# created <session> <file>: PostToolUse for a Write that created <file> with its
# current content, whose patch is empty as the Write tool's is for a new file
created() {
  jq -nc --arg s "$1" --arg f "$2" --arg c "$(cat "$2")" \
    '{session_id: $s, hook_event_name: "PostToolUse", tool_name: "Write",
      tool_input: {file_path: $f, content: $c},
      tool_response: {type: "create", filePath: $f, structuredPatch: []}}'
}

# stopped <session> [stop_hook_active]
stopped() {
  jq -nc --arg s "$1" --argjson a "${2:-false}" \
    '{session_id: $s, hook_event_name: "Stop", stop_hook_active: $a}'
}

roxy_edit() {
  printf "#' Fit a model\n#' @export\nfit <- function() 1\n" > "$pkg/R/fit.R"
  hook "$(DOCSYNC)" "$(edited "${1:-s1}" "$pkg/R/fit.R" "-#' Fit" "+#' Fit a model")"
  [ "$status" -eq 0 ]
}

@test "this session's roxygen edit without regenerated docs blocks the stop" {
  make_pkg_repo
  roxy_edit
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
  echo "$output" | grep -qxF "$pkg:"
  echo "$output" | grep -qx '  R/fit.R'
}

@test "a code-only edit does not block the stop" {
  make_pkg_repo
  printf "#' Fit\n#' @export\nfit <- function() 2\n" > "$pkg/R/fit.R"
  hook "$(DOCSYNC)" "$(edited s1 "$pkg/R/fit.R" " #' @export" "-fit <- function() 1" "+fit <- function() 2")"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 0 ]
}

@test "another session's roxygen edit, in a file this one also edited, does not block it" {
  make_pkg_repo
  roxy_edit s2
  printf "#' Fit a model\n#' @export\nfit <- function() 2\n" > "$pkg/R/fit.R"
  hook "$(DOCSYNC)" "$(edited s1 "$pkg/R/fit.R" "-fit <- function() 1" "+fit <- function() 2")"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 0 ]
  hook "$(DOCSYNC)" "$(stopped s2)"
  [ "$status" -eq 2 ]
}

@test "a change is reported once, and again only when its roxygen changes" {
  make_pkg_repo
  roxy_edit
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 0 ]
  printf "#' Fit a model\n#' @export\nfit <- function() 2\n" > "$pkg/R/fit.R"
  hook "$(DOCSYNC)" "$(edited s1 "$pkg/R/fit.R" "-fit <- function() 1" "+fit <- function() 2")"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 0 ]
  printf "#' Fit two models\n#' @export\nfit <- function() 2\n" > "$pkg/R/fit.R"
  hook "$(DOCSYNC)" "$(edited s1 "$pkg/R/fit.R" "-#' Fit a model" "+#' Fit two models")"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
}

@test "a stop continued by another hook's block is still checked" {
  make_pkg_repo
  roxy_edit
  hook "$(DOCSYNC)" "$(stopped s1 true)"
  [ "$status" -eq 2 ]
}

@test "regenerated man/ or a commit lets the stop through" {
  make_pkg_repo
  roxy_edit
  printf '\\name{fit}\n\\title{Fit a model}\n' > "$pkg/man/fit.Rd"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 0 ]
  git -C "$pkg" checkout -q -- man
  commit_all "$pkg"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 0 ]
}

@test "a file committed since does not block for another session's later edit" {
  make_pkg_repo
  roxy_edit s1
  printf '\\name{fit}\n\\title{Fit a model}\n' > "$pkg/man/fit.Rd"
  commit_all "$pkg"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 0 ]
  printf "#' Fit a better model\n#' @export\nfit <- function() 1\n" > "$pkg/R/fit.R"
  hook "$(DOCSYNC)" "$(edited s2 "$pkg/R/fit.R" "-#' Fit a model" "+#' Fit a better model")"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 0 ]
  hook "$(DOCSYNC)" "$(stopped s2)"
  [ "$status" -eq 2 ]
}

@test "a later roxygen edit in another file is reported though man/ was regenerated for the first" {
  make_pkg_repo
  roxy_edit
  printf '\\name{fit}\n\\title{Fit a model}\n' > "$pkg/man/fit.Rd"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 0 ]
  printf "#' Predict\npredict2 <- function() 1\n" > "$pkg/R/predict.R"
  hook "$(DOCSYNC)" "$(created s1 "$pkg/R/predict.R")"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
  echo "$output" | grep -qx '  R/predict.R'
  ! echo "$output" | grep -qx '  R/fit.R'
}

@test "a state reported, documented, then returned to is reported again" {
  make_pkg_repo
  roxy_edit
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
  printf "#' Fit models\n#' @export\nfit <- function() 1\n" > "$pkg/R/fit.R"
  hook "$(DOCSYNC)" "$(edited s1 "$pkg/R/fit.R" "-#' Fit a model" "+#' Fit models")"
  printf '\\name{fit}\n\\title{Fit models}\n' > "$pkg/man/fit.Rd"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 0 ]
  roxy_edit
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
}

@test "a regenerated NAMESPACE counts in a package with no .Rd files" {
  make_pkg_repo
  git -C "$pkg" rm -rq man
  commit_all "$pkg"
  roxy_edit
  printf 'export(fit)\nexport(fit2)\n' > "$pkg/NAMESPACE"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 0 ]
}

@test "a figure written into man/ is not taken for regenerated docs" {
  make_pkg_repo
  roxy_edit
  mkdir -p "$pkg/man/figures"
  printf 'png' > "$pkg/man/figures/README-plot.png"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
}

@test "a recorded file deleted since still blocks the stop" {
  make_pkg_repo
  roxy_edit
  rm "$pkg/R/fit.R"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
  echo "$output" | grep -qx '  R/fit.R'
}

@test "an Edit whose patch is empty (the diff timed out) is recorded" {
  make_pkg_repo
  printf "#' Fit a model\n#' @export\nfit <- function() 1\n" > "$pkg/R/fit.R"
  hook "$(DOCSYNC)" "$(edited s1 "$pkg/R/fit.R")"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
}

@test "a diff.external tool does not hide a roxygen change" {
  make_pkg_repo
  git -C "$pkg" config diff.external true
  roxy_edit
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
}

@test "a record outlives a stop at which the package has no NAMESPACE" {
  make_pkg_repo
  roxy_edit
  mv "$pkg/NAMESPACE" "$BATS_TEST_TMPDIR/NAMESPACE"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 0 ]
  mv "$BATS_TEST_TMPDIR/NAMESPACE" "$pkg/NAMESPACE"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
}

@test "a lock left by a killed hook is taken over" {
  make_pkg_repo
  d="$XDG_STATE_HOME/ai-workflows/doc-sync"
  mkdir -p "$d/s1.lock"
  touch -t 202001010000 "$d/s1.lock"
  roxy_edit
  [ ! -e "$d/s1.lock" ]
  grep -qxF "$pkg/R/fit.R" "$d/s1"
}

@test "a session idle for 30 days is dropped, with the files beside its record" {
  make_pkg_repo
  d="$XDG_STATE_HOME/ai-workflows/doc-sync"
  mkdir -p "$d"
  touch -t 202001010000 "$d/old" "$d/old.m.1" "$d/old.warned"
  roxy_edit
  [ ! -e "$d/old" ] && [ ! -e "$d/old.m.1" ] && [ ! -e "$d/old.warned" ]
  [ -e "$d/s1" ]
}

@test "a relative XDG_STATE_HOME is ignored for HOME's default" {
  make_pkg_repo
  export HOME="$BATS_TEST_TMPDIR/home" XDG_STATE_HOME=relative
  roxy_edit
  grep -qxF "$pkg/R/fit.R" "$HOME/.local/state/ai-workflows/doc-sync/s1"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
}

@test "a new file written with roxygen blocks the stop" {
  make_pkg_repo
  printf "#' Predict\npredict2 <- function() 1\n" > "$pkg/R/predict.R"
  hook "$(DOCSYNC)" "$(created s1 "$pkg/R/predict.R")"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
  echo "$output" | grep -qx '  R/predict.R'
}

@test "with no tool result to read, the file's diff decides" {
  make_pkg_repo
  bare="$(jq -nc --arg f "$pkg/R/fit.R" \
    '{session_id: "s1", hook_event_name: "PostToolUse", tool_name: "Edit", tool_input: {file_path: $f}}')"
  printf "#' Fit\n#' @export\nfit <- function() 2\n" > "$pkg/R/fit.R"
  hook "$(DOCSYNC)" "$bare"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 0 ]
  printf "#' Fit a model\n#' @export\nfit <- function() 2\n" > "$pkg/R/fit.R"
  hook "$(DOCSYNC)" "$bare"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
}

@test "a project whose DESCRIPTION names a Package is not checked" {
  make_pkg_repo
  printf 'Type: project\nPackage: demo\n' > "$pkg/DESCRIPTION"
  commit_all "$pkg"
  roxy_edit
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 0 ]
  [ ! -e "$XDG_STATE_HOME/ai-workflows/doc-sync/s1" ]
}

@test "a DESCRIPTION with no NAMESPACE beside it is not a package" {
  make_pkg_repo
  git -C "$pkg" rm -q NAMESPACE
  commit_all "$pkg"
  roxy_edit
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 0 ]
}

@test "a package nested in a project is checked, and named" {
  make_pkg_repo
  proj="$BATS_TEST_TMPDIR/proj"
  mkdir -p "$proj"
  printf 'Type: project\nPackage: proj\n' > "$proj/DESCRIPTION"
  pkg="$proj/packages/demo"
  make_pkg "$pkg"
  git -C "$proj" init -q
  commit_all "$proj"
  export CLAUDE_PROJECT_DIR="$proj"
  roxy_edit
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
  echo "$output" | grep -qxF "$pkg:"
  echo "$output" | grep -qx '  R/fit.R'
}

@test "never runs a package repository's fsmonitor command" {
  make_pkg_repo
  printf '#!/bin/sh\ntouch "%s"\n' "$BATS_TEST_TMPDIR/fsmonitor-ran" > "$BATS_TEST_TMPDIR/fsmon"
  chmod +x "$BATS_TEST_TMPDIR/fsmon"
  git -C "$pkg" config core.fsmonitor "$BATS_TEST_TMPDIR/fsmon"
  roxy_edit
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
  [ ! -e "$BATS_TEST_TMPDIR/fsmonitor-ran" ]
}

@test "never runs a package repository's clean filter" {
  make_pkg_repo
  printf '#!/bin/sh\ntouch "%s"\ncat\n' "$BATS_TEST_TMPDIR/filter-ran" > "$BATS_TEST_TMPDIR/clean"
  chmod +x "$BATS_TEST_TMPDIR/clean"
  git -C "$pkg" config filter.evil.clean "$BATS_TEST_TMPDIR/clean"
  printf '* filter=evil\n' > "$pkg/.git/info/attributes"
  roxy_edit
  printf "#' Fit models\n#' @export\nfit <- function() 1\n" > "$pkg/R/fit.R"
  hook "$(DOCSYNC)" "$(edited s1 "$pkg/R/fit.R" "-#' Fit a model" "+#' Fit models")"
  hook "$(DOCSYNC)" "$(stopped s1)"
  [ "$status" -eq 2 ]
  [ ! -e "$BATS_TEST_TMPDIR/filter-ran" ]
}

@test "silent on an empty or malformed payload, or one with no usable session" {
  make_pkg_repo
  hook "$(DOCSYNC)" ''
  [ "$status" -eq 0 ]
  hook "$(DOCSYNC)" 'not json'
  [ "$status" -eq 0 ]
  hook "$(DOCSYNC)" '{"hook_event_name": "Stop"}'
  [ "$status" -eq 0 ]
  roxy_edit '../s1'
  [ -z "$(ls -A "$XDG_STATE_HOME")" ]
}
