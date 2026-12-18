#!/usr/bin/env bash
# PreToolUse(Bash): policy-driven guards. Every rule here is OFF unless the repo
# opts in via its policy file, because projects genuinely and deliberately
# disagree on each of these points.
#
# Recognised keys (all optional):
#   "packageInstall": "renv"        -- deny install.packages, devtools/remotes/pak/
#                                      BiocManager/Require installs, setupProject(),
#                                      and a bare renv::snapshot()
#   "rBinary": "Rscript-4.6.1"      -- advise when a bare Rscript/R call is used
#   "noAirFormat": true             -- deny `air format` in this repo
#   "publishRequiresApproval": true -- ASK before push, gh writes (incl. gh api
#                                      POST/PATCH/PUT/DELETE and implicit POSTs),
#                                      and gh extension installs
#   "controllerHosts": ["hostA"]    -- deny heavy compute when running on those hosts
#   "heavyCommands": [...]          -- regex list; defaults below
set -uo pipefail
. "$(dirname "$0")/_policy.sh"

payload="$(cat)"
hook_once "$payload" "$(basename "$0")" || exit 0
cmd="$(jq -r '.tool_input.command // empty' <<<"$payload" 2>/dev/null)"
[ -z "$cmd" ] && exit 0
n=" $(printf '%s' "$cmd" | tr '\n' ';' | tr -s '[:space:]' ' ') "

## ---------------------------------------------------------------- installs --
if [ "$(policy_get '.packageInstall')" = "renv" ]; then
  if grep -Eq 'install\.packages\(|devtools::install(_[a-z]+)?\(|remotes::install_|BiocManager::install\(|pak::(pak|pkg_install|local_install|local_install_deps)\(|Require::(Install|Require)\(|setupProject\(' <<<"$n"; then
    deny "BLOCKED: this project installs packages through renv only.
The package itself is not blocked, only this way of installing it.

