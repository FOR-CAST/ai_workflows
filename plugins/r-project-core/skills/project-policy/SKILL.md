---
name: project-policy
description: Create or update .claude/r-project-policy.json, the per-repo policy file that drives this plugin's guardrails -- pinned R binary, package-install discipline, air opt-out, publish approval, control-node hosts, and long-run process patterns. Use when setting up a repo, or when a guardrail is firing wrongly or not firing at all.
argument-hint: "[optional: repo path]"
disable-model-invocation: true
allowed-tools: Read, Write, Edit, Bash(git -C:*), Bash(jq:*), Bash(cat:*), Bash(ls:*), Bash(hostname:*), Grep, Glob
---

# Project policy file

The guardrails in this plugin ship the *mechanism*; each repo declares its own
*policy*. That split exists because projects genuinely and deliberately
disagree:

- `air format` is mandatory in most repos and **explicitly forbidden** in a few
  whose HEAD is not air-clean;
- R is pinned to different versions, and some repos pin nothing;
- some projects install exclusively through `renv`; others do not;
- only some machines are control nodes.

Hardcoding either side of any of these would be wrong somewhere. An absent policy
file means "no opinion": only the universally-safe guards stay active.

## Write it to `<repo>/.claude/r-project-policy.json`

```json
{
  "rBinary": "Rscript-4.6.1",
  "packageInstall": "renv",
  "noAirFormat": false,
  "publishRequiresApproval": true,
  "controllerHosts": ["control-node-name"],
  "hostPatterns": ["control-node-name", "worker-node-name"],
  "forbiddenTerms": ["other-client-name"],
  "privateTerms": ["this-project-name", "study-area-name"],
  "ownRepos": ["owner/this-project-module", "this-project-utils"],
  "longRunPatterns": ["tar_make", "DEoptim", "spades", "landis"],
  "heavyCommands": ["tar_make", "quarto render", "devtools::check", "docker run"],
  "asciiExtensions": ["R", "qmd", "Rmd", "bib"]
}
```

A package under `packages/` with no file of its own uses the nearest one above it.
A linked worktree with none of its own uses what the main checkout uses -- its file,
or one above it -- when you own it, so one gitignored file covers every worktree of
the repo; a worktree of a submodule, and a submodule of a worktree, read the
superproject's. A separate clone
is not a worktree: copy the file into it, unless one in a folder above it covers it.
Above the repo root the hooks read only a file you own, in a `.claude` folder you
own; any other is skipped, and the session start lists it. In a clone another user
owns, git finds no repo until it is added to `safe.directory`, so the repo root is
the folder the session opened in.

| Key | Effect when set |
| --- | --- |
| `rBinary` | a bare `Rscript`/`R` call gets a non-blocking note naming the pinned binary |
| `packageInstall: "renv"` | denies `install.packages()`, `devtools::install*`, `remotes::install_*`, `BiocManager::install()`, `pak::pak()`/`pkg_install()`/`local_install()`, `Require::Install()`, `setupProject()`, and bare `renv::snapshot()` |
| `noAirFormat: true` | denies `air format` in this repo |
| `publishRequiresApproval: true` | forces a permission prompt -- even in auto mode -- for `git push`, `gh` writes (pr/issue/release/repo changes, `workflow run`), `gh api` writes including the implicit POST of `-f`/`-F`/`--input` without a method, `gh extension install`, and MCP tools whose names say they write or run code |
| `controllerHosts` | denies heavy compute when `hostname -s` matches one of these, unless the command is an `ssh` dispatch |
| `heavyCommands` | overrides what counts as heavy for `controllerHosts` |
| `hostPatterns` | asks before a machine name reaches a commit message, a PR or issue body, release notes, the staged diff, or a tracked file. Patterns match whole words, and only letters join a word. Gitignored files and `ssh` destinations are exempt |
| `forbiddenTerms` | asks before another project's or client's name reaches a commit message, a PR or issue body, release notes, the staged diff, or a tracked file. Same whole-word matching as `hostPatterns` |
| `privateTerms` | asks before this project's own names reach a repo that is not its own: an edit or commit in a shared package or a fork, or a gh issue, PR or release for another repository. Silent in the project's own repos: its repo, every worktree of it, every clone that pushes to it, and those in `ownRepos` |
| `ownRepos` | the project's own packages and modules, as `owner/name`, or a bare name for that name under any owner: `privateTerms` are silent there too |
| `longRunPatterns` | what the live-run interlock and the SessionStart report look for |
| `asciiExtensions` | which file types the ASCII guard covers (default `R r qmd Rmd rmd bib`) |

## How to fill it in for a repo

