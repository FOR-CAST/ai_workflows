# Installation

## Requirements

The hooks are bash scripts. They need `bash`, `git` and `jq` on the `PATH`; without
`jq` every r-project-core guard allows everything, and the session report says so.
With git before 2.38 the guards can take a folder that a clone wrote as a git
directory for a repository, and run its filters before you see a command.
They are tested on Ubuntu 24.04 and 26.04 and on macOS. On Windows, run Claude Code
inside WSL2; native Windows is not supported. The `landis-ii-dev` scripts are
written to run under the bash of Git for Windows (Git Bash) but have not been tested
there. The portability scan needs only bash and git. The guards need `jq` on the
`PATH`, for example after `winget install jqlang.jq`; without it they allow
everything, and the session report prints a warning.
Checks that list processes or read the host name (`pgrep`, `ps -o`, `/proc`,
`hostname -s`) do nothing there.

## Add the marketplace

From inside Claude Code:

```sh
/plugin marketplace add FOR-CAST/ai_workflows
/plugin marketplace update ai-workflows      # refresh later
```

To try an unreleased change from a local clone instead, see
[maintaining.md](maintaining.md#test-a-change-in-a-session).

Add the r-lib marketplace too:

```sh
/plugin marketplace add posit-dev/skills
```

`r-package-dev` **depends** on `r-lib@posit-dev-skills`, because its skills are
deltas on top of those and say so. Nothing auto-adds another marketplace: install
`r-package-dev` (or any bundle containing it) without this and it reports r-lib as
not installed, and every bundle above it inherits the error. Once the marketplace
is known, r-lib installs itself as a dependency.

Third-party marketplaces, this one included, have auto-update **off** by default.
Run `/plugin marketplace update ai-workflows`, then `/reload-plugins`, to pick up
changes. A plugin updates only when its `version` in `plugin.json` changes; CI
refuses a change to a plugin's files without that bump.

## What to enable, by project type

### Bundles, for a whole project

A bundle is a plugin that is only a name and a list of dependencies. Enabling one
enables everything under it, transitively, so a project declares a single entry
instead of listing each plugin.

| Bundle | Pulls in |
| --- | --- |
| `r-bundle-research` | `r-project-core`, `r-geospatial`, `r-reporting`, `r-code-review`, `r-package-dev` (and r-lib through it) |
| `r-bundle-targets` | `r-bundle-research` plus `r-targets` |
| `r-bundle-spades` | `r-bundle-research` plus `r-spades` |
| `r-bundle-landis` | `r-bundle-research` plus `r-landis-ii` and `landis-ii-dev` |

`r-bundle-research` carries no framework. Add the bundle for each framework the
project actually uses: a SpaDES project run from a `{targets}` pipeline enables
`r-bundle-spades` *and* `r-bundle-targets`, and a project that also drives LANDIS-II
adds `r-bundle-landis`. The shared plugins resolve once. Together they cost roughly 5.5k tokens
of always-on context.

### Individual plugins, for a narrower set

Enable `r-project-core` everywhere. Add the domain plugins the project actually
uses -- every enabled plugin costs context on every turn (`claude plugin details
<name>` prints the figure).

| Project type | Enable |
| --- | --- |
| R package | `r-project-core`, `r-package-dev`, `r-code-review` |
| `{targets}` pipeline | `r-project-core`, `r-targets`, `r-code-review` |
| Spatial / GIS analysis | `r-project-core`, `r-geospatial` |
| SpaDES simulation project | `r-project-core`, `r-spades`, `r-geospatial` |
| LANDIS-II driven project | `r-project-core`, `r-landis-ii`, `landis-ii-dev`, `r-geospatial` |
| LANDIS-II extension or library (C#) | `landis-ii-dev` |
| Anything run as a `{targets}` pipeline | add `r-targets` |
| Anything producing reports | add `r-reporting` |

## Per-project settings

Add to the project's `.claude/settings.json` so collaborators get the same setup:

```json
{
  "extraKnownMarketplaces": {
    "ai-workflows": {
      "source": { "source": "github", "repo": "FOR-CAST/ai_workflows" }
    },
    "posit-dev-skills": {
      "source": { "source": "github", "repo": "posit-dev/skills" }
    }
  },
  "enabledPlugins": {
    "r-bundle-spades@ai-workflows": true,
    "r-bundle-targets@ai-workflows": true
  }
}
```

Declare the posit marketplace even though nothing here enables a plugin from it:
it is what lets the r-lib dependency resolve when someone installs.

A plugin from an external source is not installed automatically for a collaborator
by enabling it here -- Claude Code reports it as not installed and shows the
`claude plugin install` command to run. The marketplaces above are registered when
they trust the folder in a session; the `claude plugin` CLI on its own does not
read project settings, so run the install from inside a session in the project.

### A LANDIS-II clone

For someone who develops a LANDIS-II extension or library and uses no R. Enable
`landis-ii-dev` in this clone only, and turn the R plugins off in case they are
installed for your user.

1. Add the marketplace, once, from inside Claude Code:

   ```sh
   /plugin marketplace add FOR-CAST/ai_workflows
   ```

2. Install the plugin, from inside Claude Code:

   ```sh
   /plugin install landis-ii-dev@ai-workflows
   ```

3. Create `.claude/settings.local.json` in the clone. Claude Code reads this file
   only on your machine and nothing here is committed:

   ```json
   {
     "enabledPlugins": {
       "landis-ii-dev@ai-workflows": true,
       "r-bundle-landis@ai-workflows": false,
       "r-bundle-research@ai-workflows": false,
       "r-bundle-spades@ai-workflows": false,
       "r-bundle-targets@ai-workflows": false,
       "r-code-review@ai-workflows": false,
       "r-geospatial@ai-workflows": false,
       "r-landis-ii@ai-workflows": false,
       "r-package-dev@ai-workflows": false,
       "r-project-core@ai-workflows": false,
       "r-reporting@ai-workflows": false,
       "r-spades@ai-workflows": false,
       "r-targets@ai-workflows": false
     }
   }
   ```

4. Keep the settings file and the policy file out of the fork's commits. Add both to
   `.git/info/exclude`, which git reads but never commits. The path is the same under
   Git for Windows.

   In Git Bash, WSL or a Unix shell:

   ```sh
   printf '%s\n' '.claude/settings.local.json' '.claude/landis-ii-policy.json' >> "$(git rev-parse --git-path info/exclude)"
   ```

   In PowerShell:

   ```powershell
   Add-Content (git rev-parse --git-path info/exclude) '.claude/settings.local.json','.claude/landis-ii-policy.json'
   ```

   `git rev-parse --git-path info/exclude` gives the right file when `.git` is a
   file (a worktree or submodule). Check that the lines are not already there.

5. Start Claude Code in the clone and run `/landis-ii-dev:project-policy`. It asks
   for the values it writes to `.claude/landis-ii-policy.json`. The hooks need
   `bash`, `git` and `jq`; see Requirements above for Windows.

In a repo that tracks a `*.csproj` mentioning `Landis.`, the `SessionStart` hook then
prints the development rules and the repo's portability findings. Elsewhere it prints
nothing. A project that also runs LANDIS-II from R enables `r-bundle-landis`
instead, which includes `landis-ii-dev`.

## The project policy file

Create `.claude/r-project-policy.json` in each R repo (a LANDIS-II clone uses
`.claude/landis-ii-policy.json`, above; the keys are the same, and when a directory
holds both files the r-project one is read):

```sh
# in Claude Code
/r-project-core:project-policy
```

The hooks read the first policy file in the repo root or a folder above it; a
linked worktree with none of its own reads what its main checkout reads first (for
a submodule, the checkout inside its superproject; for a submodule of a linked
worktree, what that worktree reads). A separate clone is not a
worktree: copy the policy file into it, unless a file in a folder above the clone
covers it. Outside the repo -- the main
checkout's file, or one above it or above the repo root -- a file, link or
`.claude` folder you do not own is skipped, and the
session start lists it, since in a shared folder such as `/tmp` or `/var/tmp` anyone
could have written it. In a clone another user owns, git finds no repo until you
run `git config --global --add safe.directory <path>`; until then the hooks take the
folder the session opened in as the repo root.

| Key | Effect |
| --- | --- |
| `rBinary` | non-blocking note when a bare `Rscript`/`R` is called |
| `packageInstall: "renv"` | denies `install.packages`, `devtools::install*`, `remotes::install_*`, `BiocManager::install`, `pak::pak`/`pkg_install`/`local_install`, `Require::Install`, `setupProject()`, and a bare `renv::snapshot()` (`pak::local_install_dev_deps()` in a vanilla session stays allowed) |
| `noAirFormat: true` | denies `air format` in this repo |
| `publishRequiresApproval: true` | forces a permission prompt (even in auto mode) for `git push` (also after git's global options, as in `git -C <dir> push`, after a backslash line break, in a heredoc, and in a `bash -c` (`--rcfile <file>` too), `ssh`, `watch` (`--interval 5` too), `flock -c` or `--command`, `git submodule foreach` or R `system(`/`shell(` script; a message that names a push asks too); `gh` writes (also after `-R` or `--repo`, as `/usr/bin/gh`, or as a quoted `"gh"` where a command starts, also after a prefix or `NAME=value`) (`pr`/`issue` create, merge, comment, review, edit, ready, close; release, repo, gist, label, secret and variable changes; `workflow run`); `gh api` with a write method **or with `-f`/`-F`/`--input` and no method**, which gh sends as a POST; `gh extension install`; and MCP tools whose names say they write or run code |
| `controllerHosts` | denies heavy compute on those hosts unless dispatched over `ssh` |
| `hostPatterns` | asks before a machine name (a whole word) reaches a commit message, a PR or issue body, release notes, the staged diff, or a tracked file (`AI_WORKFLOWS_HOST_PATTERNS` overrides it for one session). With any of the three name lists set, a commit in a folder the guard cannot work out asks, since what it would record cannot be read |
| `forbiddenTerms` | asks before another project's or client's name reaches anything this project publishes, as `hostPatterns` does for machines |
| `privateTerms` | asks before this project's own names (project, study area, client, team, internal paths) reach a repo that is not its own: an edit or commit in a shared package or a fork, a gh issue, PR or release elsewhere, or a folder the guard cannot work out. Silent in its repo (the one holding the policy file, which a session in a module or package inside the project reads too, by any URL its `origin` pushes to, or the one it fetches from when it has no push URL) every worktree of it and every clone that pushes to it |
| `ownRepos` | the project's own packages and modules, as `owner/name` (list a fork's upstream too when it also belongs to the project), or a bare name for that name under any owner, matched by the URLs a repo's `origin` pushes to; `privateTerms` stay silent there as well |
| `longRunPatterns` | what the live-run interlock and session report watch for (`AI_WORKFLOWS_LONGRUN_PATTERNS` overrides it for one session) |
| `heavyCommands` | overrides what counts as heavy for `controllerHosts`; each pattern matches anywhere in the command, as written |
| `asciiExtensions` | which file types the ASCII guard covers (`AI_WORKFLOWS_ASCII_EXT` overrides it for one session) |

**If the repo keeps infrastructure identity out of version control**, gitignore
this file and commit a `.example` beside it -- `controllerHosts` and `hostPatterns`
name real machines, and `forbiddenTerms` names other projects and clients.

## Verify

Start a session in the project. The `SessionStart` hook prints the host, its role,
the policy it loaded, any long-running processes already on the machine, and any
pre-existing uncommitted changes. If it prints nothing about policy, the file was
not found -- check the path and that the repo root resolves as you expect
(`git rev-parse --show-toplevel`).

## A note on symlinked repos

Several repos here are reachable under more than one path. The hooks resolve repo
identity through `git rev-parse --show-toplevel` piped through `readlink -f`, so a
policy lookup gives the same answer either way. If you write your own hooks,
do the same -- matching on the raw working directory will disagree with itself.
