---
name: tests-and-ci-first
description: Use when about to change code in a LANDIS-II extension or library, for a fix or a feature, and the repo has no tests that cover the change, or no CI.
when_to_use: A fix is ready on a branch and the next step is a PR; "send a PR"; "just send the one-liner"; "it's only one line"; "CI and tests can come later"; adding tests or CI to an extension or library; a repo with no .github/workflows, or examples without expected outputs; a repo that builds only on its author's machine; a defect-analysis hand-back whose next step is tests-and-ci-first.
---

# Tests and CI before a fix to a LANDIS-II repo

A maintainer can merge a fix safely when a case shows the behaviour before and
after it, and CI shows the build and every other case unchanged on Linux and
on Windows. Most LANDIS-II developers run the installed console on Windows, so
every case runs there. In a repo with no tests or no CI, the fix therefore goes
up as one declared series: CI, baseline cases, then the fix as two commits.
The whole series can be drafted the same day, and the fix PR does not wait for
CI.

## What to hand back

The hand-back opens with these lines, in this order.

- If the search found an open or merged fix for the defect: the "Searches"
  block, then
  `Series: none: LANDIS-II-Foundation/<repo>#N already fixes it; tested on <build>`,
  then "Not run here". That hand-back is finished. A build or test that could
  not run here reads "tested on: not run here", and "Not run here" says how
  the contributor builds and tests it.
- Otherwise: a hand-back without a "Searches" block with an "issues", a "PRs"
  and an "organisation" line, a "Series" block, a "Testing folder" line, a
  "Fix commits" line, both "Run on Windows" lines and all four "Files written"
  lines is not finished.

```
Searches:        (each line is the command in full, exactly as it ran, and what
                 it returned; a search that was refused or not run says
                 "not run: <why>" and is never shown as run)
  issues:        gh issue list --repo LANDIS-II-Foundation/<repo> --state all --search "<words>"
                 -> <n> results: <#N, state, title for each>
  PRs:           gh pr list --repo LANDIS-II-Foundation/<repo> --state all --search "<words>"
                 -> <n> results: <...>
  organisation:  gh search prs --owner LANDIS-II-Foundation "<words>"
                 -> <n> results: <Owner/Repo#N, state, title for each that
                 bears on the defect>
                 gh search issues --owner LANDIS-II-Foundation "<words>"
                 -> <...>
Series:          <repo>, one series; merge order <...>
                 (or "none: LANDIS-II-Foundation/<repo>#N already fixes it;
                 tested on <build>", when the search found that fix)
  0. Build PR:   <only if the repo misses the minimum standard (a)>
  1. CI PR:      <branch>: <the workflow, dependabot.yml, the scan>; changes nothing else
  2. Cases PR:   <branch>: <case runner and cases from the shipped examples>;
                 expected outputs from the default branch's build
  3. Fix PR:     <branch>: merge after 2; no CI files; mergeable without 1
Testing folder:  <the folder the cases go in, and why: the repo's own testing
                 folder, or testing/ because it has none>
Fix commits:     1. <case that records today's behaviour>: expected <...>
                 2. <the fix, and the expectation it changes>: expected <...>
Run on Windows:  build:  <how the build under test goes under the installed console>
                 case:   <the command that runs the case with the installed console>
Files written:   case:      <the case's README.md and each input, with its path in the repo>
                 commits:   <the two fix commit messages>
                 PRs:       <a title and body for each PR in the series>
                 commands:  <the git commands that make the branches and commits>
Not in the fix:  <what the fix PR does not change>
Not run here:    <each case or build not run, and how the contributor runs it>
```

Write these files to the folder for drafts or scratch files, which posts
nothing.

## Search upstream first

Before any code, search upstream for the defect (`landis-ii-dev:upstream-pr`,
"Search upstream first"): the repo's issues and PRs, open and closed, and the
organisation, for the same symptom in the libraries the extension uses and in
other extensions. Use two or three phrasings (the symptom, the file, the
setting), each as its own command. On the "Searches" lines, write each command
out in full, exactly as it ran, with what it returned, also when only its words
differ from the line before. A search that was refused says "not run: <why>".

