# Hooks

Hooks are the deterministic half of this toolkit. A `CLAUDE.md` rule is advisory --
the model can forget it, and in these projects demonstrably did, repeatedly. A hook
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
| `guard-destructive.sh` | `git reset --hard`, whole-tree `checkout`/`restore`, `git clean -f*`, `git branch -D`, `git worktree remove --force`, bare `--force` push, `--no-verify`, `rm -rf` of an renv library, forcible submodule ops | each discards work that is not cheaply recoverable; `--force-with-lease`, `git branch -d` and a plain `git worktree remove` are allowed |
| `guard-process-ownership.sh` | `pkill`, `killall`, `kill -9`, `docker kill/stop/rm/system prune`, `screen -X quit`, service stops | an agent once killed another project's multi-day run on a shared node. Escape hatch: add `# owner-verified: ...` after checking `ps -o pid,user,lstart` |
| `guard-staging.sh` | `git add -A`, `git add .`, `git add -u`, `git commit -a` | multiple sessions share worktrees; sweeping commits have captured unpushed submodule pointers and broken every node in a cluster |
| `guard-credentials.sh` | a command naming a path that a `Read()` deny rule in your Claude Code settings protects, unless it only lists, checks, sets permissions or copies into the folder or to another machine; a `git add` or `git commit` in the project's repository whose files hold a private key or service-account key | Claude Code applies a `Read()` deny rule to its file tools, the shell readers it recognises and redirections, but not to an `Rscript` or Python process, an unrecognised reader such as `xxd`, or a copy, any of which can put a key in the transcript. A committed key stays readable in every clone |
| `guard-policy.sh` | *policy-driven*: package installs, `air format`, heavy compute on a control node (pipeline runs, renders, package tests and checks, source builds, `dotnet build/test/publish/run/restore/msbuild`, `msbuild`, `Landis.Console`, `landis-ii-N` runs, `apptainer`/`singularity` runs and builds, `docker run`, large data reads); **asks you to confirm** publishing; advises on a bare `Rscript` | see below. Of the default heavy patterns, the commands (`dotnet`, `msbuild`, the console, `landis-ii-N`, `apptainer`/`singularity`, `quarto render`, `R CMD`, `docker run`) count only in command position: at the start, or after `;`, `&`, `\|` or `(`, then after an optional `do`, `then` or `else`, and after any of the prefixes `time`, `nice [-n N]`, `nohup`, `env`, `timeout`, `sudo`, `xargs`, `systemd-run` (with their options) and `VAR=val` assignments (quoted values included); the same holds at the start of a `bash -c` or `sh -c` string. A commit message, PR body, grep pattern or path that names one passes. R calls (`tar_make(`, `devtools::check`, `renv::install`, `st_read(` and the rest) match anywhere, because they sit inside `Rscript -e` strings. Patterns in the policy's `heavyCommands` replace the defaults and match anywhere in the command, as written |
| `guard-host-names.sh` | with `hostPatterns` or `forbiddenTerms`, **asks you to confirm** a commit message, PR or issue body, release note or staged diff that names one of your machines or a forbidden term; with `privateTerms`, asks only when this project's own names would reach another repo (a package, a fork, a gh issue or PR elsewhere) | a name in a commit is public and permanent, and says nothing about reproducibility. An `ssh` destination is not a published name, so it passes |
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
| `guard-host-names.sh` | *(asks, never denies)* a machine name from `hostPatterns` or a term from `forbiddenTerms` written into a file git tracks, or a `privateTerms` name written into a tracked file of another repo. Gitignored files -- `_hosts.R`, drafts -- and files outside a repository pass untouched |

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
| Edit, Write, NotebookEdit | `guard-host-names.sh` | asks before a machine name or forbidden term is written into a tracked file |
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
directory the r-project name wins. Above the repo root, a file, link or `.claude`
folder you do not own is skipped (`owned_by_me`), and the session start lists it.
The air hook searches the same way from the edited file's folder (`policy_search`),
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
rule in it is off unless the repo opts in**, because these projects deliberately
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
