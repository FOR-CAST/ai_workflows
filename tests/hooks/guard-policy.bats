#!/usr/bin/env bats

load helpers

setup() {
  isolate_project
  G="$CORE/guard-policy.sh"
}

## ---------------------------------------------------------------- installs --

@test "without a policy, installs are not policed" {
  bash_hook "$G" "Rscript -e 'install.packages(\"sf\")'"
  [ "$(decision)" = none ]
}

@test "renv policy denies install.packages and remotes" {
  with_policy '{"packageInstall": "renv"}'
  bash_hook "$G" "Rscript -e 'install.packages(\"sf\")'"
  [ "$(decision)" = deny ]
  bash_hook "$G" "Rscript -e 'remotes::install_github(\"r-spatial/sf\")'"
  [ "$(decision)" = deny ]
}

@test "renv policy allows renv::install" {
  with_policy '{"packageInstall": "renv"}'
  bash_hook "$G" "Rscript -e 'renv::install(\"r-spatial/sf@main\", lock = TRUE, prompt = FALSE)'"
  [ "$(decision)" = none ]
}

@test "renv policy denies pak installs into the project library" {
  with_policy '{"packageInstall": "renv"}'
  bash_hook "$G" "Rscript -e 'pak::pak(\"sf\")'"
  [ "$(decision)" = deny ]
  bash_hook "$G" "Rscript -e 'pak::pkg_install(\"sf\")'"
  [ "$(decision)" = deny ]
}

@test "renv policy still allows the recommended pak::local_install_dev_deps" {
  with_policy '{"packageInstall": "renv"}'
  bash_hook "$G" "Rscript --vanilla -e 'pak::local_install_dev_deps()'"
  [ "$(decision)" = none ]
}

@test "renv policy denies Require and SpaDES.project installs" {
  with_policy '{"packageInstall": "renv"}'
  bash_hook "$G" "Rscript -e 'Require::Install(\"PredictiveEcology/LandR@development\")'"
  [ "$(decision)" = deny ]
  bash_hook "$G" "Rscript -e 'SpaDES.project::setupProject(paths = list())'"
  [ "$(decision)" = deny ]
}

@test "renv install denial says the package is allowed and how to install a local change" {
  with_policy '{"packageInstall": "renv"}'
  bash_hook "$G" "Rscript -e 'devtools::install(\"../pkg\")'"
  [ "$(decision)" = deny ]
  [[ "$(reason)" == *"The package itself is not blocked"* ]]
  [[ "$(reason)" == *"push it to a branch"* ]]
  [[ "$(reason)" == *"devtools::load_all()"* ]]
  bash_hook "$G" "Rscript -e 'pak::local_install(\"../pkg\")'"
  [ "$(decision)" = deny ]
}

@test "renv policy denies a bare snapshot, not an explicit one" {
  with_policy '{"packageInstall": "renv"}'
  bash_hook "$G" "Rscript -e 'renv::snapshot()'"
  [ "$(decision)" = deny ]
  bash_hook "$G" "Rscript -e 'renv::snapshot(packages = \"sf\")'"
  [ "$(decision)" = none ]
}

## ------------------------------------------------------------- air format --

@test "noAirFormat denies air format" {
  with_policy '{"noAirFormat": true}'
  bash_hook "$G" 'air format R/fit.R'
  [ "$(decision)" = deny ]
}

@test "air format --exclude is always denied" {
  bash_hook "$G" 'air format . --exclude R/old.R'
  [ "$(decision)" = deny ]
}

## ------------------------------------------------------------- publishing --

@test "without publishRequiresApproval, a push is not asked about" {
  bash_hook "$G" 'git push origin main'
  [ "$(decision)" = none ]
}

@test "publish policy asks before git push and gh pr create" {
  with_policy '{"publishRequiresApproval": true}'
  bash_hook "$G" 'git push origin main'
  [ "$(decision)" = ask ]
  bash_hook "$G" 'gh pr create --fill'
  [ "$(decision)" = ask ]
}

@test "publish policy asks before a push after git's global options" {
  with_policy '{"publishRequiresApproval": true}'
  for c in 'git -C . push origin main' 'git --no-pager push' 'cd x;git -c k=v push'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
}

