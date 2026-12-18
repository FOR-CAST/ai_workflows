# Hooks

Hooks are the deterministic half of this toolkit. A `CLAUDE.md` rule is advisory --
the model can forget it, and demonstrably does, repeatedly. A hook
runs every time.

All hooks here are written to **fail open**: an error inside a hook never blocks
your work. Every blocking hook names the safe alternative in its message, so a
block redirects rather than stalls.

When a hook blocks a command, Claude should not reach the same effect another way --
a different tool, a script, a reworded command. It reports the block, says why it looks
wrong if it does, and hands the user the exact command to run or approve.

The scripts run on Linux and on macOS (bash 3.2, BSD userland). Each has tests in
[`tests/hooks/`](../tests/hooks), which CI runs on both; see
[maintaining.md](maintaining.md).

## r-project-core

### SessionStart

| Script | What it does |
| --- | --- |
| `session-context.sh` | Warns when `jq` is missing (every guard then allows everything). Prints host and its role (control vs compute), the loaded project policy, the root-cause rule for fixing defects, the review rule for finished work (`/code-review` and an intent review, from `r-code-review:change-review`), long-running processes already on the machine **labelled as not yours** (not shell wrappers or read-only tools that only name a run), running containers, detached screens, the git branch, uncommitted changes that predate the session, and any drifted submodule pointers. |

This exists because three of the most expensive recorded mistakes -- running heavy
compute on a control node, signalling another project's process, and staging a
concurrent session's work -- all happen because that information was not visible at
the moment it mattered.

r-project-core 0.7.0 renamed the per-session override variables to
`AI_WORKFLOWS_HOST_PATTERNS`, `AI_WORKFLOWS_LONGRUN_PATTERNS` and
`AI_WORKFLOWS_ASCII_EXT`. The old names, with the organisation prefix, are no longer
read. The session report prints a warning for each old name still set, with its new
name.

### PreToolUse / Bash