```
gh issue list --repo LANDIS-II-Foundation/<repo> --state all --search "<words>"
gh pr list --repo LANDIS-II-Foundation/<repo> --state all --search "<words>"
gh search prs --owner LANDIS-II-Foundation "<words>"
gh search issues --owner LANDIS-II-Foundation "<words>"
```

If the search finds an open or merged fix for the defect, build and test it,
or review it, instead of writing a second. The "Series" line names it, and no
series is drafted.

An open PR that already adds CI or an installer workflow is the start of the
CI PR: build on it, and say so.

## 0. The minimum standard

Bring the repo up to it before, or alongside, the first fix sent there.

**(a) A portable build.** The repo builds from a clean checkout on Windows and
Linux with no edits:

- HintPaths relative to a lib folder inside the repo: no drive letters,
  install folders or user paths;
- no OutputPath or PostBuild/xcopy target that writes into an install folder
  or a machine path;
- no committed DLLs in project folders;
- `NuGet.Config` lists the feeds the restore needs;
- paths in code are built with `Path.Combine`, never `"\\"`;
- file names in code match the files exactly in case;
- shell scripts use LF.

The support-library download script (`support_libs_download.ps1` or the repo's
equivalent):

- fetches every DLL a HintPath names, including third-party libraries such as
  MathNet;
- writes them into the lib folder the HintPaths point to, which is gitignored;
- retries a failed download, then exits non-zero and names the file.
  LANDIS-II-Foundation/Extension-Forest-Product-Sector#22 fixed a script that
  caught every error and exited 0;
- runs under `pwsh` on Linux as well as under Windows PowerShell;
- prints what it fetched and where from.

**(b) CI,** as in step 2.

**(c) Scenario cases** cover the shipped examples and every fixed defect, and
can be run with the installed console.

**(d) Versions and docs agree:**

- the version fields (`.csproj`, the deploy `.txt`, `.iss`, the guide's title);
- the example inputs parse with the current parser;
- the installer bundles every DLL the build needs that the core does not ship.

The image builds in LANDIS-II-Foundation/Tool-Docker-Apptainer patch
HintPaths and OutputPaths. They do the same for hand-kept project files, and
they drop shadowing DLLs. Those patches stay as a safeguard, but a repo that
needs them is below the standard. The image also sets
`GenerateRuntimeConfigurationFiles` and `AppendTargetFrameworkToOutputPath`
itself; a repo does not need to set them.

## 1. The build

If the repo misses (a), fix that at the source, in its own PR. Never work
around it with local edits.

## 2. No CI: a CI PR that changes nothing else

The workflow and Dependabot are in
[references/ci-reference.md](references/ci-reference.md), the scan in
[references/portability-scan.md](references/portability-scan.md). The CI:

- builds on Linux;
- runs the shipped examples and test cases in the LANDIS-II image (`:latest`,
  digest logged) and diffs the outputs;
- runs a comma-decimal locale check. ci-reference.md has the step, switched
  off: in the v8 release image under a de_DE locale, the core stopped on the
  species file before any extension ran (observed 2026-12-05);
- uploads test outputs as artifacts;
- builds the Windows installer for every PR (path-filtered), installs it on
  the Windows runner and runs the same cases with it, as
  LANDIS-II-Foundation/Extension-Forest-Product-Sector#23 does. A Linux-only
  pass is not enough;
- uploads each PR's installer as a downloadable artifact, named with the PR
  number and the short SHA, so maintainers can test without building and can
  tell installers apart;
- offers a by-hand run that merges a list of the repo's open PRs (for example
  `101 102`) and builds one installer from them. Changes are slow to be
  accepted, and maintainers often test several at once;