@test "publish policy asks before a push a shell runs, or one a message names" {
  with_policy '{"publishRequiresApproval": true}'
  for c in "bash -c 'git push origin main'" 'ssh node "cd repo && git push"' 'echo "$(git push)"'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
  # all of the text is read
  for c in "git commit -m 'Ask before git push'" "$(printf "git commit -F - <<'EOF'\ngit push is asked about\nEOF")"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
  bash_hook "$G" 'grep -rn "git push" docs/'
  [ "$(decision)" = none ]
}

@test "publish policy asks before gh api with -X POST" {
  with_policy '{"publishRequiresApproval": true}'
  bash_hook "$G" 'gh api -X POST repos/o/r/issues -f title=x'
  [ "$(decision)" = ask ]
}

@test "publish policy asks before gh api with --method POST" {
  with_policy '{"publishRequiresApproval": true}'
  bash_hook "$G" 'gh api --method POST repos/o/r/issues'
  [ "$(decision)" = ask ]
  bash_hook "$G" 'gh api --method=PATCH repos/o/r/issues/1'
  [ "$(decision)" = ask ]
}

@test "publish policy asks before gh api with fields and no method (implicit POST)" {
  with_policy '{"publishRequiresApproval": true}'
  bash_hook "$G" 'gh api repos/o/r/pulls/1/comments/2/replies -f body=thanks'
  [ "$(decision)" = ask ]
  bash_hook "$G" 'gh api graphql -F query=@mutation.graphql'
  [ "$(decision)" = ask ]
  bash_hook "$G" 'gh api repos/o/r/issues --input body.json'
  [ "$(decision)" = ask ]
}

@test "publish policy does not ask for read-only gh api calls" {
  with_policy '{"publishRequiresApproval": true}'
  bash_hook "$G" 'gh api repos/o/r/pulls --jq .[].number'
  [ "$(decision)" = none ]
  bash_hook "$G" 'gh api -X GET search/issues -f q=repo:o/r'
  [ "$(decision)" = none ]
}

@test "publish policy asks before gh pr ready and gh extension install" {
  with_policy '{"publishRequiresApproval": true}'
  bash_hook "$G" 'gh pr ready 12'
  [ "$(decision)" = ask ]
  bash_hook "$G" 'gh extension install agynio/gh-pr-review'
  [ "$(decision)" = ask ]
}

@test "publish policy does not ask for gh reads" {
  with_policy '{"publishRequiresApproval": true}'
  bash_hook "$G" 'gh pr view 12 --json state'
  [ "$(decision)" = none ]
  bash_hook "$G" 'gh run list --limit 5'
  [ "$(decision)" = none ]
}

## ------------------------------------------------------- compute location --

@test "heavy compute on a listed control node is denied" {
  with_policy "{\"controllerHosts\": [\"elsewhere\", \"$(hostname -s)\"]}"
  bash_hook "$G" "Rscript -e 'targets::tar_make()'"
  [ "$(decision)" = deny ]
}

@test "light orchestration, ssh and capped scopes are allowed on a control node" {
  with_policy "{\"controllerHosts\": [\"$(hostname -s)\"]}"
  bash_hook "$G" 'git status'
  [ "$(decision)" = none ]
  bash_hook "$G" "ssh compute-node 'Rscript -e \"targets::tar_make()\"'"
  [ "$(decision)" = none ]
  bash_hook "$G" "ssh compute-node 'bash -lc \"dotnet build\"'"
  [ "$(decision)" = none ]
  bash_hook "$G" 'systemd-run --user --unit x -p MemoryMax=4G dotnet build'
  [ "$(decision)" = none ]
  bash_hook "$G" "systemd-run --user --scope -p MemoryMax=4G Rscript -e 'targets::tar_make()'"
  [ "$(decision)" = none ]
}

@test "heavy compute on a host not in controllerHosts is allowed" {
  with_policy '{"controllerHosts": ["some-other-host"]}'
  bash_hook "$G" "Rscript -e 'targets::tar_make()'"
  [ "$(decision)" = none ]
}