Use, in the project session:
  renv::install(\"<repo>/<pkg>@<branch>\", lock = TRUE, prompt = FALSE)
  renv::restore()

To use a change made in a local clone of a package, push it to a branch and install
that branch as above. To try it before pushing, devtools::load_all() the clone. Commit
the lockfile only once the change is on the branch the project tracks: a pull-request
branch is usually deleted after it merges.

devtools, remotes, pak, Require::Install() and SpaDES.project::setupProject() all
install without recording the result in renv.lock, so the next restore on another
machine silently differs.

Never install development tools into the project library. For dev dependencies use
a vanilla session and pak::local_install_dev_deps(), so the project renv library
stays exactly what the lockfile says it is."
  fi
  if grep -Eq 'renv::snapshot\( *\)' <<<"$n"; then
    deny "BLOCKED: a bare renv::snapshot() rewrites the lockfile from whatever happens
to be installed right now. It has previously cut a lockfile from 437 entries to 69,
and it silently drops the GitHub remotes that pinned packages depend on.

Record the dependency at install time instead:
  renv::install(\"<repo>/<pkg>@<branch>\", lock = TRUE, prompt = FALSE)

If you truly need a snapshot, pass explicit packages and have the user review the
lockfile diff before it is committed."
  fi
fi

## ------------------------------------------------------------- air format --
if [ "$(policy_get '.noAirFormat')" = "true" ] && grep -Eq ' air +format' <<<"$n"; then
  deny "BLOCKED: this repo opts out of air formatting (noAirFormat in
$(policy_name)).

Its HEAD is not air-clean, so a reformat buries the real change in hundreds of
unrelated lines. Match the surrounding style by hand in the lines you touch."
fi
grep -Eq ' air +format[^;|&]*--exclude' <<<"$n" && \
  deny "BLOCKED: 'air format' has no --exclude flag. Put the exclusion in air.toml under [format] exclude = [...]."

## ----------------------------------------------------------- publishing ----
if [ "$(policy_get '.publishRequiresApproval')" = "true" ]; then
  pub=""
  # the whole line as text (git_text): a command after ; & | $( or a line break
  # counts (a backslash line break joins its lines), and so does one a quote opens
  # for a shell, ssh, watch or the like; git's global options and a path to git or
  # gh are taken out (git -C <dir> push, /usr/bin/gh)
  pn="$(git_text "$cmd")"
  grep -Eq " git +push$B" <<<"$pn" && pub="git push"
  grep -Eq " gh +(pr|issue) +(create|merge|comment|review|edit|ready|close|reopen|delete|transfer|lock|unlock)$B" <<<"$pn" && pub="gh publish"
  grep -Eq " gh +(release|repo|gist|label|secret|variable) +(create|edit|delete|upload|fork|rename|archive|set)$B" <<<"$pn" && pub="gh publish"
  grep -Eq " gh +(workflow +run|run +(rerun|cancel))$B" <<<"$pn" && pub="gh remote run"
  grep -Eq " gh +extension +(install|upgrade)$B" <<<"$pn" && pub="gh extension install: third-party code"
  ## gh api writes: an explicit method other than GET, or request fields with no
  ## method at all -- gh then sends a POST, which is how review replies get posted.
  while IFS= read -r call; do
    [ -z "$call" ] && continue
    method="$(printf '%s' "$call" | grep -Eio '(-X *|--method[ =]+)[a-z]+' | grep -Eio '[a-z]+$' | tail -1 | tr '[:lower:]' '[:upper:]')"
    if [ -n "$method" ]; then
      [ "$method" != GET ] && pub="gh api $method"
    elif grep -Eq ' (-f|-F|--field|--raw-field|--input)( |=|[^ -])' <<<"$call"; then
      pub="gh api POST (implied by request fields)"
    fi
  done < <(printf '%s' "$pn" | grep -Eo ' gh +api [^;|&]*')
  if [ -n "$pub" ]; then
    ask_user "Publish check ($pub): this project requires your confirmation before anything leaves this machine (publishRequiresApproval). Review the command, then approve or deny."
  fi
fi

## --------------------------------------------------- compute location ------
controllers=()
while IFS= read -r c; do [ -n "$c" ] && controllers+=("$c"); done < <(policy_list '.controllerHosts')
if [ "${#controllers[@]}" -gt 0 ]; then
  host="$(hostname -s 2>/dev/null || echo unknown)"
  for c in "${controllers[@]}"; do
    [ "$host" != "$c" ] && continue
    grep -Eq '^ *ssh ' <<<"$n" && break
    ## a memory-capped scope (or unit) is the sanctioned way to run something here
    grep -Eq 'systemd-run +--user[^;|&]*MemoryMax=' <<<"$n" && break
    ## The policy's heavyCommands replace the defaults and match anywhere in the
    ## command, as written. Defaults: pipelines, renders, package tests and checks,
    ## source builds, .NET builds, LANDIS-II runs (dotnet, the console, landis-ii-N,
    ## apptainer/singularity), and data reads. R calls match anywhere, because they
    ## sit inside Rscript -e strings. Commands match only in command position, so a
    ## commit message, a PR body, a grep pattern or a path that names one is not
    ## heavy. Command position, built from the parts below: the start, or after
    ## ; & | or (; then an optional shell keyword (do, then, else); then any number
    ## of the prefixes time, nice [-n N], nohup, env, timeout [options] N, sudo,
    ## xargs and systemd-run (each with options; a memory-capped systemd-run is
    ## allowed above), and VAR=val assignments (the value may be quoted, spaces and
    ## all); then the same again after any number of shells given a command string
    ## (bash -c "...", sh -lc '...').
    heavy="$(policy_list '.heavyCommands' | paste -sd'|' -)"
    if [ -z "$heavy" ]; then
      ## an optional directory before the command word (/usr/bin/dotnet); the console
      ## and landis-ii-N patterns already take any prefix
      path='([^ ;&|()]*/)?'
      start='(^|[;&|(]) *'
      keyword='((do|then|else) +)?'
      assign="[A-Za-z_][A-Za-z0-9_]*=(\"[^\"]*\"|'[^']*'|[^ ;&|()\"'])*"
      ## options, each with an optional argument (-u bob, --unit x, -k 5)
      opts="( +-[^ ;&|()]+( +[^- ;&|()][^ ;&|()]*)?)*"
      wrap="env$opts|timeout$opts +[0-9.]+[smhd]?|sudo$opts|xargs$opts|systemd-run$opts"
      prefix="((time|nice( +-n +-?[0-9]+)?|nohup|$wrap|$assign) +)*"
      ## options before -c, including -o <name> (bash -euo pipefail -c)
      shell_c="${path}(bash|sh|dash|zsh|ksh) +(-[A-Za-z]*o +[a-z]+ +|-[A-Za-z]+ +|--[a-z-]+ +)*-[A-Za-z]*c[A-Za-z]* +[\"']? *"
      at="$start$keyword$prefix($shell_c$keyword$prefix)*"
      r_calls='tar_make\(|quarto_render|rmarkdown::render|devtools::(check|test|install|build)|testthat::test_|rcmdcheck::|renv::(install|restore|rebuild)|pak::|DEoptim|simInitAndSpades|spades\(|sf::st_read|st_read\(|fread\(|rasterize\(|download\.file'
      commands="${path}quarto +render|${path}R +CMD +(check|build|INSTALL)|${path}docker +run|${path}dotnet +(build|test|publish|run|restore|msbuild)([ ;&|)\"']|$)|${path}msbuild(\.exe)?([ ;&|)\"']|$)|${path}dotnet +[^;&|]*Landis\.Console|[^ ;&|()]*Landis\.Console|[^ ;&|()]*landis-ii-[0-9]+(\.cmd)?[\"']?([ ;&|)]|$)|${path}(apptainer|singularity) +(run|exec|build)"
      heavy="$r_calls|$at($commands)"
    fi
    if grep -Eq "$heavy" <<<"$n"; then
      deny "BLOCKED: '$host' is a control node, and this command is heavy compute.

Running builds, renders, simulations or checks here has repeatedly exhausted the
control node's memory and killed the user's interactive session along with the
scheduler.

Heavy includes package tests and checks, source builds, .NET builds, LANDIS-II
runs, renders, and large data reads -- not only pipeline runs.

Dispatch it to a compute node instead:
  ssh <compute-node> 'bash -s' < script.sh
or launch it through the project's own submission path (a crew/crew.ssh controller,
or the project's launch script), which places the work on a worker.

If it genuinely must run here, cap it so a runaway dies alone:
  systemd-run --user --scope -p MemoryMax=4G -p MemorySwapMax=0 <command>

Light orchestration (git, tar_progress, tar_manifest, tar_meta, tar_outdated,
tar_validate) on the control node is fine."
    fi
    break
  done
fi

## --------------------------------------------------------- R binary pin ----
rbin="$(policy_get '.rBinary')"
if [ -n "$rbin" ] && grep -Eq '(^| )(Rscript|R) +(-e|--vanilla|--no-init-file|CMD)' <<<"$n"; then
  grep -q "$rbin" <<<"$n" || \
    advise "NOTE: this project pins its R binary to '$rbin' (rBinary in
$(policy_name)). A bare 'Rscript'/'R' call resolves to the version
manager's default, which is often an older R with a different library, and the
resulting errors look like package problems rather than a version mismatch.
Prefer: $rbin -e '...'"
fi

exit 0