- uses current action major versions, with Dependabot for actions;
- runs the repo's own download script, then checks that every HintPath target
  exists;
- runs a portability step for items (a) and (d), from a script inside the repo.
  A finding the PR introduces fails the step. A finding already on the default
  branch shows as a warning, so the CI PR can be merged before the build-fix
  PR lands.

A first-time contributor's workflows wait for approval upstream, so link the
runs on the contributor's own copy of the repo.

## 3. No tests: scenario cases built from the shipped examples

If the repo has a testing folder (such as `testing/`, `testings/` or
`tests/`), the cases go in `<that folder>/cases/<name>/`; otherwise in
`testing/cases/<name>/`. Paths in the references write it as
`<testing folder>`. Each case is a folder:

```
<name>/
  README.md      what the case shows; its expected result; the command that runs it
  scenario.txt   the scenario the console runs
  <inputs>       plain text, like hand-written inputs; maps as ESRI ASCII grids (.asc)
  expected/      the outputs the check compares; exit-code.txt for a run that stops
```

- **The build under test goes under the console first.** `landis-ii-8.cmd`
  runs the installed extension, not the branch. Either install the PR's
  installer (the CI run's artifact), or keep a copy of the extension's DLL in
  `C:\Program Files\LANDIS-II-v8\extensions`, copy the built DLL over it
  (from an administrator prompt), and put the kept copy back afterwards.
- **On Windows, with the installed console:** in a copy of the case folder,
  `landis-ii-8.cmd scenario.txt`, then compare the outputs with `expected/`.
  `run-cases.ps1` from [references/cases.md](references/cases.md) does this
  for every case, under the Windows PowerShell every Windows has. CI runs the
  same cases on Linux and Windows; the developer needs neither Docker nor
  Linux.
- **A check needs nothing beyond the console and a byte comparison** of
  outputs with expected outputs (line endings aside), where possible. A check
  that has to compute something is written in a language the maintainers read:
  the repo's own, or the one the maintainer asks for. No LANDIS-II developer
  should need a tool they do not already use.
- **Baseline outputs come from the unchanged code:** the default branch's
  build, put under the console the same way, not the installed release. If
  the maintainer has test files, CI runs them too.

## 4. The fix, as two commits

1. The first commit adds a case that records today's behaviour. For a run that
   stops, `expected/exit-code.txt` holds `1` and the README quotes the error
   line.
2. The second applies the fix and updates the expectation (`0`, and the
   outputs the run now writes, with the fixed build under the console), so
   the change shows as a diff.

Every other case stays byte-identical. The PR states what it does not change.
A fix already committed on one branch is rebuilt this way: a new branch from
the default branch, the case commit, then the fix commit on top.

## 5. Fix a broken test

Never work around it.

## 6. A change to science behaviour

Run it on a real landscape as well. That run is not committed; its summary
goes in the PR.

## 7. Same seed, same outputs

Two runs with the same seed must match, apart from timestamps.

Where tests and CI already exist, add a case to them and follow their layout.

## Drafting

- Draft it for the contributor to review and post; do not post it yourself.
  Do not offer to post it either: the contributor posts. Pushing a branch is
  posting.
- A draft names no fork and no organisation other than LANDIS-II-Foundation,
  even when a PR it read links one.
- End every drafted issue, PR and comment with exactly this line, with nothing
  before it:
  `Generated with [Claude Code](https://claude.com/claude-code)`

| Thought | Reality |
| --- | --- |
| "The maintainer said send a PR, so send the one-liner" | A PR with its case is still that PR. The series is drafted today, and the fix PR merges without waiting for the CI PR. |
| "One line needs no test" | The test commit is what shows the maintainer the change: the case's expectation moves from the error to a completed run. |
| "CI can go in the same PR" | Then the fix waits for the CI review. CI is its own PR, which changes nothing else. |
| "I'll show the case running in Docker" | The developer runs the installed console on Windows. The case runs with `landis-ii-8.cmd`; Linux is CI's job. |