@test ".NET builds and LANDIS-II runs are heavy on a control node" {
  with_policy "{\"controllerHosts\": [\"$(hostname -s)\"]}"
  for c in \
    'dotnet build -c Release' \
    'dotnet test' \
    'dotnet publish' \
    'dotnet Landis.Console.dll scenario.txt' \
    'landis-ii-8.cmd scenario.txt' \
    'apptainer exec landis.sif true' \
    'singularity run landis.sif'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c" >&2; false; }
  done
}

@test ".NET runs and restores, msbuild and container image builds are heavy on a control node" {
  with_policy "{\"controllerHosts\": [\"$(hostname -s)\"]}"
  for c in \
    'dotnet run' \
    'dotnet restore' \
    'dotnet msbuild x.sln' \
    'msbuild x.sln' \
    'apptainer build x.sif x.def' \
    'singularity build x.sif x.def'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c" >&2; false; }
  done
}

@test "heavy commands count only in command position" {
  with_policy "{\"controllerHosts\": [\"$(hostname -s)\"]}"
  for c in \
    'dotnet build' \
    'cd x && dotnet test' \
    'dotnet /opt/x/Landis.Console.dll s.txt' \
    'landis-ii-8.cmd scenario.txt' \
    'quarto render a.qmd' \
    'R CMD check .' \
    '(docker run img)' \
    "Rscript -e 'targets::tar_make()'"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c" >&2; false; }
  done
}

@test "after a shell keyword or a command prefix, heavy commands are still heavy" {
  with_policy "{\"controllerHosts\": [\"$(hostname -s)\"]}"
  for c in \
    'time dotnet build' \
    'env X=1 dotnet test' \
    'DOTNET_CLI_TELEMETRY_OPTOUT=1 dotnet build' \
    'for p in a b; do dotnet test $p; done' \
    'if true; then quarto render a.qmd; fi' \
    'nice -n 10 R CMD check .'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c" >&2; false; }
  done
}

@test "after timeout, sudo, xargs, env options or an uncapped systemd-run, heavy commands are still heavy" {
  with_policy "{\"controllerHosts\": [\"$(hostname -s)\"]}"
  for c in \
    'timeout 600 dotnet build' \
    'timeout -k 5 10m quarto render a.qmd' \
    'sudo dotnet build' \
    'sudo -u bob R CMD check .' \
    'xargs -n1 dotnet test' \
    "find . -name '*.csproj' | xargs -I{} dotnet build {}" \
    'systemd-run --user --unit x dotnet build' \
    'env -i PATH=/usr/bin dotnet test'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c" >&2; false; }
  done
}

@test "a heavy command run by its path is still heavy" {
  with_policy "{\"controllerHosts\": [\"$(hostname -s)\"]}"
  for c in \
    '/usr/bin/dotnet build' \
    './landis-ii-8.cmd s.txt' \
    '/usr/local/bin/quarto render a.qmd'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c" >&2; false; }
  done
}

@test "a heavy command that opens a bash -c or sh -c string is still heavy" {
  with_policy "{\"controllerHosts\": [\"$(hostname -s)\"]}"
  for c in \
    'bash -c "dotnet build"' \
    "bash -lc 'quarto render a.qmd'" \
    "sh -c 'R CMD check .'" \
    "/bin/bash -c 'docker run img'" \
    'bash -euo pipefail -c "dotnet test"' \
    'nohup bash -c "dotnet publish" &' \
    'cd x; bash -c "dotnet build"' \
    'bash -c "time dotnet build"'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c" >&2; false; }
  done
}

@test "after an assignment with a quoted value, heavy commands are still heavy" {
  with_policy "{\"controllerHosts\": [\"$(hostname -s)\"]}"
  for c in \
    'FOO="a b" dotnet build' \
    "X='a b' quarto render a.qmd" \
    'env OPTS="-x -y" dotnet test' \
    'A=1 B="two words" R CMD check .'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = deny ] || { echo "not denied: $c" >&2; false; }
  done
}