1. **`rBinary`** -- read it from the project's own docs, or infer from `renv.lock`:
   ```sh
   jq -r '.R.Version' renv.lock       # e.g. 4.6.1  ->  "Rscript-4.6.1"
   ```
   Only set it if the project actually installs versioned binaries (rig-style).
2. **`packageInstall`** -- set `"renv"` if `renv.lock` is present and the project
   treats it as the source of truth.
3. **`noAirFormat`** -- set `true` only if the repo says so, or if
   `air format --check .` reports a large diff on an untouched tree. Check:
   ```sh
   air format --check . 2>&1 | tail -5
   ```
4. **`controllerHosts`** -- the machine that schedules work and hosts the user's
   interactive session. If the project has an `_hosts.R.example`, the control node
   is the one *not* in the worker list. Ask if unsure; getting this wrong either
   blocks legitimate work or fails to prevent an OOM.
5. **`publishRequiresApproval`** -- default this to `true`. Turning it off should
   be a deliberate decision by the user, not an inference.
6. **`hostPatterns`** -- every machine the user works on, including the controller.
   Set it where infrastructure identity is meant to stay private. Expect prompts if
   a name is also an ordinary word in the domain (a genus, a place, a person); that
   is the guard working, since only a person can tell those apart; the prompt
   quotes the matched text so they can. Each pattern matches a whole word, and only
   letters join a word: a species code built from a genus passes, while `name2` and
   `name_cores` still match. Narrow the pattern (`"nodename\\."`, or the fully
   qualified name) if the noise outweighs the protection.
7. **`forbiddenTerms`** -- other projects' and other clients' names, which this project
   must never publish. Asked about everywhere, like `hostPatterns`.
8. **`privateTerms`** -- this project's own names: the project, its study area,
   its client and team, internal paths. The project may use them freely in its own
   repos; they are asked about only when they would reach another repo -- a shared
   package or fork edited from this project, or a gh issue, PR or release for
   another repository -- or a folder the guard cannot work out. Ask the user for
   both lists; never guess them.
9. **`ownRepos`** -- the repos that belong to this project besides its own: a
   package or module made for it, often named after it. Give `owner/name` for each,
   and list the upstream of a fork too when it also belongs to the project. A bare
   name (`"this-project-utils"`) matches that name under any owner, the upstream
   of a fork included, so use one only when every repo of that name belongs to the
   project. Entries are compared without regard to case with each URL the repo's
   `origin` pushes to (its folder name when it has no `origin`), and for a gh
   command with the repository it acts on. Leave out packages and modules other projects share. A
   session opened in a module or package inside the project's folder reads the
   project's policy: the project's repo counts as its own there, and the module
   only when it is listed here. The project's repo counts by every URL its
   `origin` pushes to (or the one it fetches from, when it has no push URL), so a
   mirror it pushes to needs no entry; a repo it only fetches from, with pushes
   going to a fork, does not count. Ask the user; never guess.

Each entry in the three name lists is an extended regular expression, matched as a
whole word and without regard to case. An entry may contain spaces
(`"Example Valley"`). The guard reads only what a command publishes: a message, the
name of a tag it makes, a commit's `--trailer` and `--author` (and an author set by
`git -c user.name=` or `GIT_AUTHOR_NAME=`), this machine's name where a message
says `$(hostname)`, `$(uname -n)`, `$(uname -a)` or `$HOSTNAME` (the short name
for `$(hostname -s)` and `${HOSTNAME%%.*}`), and the text of a `--body-file`, `-F`,
`$(cat <file>...)` (or `head`, `tail`, also after `cd <dir> &&`), gist file or
release asset it is read from, or of the `<` file or pipe that feeds a message read
from stdin; the fields of a `gh api` call that writes; the path of each file a
commit adds or renames, and the name of each file a gist or release publishes; and
the text a commit records, as each file stands when the command starts. Other paths
on the command line -- a `cd` or `-C` folder, a pathspec, the folders of an asset --
are not published, so a project folder named after the project does not trigger
it. A commit in a folder the guard cannot work out asks whatever its message, with
any of the three lists set.

## Verifying it works

```sh
jq empty .claude/r-project-policy.json          # valid JSON
```

Then start a new session: the `SessionStart` hook prints the policy it loaded, the
node's role, and any long-running processes already on the host. If a guard fires
when it should not, the fix is almost always a policy value, not a code change --
report which key and why.

## Do not commit machine-specific values by mistake

`controllerHosts` and `hostPatterns` name real machines, and `forbiddenTerms` names
other projects and clients. If the repo's convention is that
infrastructure identity stays out of version control (`_hosts.R` gitignored, and
comments referring to roles rather than machines), put this file in
`.claude/settings.local.json` territory instead: add
`.claude/r-project-policy.json` to `.gitignore` and keep a
`.claude/r-project-policy.json.example` tracked alongside it.
