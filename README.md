# ai_workflows

A Claude Code plugin marketplace for R-based research software and LANDIS-II
development: **skills**, **subagents** and **hooks** that carry the conventions and
guardrails of a set of production research projects -- simulation pipelines,
geospatial analyses, R packages and LANDIS-II extensions.

The content is distilled from those projects' git histories and session transcripts.
Everything here is general-purpose: the lessons are kept, the projects they came from
are not named.

## Get started

You need Claude Code, plus `bash`, `git` and `jq` on the `PATH`. The guard hooks are
bash scripts, and without `jq` they allow everything (the session-start report warns
when it is missing). They are tested on Ubuntu and macOS; on Windows, run Claude Code
inside WSL2. Details: [docs/installation.md](docs/installation.md#requirements).

1. Add this marketplace and the posit-dev one, from inside Claude Code. The second is
   needed because `r-package-dev` builds on the `r-lib` skills from
   [posit-dev/skills](https://github.com/posit-dev/skills), and Claude Code never adds
   a marketplace on its own. Every bundle includes `r-package-dev`; if you install
   neither a bundle nor `r-package-dev` (only `landis-ii-dev`, say), skip the second
   line:

   ```sh
   /plugin marketplace add FOR-CAST/ai_workflows
   /plugin marketplace add posit-dev/skills
   ```

2. Install a bundle for the kind of project you work on, or single plugins (see
   [What is here](#what-is-here)):

   ```sh
   /plugin install r-bundle-targets@ai-workflows
   ```

3. Start a new session to load them (`/reload-plugins` loads them into an open one).
   The new session's start-up report shows the host, the project policy it loaded,
   and any long runs already going.

To give everyone on a project the same setup, commit the marketplaces and plugins in
the project's `.claude/settings.json`:

```json
{
  "extraKnownMarketplaces": {
    "ai-workflows": { "source": { "source": "github", "repo": "FOR-CAST/ai_workflows" } },
    "posit-dev-skills": { "source": { "source": "github", "repo": "posit-dev/skills" } }
  },
  "enabledPlugins": {
    "r-bundle-targets@ai-workflows": true
  }
}
```

A collaborator who trusts the folder gets both marketplaces registered; Claude Code
then reports any enabled plugin that is not yet installed, with the command to install
it. [docs/installation.md](docs/installation.md) recommends a set for each kind of
project, and covers a LANDIS-II clone that uses no R.

### Updating

Auto-update is off for third-party marketplaces. To pick up a new release:

```sh
/plugin marketplace update ai-workflows
/reload-plugins
```

A plugin updates only when its version changes; each release is tagged
`<plugin>--v<version>`.

## What is here

Bundles enable a whole project's set with one entry:

| Bundle | For | Pulls in |
| --- | --- | --- |
| **r-bundle-research** | any R research project | r-project-core, r-geospatial, r-reporting, r-code-review, r-package-dev |
| **r-bundle-targets** | `{targets}` pipelines | r-bundle-research and r-targets |
| **r-bundle-spades** | SpaDES projects | r-bundle-research and r-spades |
| **r-bundle-landis** | R projects that drive LANDIS-II | r-bundle-research, r-landis-ii and landis-ii-dev |

A project that uses more than one framework enables each bundle; the shared plugins
load once.

The plugins for R projects:

| Plugin | For | Contents |
| --- | --- | --- |
| **r-code-review** | software review | four read-only review subagents; a change review that runs `/code-review` and an intent review on every finished change; the verification method |
| **r-geospatial** | GIS / spatial analysis | terra and sf across process boundaries, geometry hygiene, large-raster strategies |
| **r-package-dev** | R package development | the development -> CI -> main -> project-install workflow, plus only the deltas over the `r-lib` skills: per-package overrides, dependency declaration, roxygen/NAMESPACE drift hook |
| **r-project-core** | every R research project | root-cause fixes, R style, ASCII-only, citation integrity, config layout, tests and CI for non-package projects, long runs on shared machines, commit discipline, design logs, project policy -- plus guard hooks and a session-start report |
| **r-reporting** | reports, provenance | writing for a stated audience (always asks who), summary-first structure, plain language; Quarto path traps, deriving numbers from the pipeline, manifests and receipts |
| **r-spades** | SpaDES module development | the module metadata contract, `.inputObjects` timing, caching lessons |
| **r-targets** | `{targets}` pipelines | static validator and targets additions to tests and CI, silent staleness (skill and review agent), project structure, debugging, spatial objects in the store, cluster runs |

The plugins for LANDIS-II:

| Plugin | For | Contents |
| --- | --- | --- |
| **landis-ii-dev** | LANDIS-II extension and library development (C#/.NET); needs no R | defect analysis, upstream issue and pull-request drafting, tests and CI before a fix, .NET build conventions, review of each finished change and pull request against the user guide and upstream history, project policy -- plus guard hooks and a portability scan |
| **r-landis-ii** | LANDIS-II integration from R | input preflight validation, output-reading rules |

Skills load on demand, so they cost nothing until they are relevant. Several are
scoped with `paths:` so they activate only when you are working on matching files.

The general plugins carry no framework-specific advice. Anything that applies only to
`{targets}`, SpaDES or LANDIS-II lives in that framework's plugin, including where two
meet (a SpaDES simulation run as a target is in `r-spades`).

## Configure per project

The guard hooks ship the *mechanism*; each repo declares its own *policy* in
`.claude/r-project-policy.json`. The projects these came from disagree about
`air format`, R version pinning and package installation, so each repo states its own
choice rather than the hooks hardcoding one.

```json
{
  "rBinary": "Rscript-4.6.1",
  "packageInstall": "renv",
  "publishRequiresApproval": true,
  "controllerHosts": ["<control-node>"],
  "hostPatterns": ["<control-node>", "<compute-node>"]
}
```

Run `/r-project-core:project-policy` to write one; it asks for the values. The file
names real machines, so keep it out of git and track a `.example` copy beside it.
Without a policy file, only the guards that need no settings stay active. A LANDIS-II
clone uses `.claude/landis-ii-policy.json` instead, written by
`/landis-ii-dev:project-policy`; see
[docs/installation.md](docs/installation.md#a-landis-ii-clone).

## Documentation

- [**cheatsheet**](cheatsheet/ai-workflows-cheatsheet.pdf) -- the whole marketplace
  on three printed pages: what each plugin is for, which to enable, when each
  skill fires, what every hook blocks and what to do instead. Page 3, LANDIS-II
  development, stands alone. It is a PDF, so the pages below remain the
  accessible text equivalent
- [docs/installation.md](docs/installation.md) -- requirements, what to enable where,
  and every policy key
- [docs/hooks.md](docs/hooks.md) -- every hook, what it prevents, how to disable it
- [docs/third-party.md](docs/third-party.md) -- third-party skills and plugins by workflow stage, and which to avoid
- [docs/traps.md](docs/traps.md) -- the failure catalogue the tooling was built from
- [docs/maintaining.md](docs/maintaining.md) -- for contributors: checks, CI, testing a
  change locally, and releasing a plugin version

## Design notes

- **Skills over CLAUDE.md.** A bloated `CLAUDE.md` gets ignored; skills load only
  when relevant. Keep project `CLAUDE.md` files short and let these carry the depth.
- **Hooks over instructions** for anything that must happen every time. An
  instruction is advisory; a hook is deterministic.
- **Deny with a way forward.** Every blocking hook names the safe alternative, so a
  block redirects rather than stalls.
- **No duplication of `r-lib`.** The `r-lib` skills cover R package development and
  dataviz well; `r-package-dev` carries only what those skills cannot know.

## Contributing and licence

Before changing a plugin, read [docs/maintaining.md](docs/maintaining.md): a hook
change starts with a failing test, a plugin change needs a version bump, and the
README, docs and cheatsheet are updated in the same pull request
([CLAUDE.md](CLAUDE.md)).

MIT licensed; see [LICENSE](LICENSE).