@test "text that only names a heavy command is allowed on a control node" {
  with_policy "{\"controllerHosts\": [\"$(hostname -s)\"]}"
  for c in \
    'git commit -m "time dotnet build"' \
    'echo "do dotnet test"' \
    'git commit -m "run dotnet test in CI"' \
    'grep -rn Landis.Console src/' \
    'ls /opt/landis-ii-8' \
    'gh pr create --body "... quarto render ..."' \
    "git commit -m \"bash -c 'dotnet build'\"" \
    "echo \"sh -c 'quarto render a.qmd'\"" \
    "grep -rn 'X=\"a b\" dotnet build' docs/" \
    'git commit -m "timeout 600 dotnet build"' \
    'echo "sudo msbuild x.sln"' \
    'man timeout'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = none ] || { echo "denied: $c" >&2; false; }
  done
}

@test "heavyCommands from the policy match anywhere, as written" {
  with_policy "{\"controllerHosts\": [\"$(hostname -s)\"], \"heavyCommands\": [\"dotnet +test\"]}"
  bash_hook "$G" 'git commit -m "run dotnet test in CI"'
  [ "$(decision)" = deny ]
  bash_hook "$G" 'quarto render a.qmd'
  [ "$(decision)" = none ]
}

@test ".NET builds are allowed on a host not in controllerHosts" {
  with_policy '{"controllerHosts": ["some-other-host"]}'
  bash_hook "$G" 'dotnet build -c Release'
  [ "$(decision)" = none ]
}

## ---------------------------------------------------------- R binary pin --

@test "rBinary advises on a bare Rscript and is silent on the pinned one" {
  with_policy '{"rBinary": "Rscript-4.6.1"}'
  bash_hook "$G" "Rscript -e '1'"
  [ -n "$(context)" ]
  bash_hook "$G" "Rscript-4.6.1 -e '1'"
  [ -z "$output" ]
}

@test "publish policy reads a push in an ssh script and a gh write after ;" {
  with_policy '{"publishRequiresApproval": true}'
  for c in "$(printf "ssh node bash -s <<'EOF'\ncd repo && git push\nEOF")" 'cd x;gh pr create --fill' \
    "bash -c 'gh pr merge 3'"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
  bash_hook "$G" 'git log --grep "git push"'
  [ "$(decision)" = none ]
}

@test "publish policy reads a push after a backslash line break, gh -R, a path to gh and more scripts" {
  with_policy '{"publishRequiresApproval": true}'
  for c in "$(printf 'git push \\\n  origin main')" "$(printf 'gh api repos/o/r/issues \\\n  -f title=x')" \
    'gh -R o/r pr create' 'gh --repo=o/r issue create' '/usr/bin/gh pr create --fill' \
    "bash -eo pipefail -c 'git push'" "watch -n5 'gh pr create --fill'" "echo 'git push' | sudo bash"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
}

@test "publish policy reads watch --interval, flock --command, bash --rcfile, shell() and a quoted gh" {
  with_policy '{"publishRequiresApproval": true}'
  for c in "watch --interval 5 'git push'" "flock /tmp/x.lock --command 'git push'" \
    "bash --rcfile x.rc -c 'git push'" "Rscript -e 'system (\"git push\")'" "Rscript -e 'shell(\"git push\")'" \
    '"gh" pr create --fill'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
  for c in 'grep -n "git" push.log' 'git commit -m "say \"git\" push"'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = none ] || { echo "asked: $c"; return 1; }
  done
}

@test "publish policy reads gh -Ro/r and an escaped or spaced system() quote" {
  with_policy '{"publishRequiresApproval": true}'
  for c in 'gh -Ro/r pr create' 'Rscript -e "system(\"git push\")"' "Rscript -e 'system( \"git push\")'"; do
    bash_hook "$G" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
}

@test "publish policy reads a quoted gh or git after a prefix or NAME=value" {
  with_policy '{"publishRequiresApproval": true}'
  for c in 'GH_DEBUG=1 "gh" pr create --fill' 'sudo "git" push' '{ "git" push; }'; do
    bash_hook "$G" "$c"
    [ "$(decision)" = ask ] || { echo "not asked: $c"; return 1; }
  done
  bash_hook "$G" 'echo "gh" pr create'
  [ "$(decision)" = none ]
}