| Script | Denies | Why |
| --- | --- | --- |
| `guard-destructive.sh` | `git reset --hard` (after other words, as in `git reset -q --hard` or `git reset HEAD~1 --hard`, or shortened to `--h`, `--ha` or `--har`, which git accepts), whole-tree `checkout`/`restore` (`.`, `./` or `:/` among its words, whatever their order; `git restore --staged .` without `--worktree` only unstages and passes, and `git restore .Rprofile` names one file), `git clean -f*`, `git branch -D`, `git worktree remove --force`, a force push without a lease (`--force` or `-f`, alone or in a group, which also turns off a `--force-with-lease` given with it; or a `+refspec` without `--force-with-lease`; `--force-if-includes` alone is no lease), read from the push's own words, `--no-verify`, `rm -rf` of an renv library, forcible submodule ops. The whole command is read as text, as a heredoc, an `ssh` or `bash -c` script, `git submodule foreach '...'` or `Rscript -e 'system(...)'` may run what it holds, with a backslash line break joining its lines and git's global options taken out (`git -C <dir> reset --hard`, `(git -C <dir> reset --hard)`); for a reset, checkout, restore or push, that command's own words are read, unquoted (`git reset "--hard"`, `$'--hard'`), up to the end of the command, a `# comment` or the quote that closes the script it sits in (`bash -c 'git reset --hard' && echo 'done'`, also when the script is written in adjacent pieces such as `'it'"'"'s'`), with redirections left out (`git push --force>/dev/null`); `--no-verify`, `git clean -f`, `git branch -D` and `git worktree remove --force` are matched in the text up to a `;`, `&` or `\|`, as on main, and so are the text `git reset --hard` and `git checkout` or `git restore` of `.`, `./` or `:/` right before a quote, bracket or comma, so a git string another program runs is denied however its quote ends (`system("git reset --hard", intern = TRUE)`, `os.system("git checkout -- .")` in a heredoc). A message or search pattern that names a reset, checkout or restore is denied too; one that names a push, only after a space, `;`, `\|`, `&`, `$(` or a line break | each discards work that is not cheaply recoverable; `--force-with-lease`, `git branch -d` and a plain `git worktree remove` are allowed |
| `guard-process-ownership.sh` | `pkill`, `killall`, `kill -9`, `docker kill/stop/rm/system prune`, `screen -X quit`, service stops | an agent once killed another project's multi-day run on a shared node. Escape hatch: add `# owner-verified: ...` after checking `ps -o pid,user,lstart` |
| `guard-staging.sh` | `git add -A`, `git add -u` (alone, in a group such as `-fA` or `-vu`, or shortened to `--al` or `--upd`, before any `--`), `git add` of the whole tree (`.`, `./`, `:/` or `*`, after options or `--`), and `git commit -a` (also in a group, `-qam`; not `-mall`, whose `all` is the message). `git stage`, git's other name for add, counts the same. Each command's own words are read, unquoted (`$'...'` decoded, an empty `""` kept), up to the end of the command or the quote that closes the script it sits in (a `;` or `\|` inside a quoted message does not end it, and a `# comment`, a redirection such as `2>&1`, or the words of a `$( )` are not its words); `git commit-tree` is not `git commit`. The whole command is read as text: after `;`, `&&`, `\|`, a line break or `$(` (a backslash line break joins its lines), in a heredoc, and in the script a quote opens for a shell (`bash -eo pipefail -c` too), `bash --rcfile <file> -c`, `eval`, `flock -c` or `--command`, `ssh <host>`, `git submodule foreach`, `watch` (`--interval 5` too), `system(` or `shell(`, or for a shell a pipe feeds (`\| sudo bash` too); with git's global options or folder taken out (`git -C <dir>`, `/usr/bin/git`, `\git`, and a quoted `"git"` where a command starts, also after `{`, `then`, a prefix such as `sudo -u <user>` or `timeout 5m`, or `NAME=value`). A message that names one of these after a space, `;`, `\|`, `&`, `$(` or a line break is denied too; one right after a quote, a backtick or `(` (`grep "git add -A"`, ``Block `git add -A` ``) is not | multiple sessions share worktrees; sweeping commits have captured unpushed submodule pointers and broken every node in a cluster |
| `guard-credentials.sh` | a command naming a path that a `Read()` deny rule in your Claude Code settings protects, unless it only lists, checks, sets permissions or copies into the folder or to another machine; a `git add` (or `git stage`) or `git commit` in the session's repository, in the one that holds the project's policy file (a session opened in a package or module inside the project reads that file, when you own it), or in a submodule of either (in the main checkout or a linked worktree), whose files hold a private key or service-account key, in the folder the command runs in: after a `cd`, `pushd` or `popd`, and git's `-C`, `--work-tree` or `--git-dir` (an escaped space, `my\ dir`, included). A `bash -c` or `sh -c` script (`$'...'` decoded, `bash -eo pipefail -c`, `bash --rcfile <file> -c`, and each `find -exec sh -c`), an `eval`, a `watch`, a `flock -c` or `--command`, the `system(...)` or `shell(...)` of an `Rscript -e` (a pinned `Rscript-4.6.1` too) or `python -c` (after prefixes such as `sudo -u <user>` or `systemd-run --user --scope`), a `$( )` and what a pipe feeds a shell are read as commands, and so is a quoted `"git"` that starts one (also after `{`, a prefix such as `sudo` or `NAME=value`); other text in quotes is not, and neither is an `ssh` command, which runs on another machine. A quoted or escaped path counts as one path, a redirection (`> /dev/null`) is not a path, and `-a` counts only among the commit's options, not in its message | Claude Code applies a `Read()` deny rule to its file tools, the shell readers it recognises and redirections, but not to an `Rscript` or Python process, an unrecognised reader such as `xxd`, or a copy, any of which can put a key in the transcript. A committed key stays readable in every clone |
| `guard-policy.sh` | *policy-driven*: package installs, `air format`, heavy compute on a control node (pipeline runs, renders, package tests and checks, source builds, `dotnet build/test/publish/run/restore/msbuild`, `msbuild`, `Landis.Console`, `landis-ii-N` runs, `apptainer`/`singularity` runs and builds, `docker run`, large data reads); **asks you to confirm** publishing; advises on a bare `Rscript` | see below. Of the default heavy patterns, the commands (`dotnet`, `msbuild`, the console, `landis-ii-N`, `apptainer`/`singularity`, `quarto render`, `R CMD`, `docker run`) count only in command position: at the start, or after `;`, `&`, `\|` or `(`, then after an optional `do`, `then` or `else`, and after any of the prefixes `time`, `nice [-n N]`, `nohup`, `env`, `timeout`, `sudo`, `xargs`, `systemd-run` (with their options) and `VAR=val` assignments (quoted values included); the same holds at the start of a `bash -c` or `sh -c` string. A commit message, PR body, grep pattern or path that names one passes. R calls (`tar_make(`, `devtools::check`, `renv::install`, `st_read(` and the rest) match anywhere, because they sit inside `Rscript -e` strings. Patterns in the policy's `heavyCommands` replace the defaults and match anywhere in the command, as written |
| `guard-host-names.sh` | with `hostPatterns` or `forbiddenTerms`, **asks you to confirm** a commit message, PR or issue body, release note or staged diff that names one of your machines or another project or client; with `privateTerms`, asks only when this project's own names would reach a repo that is not its own (a shared package, a fork, a gh issue or PR elsewhere, a gist) or a folder it cannot work out (a `cd` to a variable set neither in the command nor in the environment, a folder not there yet). A commit in such a folder is asked about whatever its message, with any of the three lists set, since what it would record cannot be read. Its own repos are its repo (the one holding the policy file, which a session opened in a module or package inside the project reads too; by any URL its `origin` pushes to, or the one it fetches from when it has no push URL; a repo it only fetches from, with pushes going to a fork, is not its own), every worktree of it, every clone that pushes to it, and those listed in `ownRepos` (matched the same way, by the URLs their `origin` pushes to). A gh command acts on its `--repo`, `-R` (before its group too, `gh -R <repo> pr create`, or `-R<repo>`) or `GH_REPO` (on the command, set earlier in it, or in the environment), else on the remote gh picks (`gh repo set-default`, else the first of `upstream`, `github` and `origin`); `gh repo create`/`edit` on the repo it names, `gh api` on the `repos/OWNER/NAME` of its endpoint; an endpoint that names no repo (`graphql`) counts as another repo. It reads the text a command publishes: git commit, tag, notes and merge messages (`--message` shortened too, as git takes `--mess`), the name of a tag it makes (not one it lists or deletes), a commit's or tag's `--trailer` and `--author`, and the author or committer set by `git -c user.name=` (or `user.email=`, in any case, quoted or not) or `GIT_AUTHOR_NAME=` and the like (also in a `bash -c`, `eval`, `watch` or `flock -c` script, or the `system(...)` of an `Rscript -e`, which it walks like any other command, and in a commit handed to `ssh`, read as text with its escaped quotes taken out); the messages, titles and descriptions of gh pr, issue, release, gist and repo commands that write (`create`, `edit`, `comment`, `review`, `merge`), the comment of a `close` or `reopen`, and the name and description of a `gh label create`/`edit`; the fields of a `gh api` call that writes (a graphql query read from a file counts as one); the text of a `--body-file`, `-F` (also `-F<file>`), `$(cat <file>...)` (or `head`, `tail`, after a `cd <dir> &&` in the same `$( )`), gist file or release asset (text files only; an asset's `#label` too); the path of each file a commit adds or renames, and the name of each file a gist or release publishes (without its folders); a message read from stdin through a `<` file or a pipe, and a gist made from stdin; this machine's name for `$(hostname)`, `` `hostname` ``, `$(uname -n)`, `$(uname -a)` (`-n` or `-a` among its options) or `$HOSTNAME` in a message, its short name for `$(hostname -s)` or `${HOSTNAME%%.*}`, and the name up to its last dot for `${HOSTNAME%.*}` (not in single quotes, nor escaped: `\$HOSTNAME`, `\$(hostname)`); and, for a commit the shell runs (not one quoted text only mentions), what it records: the index (left out when the commit names paths without `-i`), the working-tree text of the paths it names (all tracked files with `-a`), and the new files a `git add` earlier in the command stages (ignored ones too with `-f`). Each as it stands when the command starts; not the other paths on the line, nor a `$NAME` in single quotes. git runs with fsmonitor, textconv and external diff off and fetches no missing object (`GIT_NO_LAZY_FETCH`, git 2.44 or later), and reads the working tree, which runs a repo's clean filters, only in the session's repo, the project's and their submodules; in any other repo the files a commit names are read directly (up to 256 KiB of each, and 200 files), and `-a` checks only the index. A link is read as the path it points to; a FIFO, device or binary file is not read | a name in a commit is public and permanent, and says nothing about reproducibility. An `ssh` or `scp` destination and a path to a draft are not published names, so they pass |
| `guard-long-run-interlock.sh` | commands that run R (not text that only mentions an install, such as a grep pattern or a commit message) for package installs (renv, pak, remotes, devtools, Require, `setupProject()`), `renv::checkout()` and node syncs **while a long run of the same project is live**; `renv::purge()`/`rebuild()`, installs into a repo without renv, and commands whose target project is unclear, while a long run of **any** project is live. A run is an R or model process: Claude Code's shell wrappers and read-only tools (`gh`, `git`, `grep`, `rg`, `tail`, `less`, `ssh`) whose command line only names one do not count | syncing swaps the R library out from under active workers. A run in another renv project loads its own library, but shares the renv cache that purge and rebuild rewrite |
| `advise-bash-hygiene.sh` | *(never denies)* notes a leading `cd` (the shell's cwd does not persist between calls) and a long command still on the default 2-minute timeout | ~3,000 cwd resets and 64 timeouts in the record |

### PreToolUse / MCP tools

| Script | What it does |
| --- | --- |
| `guard-mcp.sh` | with `publishRequiresApproval`, **asks you to confirm** an MCP tool whose name says it writes, publishes or runs code (`create_pull_request`, `trash_file`, `btw_tool_run_r`). The first recognised verb in the tool's own name decides, so `get_pull_request_review_comments` is a read. MCP tools have no read/write flag, so this is a backstop: a tool with an unrecognised name goes through |

The Bash guards never see MCP tools. Without this, a GitHub MCP server could open a
pull request, or an R-session server run code, with no prompt.

### PreToolUse / Edit, Write, NotebookEdit

| Script | Denies |
| --- | --- |
| `guard-generated-files.sh` | hand-edits to `man/*.Rd`, `NAMESPACE`, `renv.lock`, `renv/activate.R`, `_targets/meta/`, and to `README.md`/`*.html` where a `.qmd`/`.Rmd` source sits beside them |
| `guard-ascii.sh` | non-ASCII in `.R`, `.qmd`, `.Rmd`, `.bib` (or the policy's `asciiExtensions`); reports each character, its code point, the first line it appears on, and the ASCII or LaTeX replacement |
| `guard-host-names.sh` | *(asks, never denies)* a machine name from `hostPatterns` or a term from `forbiddenTerms` written into a file git tracks, or a `privateTerms` name written into a tracked file of a repo that is not the project's own (see `ownRepos`). Gitignored files -- `_hosts.R`, drafts -- and files outside a repository pass untouched |

### PostToolUse / Edit, Write

| Script | What it does |
| --- | --- |
| `r-format-and-parse.sh` | parse-checks every edited `.R` file and runs `air format` where the project has an `air.toml` and no `noAirFormat`, except on a tracked file that was not air-clean at `HEAD`; reports back so a syntax error surfaces in the same turn |
| `check-citations.sh` | extracts every DOI written, resolves it, and reports **the title it actually resolves to**. A DOI that 404s is flagged as probably fabricated; a DOI resolving to a different paper than claimed is visible in the reported title; new bib entries with no DOI are listed as unverified. Degrades to "could not verify" offline -- it never false-accuses. Also runs by hand on files R generated, which the hook never sees: `check-citations.sh --file citations/r-packages.bib CITATION.cff` exits 1 if a DOI does not resolve |

## r-package-dev

These hooks act only in an R package: a `DESCRIPTION` with a `Package:` field, no
`Type:` other than `Package`, and a `NAMESPACE` beside it. A project's `DESCRIPTION`
(`Type: project`, or no `NAMESPACE`) does not count, even when it names a package.

| Event | Script | What it does |
| --- | --- | --- |
| PreToolUse | `guard-news-dev-heading.sh` | denies a `NEWS.md` heading that names a development version (`# pkg 1.2.0.9027`) in a package. Release retitling renames one heading only, so a numbered one is left above the release, advertising versions that never shipped. Carrying an existing heading through an edit, or deleting one while folding the file back in, both pass |
| PostToolUse | `rbuildignore-claude.sh` | appends `^\.claude$` to `.Rbuildignore` when a `.claude/` dir appears in a package -- removes a check NOTE that occurred 28 times |
| PostToolUse | `check-doc-sync.sh` | records each `R/*.R` file in a package whose roxygen lines this session's Edit or Write changed |
| Stop | `check-doc-sync.sh` | blocks the turn once if a recorded file's roxygen differs from `HEAD` and `NAMESPACE` and `man/*.Rd` have not changed since the edit, and reminds you to check the roxygen2 version first |

`check-doc-sync.sh` counts only files this session edited, so another session's
uncommitted roxygen in a shared worktree does not block it; within a file both
sessions edited, all roxygen changes count. A package nested in a project is
checked. A set of changes is reported again only after a later roxygen edit to one
of its files. Edits made through Bash are not seen. Git reads objects only
(`cat-file`), so no repository's clean filter, fsmonitor or external diff runs. The
record lives in `${XDG_STATE_HOME:-~/.local/state}/ai-workflows/doc-sync/`, on the
machine that ran the session; a session idle for 30 days is deleted.

## landis-ii-dev

For people who develop LANDIS-II extensions and libraries in C#/.NET. It needs no
R. The policy-driven guards follow `.claude/landis-ii-policy.json` (see
[installation.md](installation.md#a-landis-ii-clone)); without that file only the
guards that need no policy stay active.

### SessionStart

| Script | What it does |
| --- | --- |
| `session-context.sh` | Prints nothing unless the repo tracks a `*.csproj` that mentions `Landis.`, or the project enables `r-landis-ii` or `r-bundle-landis`. Otherwise it prints host, role, a jq warning and the policy status (the same lines as r-project-core's report), then one of two endings. In a LANDIS-II repo: the development rules in one paragraph (search upstream issues and PRs before a fix, and build and test a fix already open or merged rather than write a second; build the test first; add CI as its own PR; `/code-review high` plus an intent review; the issue and PR skills), and up to five findings from `portability-scan.sh`. In an R project that runs LANDIS-II: one pointer to `defect-analysis` |

`portability-scan.sh [--base REF] [--github] [--max N] [DIR]` is also a stand-alone
check. It reads git-tracked files and reports build and release defects that stop a
repo building anywhere but its author's machine: builds that write to an install
folder, absolute or undownloaded `HintPath`s, committed DLLs, a download script that
swallows errors, a missing NuGet feed, a Debug build in the installer, a DLL the
installer does not list, version strings that disagree, paths joined with a
backslash, and CRLF in shell scripts. It needs only bash, git and POSIX tools, so it
should run in Git Bash on Windows (untested). With `--base` it separates new findings
from existing ones and exits 1 on a new one; `--github` prints Actions annotations.
The `tests-and-ci-first` skill embeds a copy to drop into a repo's CI.

### PreToolUse

| Matcher | Script | What it does |
| --- | --- | --- |
| Bash | `guard-destructive.sh`, `guard-process-ownership.sh`, `guard-staging.sh`, `guard-credentials.sh`, `guard-policy.sh`, `guard-host-names.sh` | the same scripts as the r-project-core rows above, byte for byte (see the sync rule below). `guard-policy.sh` here is used for `publishRequiresApproval`, `controllerHosts` and `heavyCommands`; the keys that concern R (`rBinary`, `packageInstall`, `noAirFormat`) have nothing in a C# repo to match |
| Edit, Write, NotebookEdit | `guard-host-names.sh` | asks before a machine name or forbidden term is written into a tracked file, or a private term into a tracked file of a repo that is not the project's own |
| `mcp__.*` | `guard-mcp.sh` | asks before an MCP tool whose name says it writes, publishes or runs code, when `publishRequiresApproval` is set |

The r-project-core hooks for R files (ASCII, generated files, `air format`,
citations), the live-run interlock and the Bash-hygiene note are not part of this
plugin.

### The sync rule

Each plugin has to work on its own, so landis-ii-dev carries copies of these
r-project-core files: `_policy.sh`, `guard-policy.sh`, `guard-host-names.sh`,
`guard-staging.sh`, `guard-credentials.sh`, `guard-destructive.sh`,
`guard-process-ownership.sh` and `guard-mcp.sh`. r-project-core is the source. Edit
the file there, then run:

```sh
.github/scripts/sync-shared-hooks.sh          # copy the changed files, keeping the mode
.github/scripts/sync-shared-hooks.sh --check  # list files that differ, exit 1 if any
```

`--check` runs inside `check-consistency.sh`, which CI runs. The script also keeps
the copy of `portability-scan.sh` inside
`skills/tests-and-ci-first/references/portability-scan.md` (between the lines
`# >>> portability-scan.sh` and `# <<< portability-scan.sh`) identical to
`plugins/landis-ii-dev/scripts/portability-scan.sh`; there the script in
landis-ii-dev is the source. A changed guard copy is a change to both plugins, so
both need a version bump. A changed `portability-scan.sh` block has both its files in
landis-ii-dev, so only that plugin needs one.

### Shared functions and `hook_once`

`_policy.sh` holds what the guards share: finding the repo root through git, reading
the policy file (`policy_get`, `policy_list`), listing processes, and the `deny`,
`advise` and `ask_user` replies. It looks for `.claude/r-project-policy.json` or
`.claude/landis-ii-policy.json` in each directory from the repo root upward; in one
directory the r-project name wins. A linked worktree without one reads what its
main checkout reads -- that checkout's file, then one above it -- before looking
above itself, since a gitignored policy file exists only where it was written
(`main_checkout`; for a submodule, the checkout its `core.worktree` names inside
the superproject; for a submodule of a linked worktree, what that worktree reads). Outside the repo -- the main checkout's file, or one above it or
above the repo root -- a file, link or `.claude` folder you do not own is skipped
(`owned_by_me`), and the session start lists it. No git call a guard
makes takes a folder that is itself a git directory, found by searching up from a
folder, for a repository (`safe.bareRepository=explicit`, set through
`GIT_CONFIG_COUNT`; git 2.38 or later): a clone can write a folder's `HEAD`, `config`
and `index` as plain files, and that config's filters and fsmonitor command would
otherwise run before you see the command. A bare repository the session opens in is
still read, with `--git-dir`. The project's repo is the one git finds from the policy
file's folder (`policy_repo`). `walk_commands` splits a command
line into its commands and follows `cd`, `pushd` and `popd` (inside `$( )` and a
`bash -c` script too, and in a `watch`, `flock -c` or `system(...)` script), so
guard-host-names and guard-credentials agree on where each git command runs; a
`$( )` is skipped whole, with any heredoc inside it (`close_at`). `git_text` gives
guard-staging, guard-destructive and the publish check in guard-policy the whole
line as text: a backslash line break joins its lines, there is a space after each
`;`, `&`, `|` and `$(`, and after the quote that opens a script for a shell (with
its options), `eval`, `flock -c`, `ssh`, `git submodule foreach`, `watch`,
`system(` or `shell(`; `\git`, a path to git or gh, and a quoted `"git"` where a
command starts (also after `{`, a prefix or `NAME=value`: `GIT_LEAD`) read as git
or gh, git's global options and gh's `-R` are taken out, and `git stage` reads as
`git add`. `git_args` then reads each command's own
words with one shell reader (`cw` in `AWK_SH`), in one pass over the line, whose
line breaks `git_text` marks: when the git sits inside a quote or backticks, it
reads the whole word that quote is part of (`'it'"'"'s'`), so the quote that
closes the script ends the command; a `#` comment or a heredoc body is read a
line at a time, so an apostrophe in it does not change how later quotes pair.
Words are unquoted (`$'...'` decoded) by `toks`, which `words_of -u` shares,
redirections are left out, and the command ends at an unquoted `;`, `&`, `|`, `)`,
line break or `#` comment, without the words of a `$( )`.
The air hook searches the same way from the edited file's folder (`policy_for`),
with the session's repo root as the boundary when the file is inside it, else the
file's own repo root; skips outside the session's repo are not listed.

`r-bundle-landis` enables r-project-core and landis-ii-dev together, so one tool call
reaches two copies of each guard, and Claude Code runs them in parallel. `hook_once
<payload> <key>` makes only one of them act. Each copy tries `mkdir` on
`$XDG_RUNTIME_DIR/claude-hook-once-<uid>/<session_id>/<tool_use_id>-<key>-<cksum>`
(`TMPDIR` or `/tmp` when `XDG_RUNTIME_DIR` is unset), where `<cksum>` is the `cksum`
of the calling script. The first copy to create the directory acts and the other
exits silently. Copies that are byte-identical compute the same name, so they act
once; copies that differ (installed from different releases, or edited locally)
compute different names, so each acts on its own rules.

`SessionStart` has no `tool_use_id`, so `session-context.sh` passes a key that starts
`session-shared-` and names the source (`startup`, `resume`, `clear`, `compact`). The
locks for that key are numbered. A copy finds the highest number taken; if that lock
is less than a minute old (two, with GNU `find`), another copy of the same event made
it, and this copy stays silent. Otherwise it tries `mkdir` on the next number, and
only the copy that creates it prints the shared lines. Both copies of one event try
the same number, so the clock cannot split them; a compact or resume later in the
session finds the last lock old and prints again.

Lock directories older than a day are removed. If `jq` is missing, or the payload
has no `session_id` or no usable id, or the script cannot be read for its checksum,
there is no lock and every copy acts. If the lock `mkdir` fails for any other reason
(a full or read-only disk), the copy acts unless the lock already exists. So a
failure gives a repeated message, never a missing one.

## Policy-driven guards

`guard-policy.sh` reads `.claude/r-project-policy.json` (or, in a LANDIS-II repo,
`.claude/landis-ii-policy.json`) from the repo root. **Every
rule in it is off unless the repo opts in**, because projects deliberately
disagree with each other:

- `air format` is mandatory in most repos and explicitly forbidden in a few whose
  HEAD is not air-clean;
- R is pinned to different versions, and some repos pin nothing;
- only some machines are control nodes.

Hardcoding either side would be wrong somewhere. See
[installation.md](installation.md) for the keys.

## Turning things off

- One plugin: `/plugin disable r-package-dev@ai-workflows`
- One hook: remove its entry from that plugin's `hooks/hooks.json`
- Everything, temporarily: `"disableAllHooks": true` in settings
- A single policy rule: remove the key from the policy file
  (`.claude/r-project-policy.json` or `.claude/landis-ii-policy.json`)

If a guard fires when it should not, the fix is almost always a policy value rather
than a code change. Report which key and why.

## Writing your own

Two things learned building these:

1. **Resolve repo identity through git, not the working directory.** Repos here are
   reachable under more than one path (parts of `~/GitHub` are symlinks), so a hook
   that string-matches `$PWD` gives different answers depending on how the session
   was opened. Use `git rev-parse --show-toplevel | xargs readlink -f`.
2. **Pick the weakest decision that is still safe.**
   - `deny` -- only when there is a safe alternative the model can take instead
     (`--force-with-lease`, `renv::install(..., lock = TRUE)`, dispatching over
     `ssh`). A deny cannot be approved from the permission prompt, so never use it
     for something that should end in "yes, go ahead".
   - `ask` -- for actions that are fine once a person has looked, such as a push or
     a merge. It forces a permission prompt even in auto mode. The reason text is
     shown to you, not to the model.
   - `additionalContext` with no decision -- for legitimate-but-risky commands.
     Informs the model without blocking.
