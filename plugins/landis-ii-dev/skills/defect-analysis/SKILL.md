---
name: defect-analysis
description: Use when a LANDIS-II output looks wrong, or an extension or library behaves unlike its user guide, wherever the run happened (the installed console, a container, or a run driven by a script or another tool), and before filing an issue, writing a fix or working around it.
when_to_use: Cohorts survive a disturbance that should kill them, or die when they should not; an output map, log or table looks wrong; "the extension doesn't do what the guide says"; "is this a bug in the extension?"; "the code looks conclusive"; "file an issue on this"; "I'll work around it in my scripts for now"; calibration results that make no sense.
---

# Analyse a LANDIS-II defect

A maintainer can act on a defect report when it shows three things: that the
newest code still has the defect, what the user guide says should happen, and a
small run whose right answer was known before it ran. Reading the code gives none
of the three. Do the steps below in order, before any issue, fix or workaround.

## What to hand back

Every line, in this order, filled from your own work. When an issue already
has a reprex, the reprex lines plan the run on the contributor's build, starting
from the issue's inputs. A line that could not be filled says why.

```
Build run:         <installer and DLL versions, or image@sha256:<digest>; or "unknown", and how to find it>
Default branch:    <remote>/<branch> at <sha> (fetched, or "fetch failed; as last fetched")
Issues and PRs:    <#N, state, title> for each match; the searches run
Guide:             <guide file>, section <n>: "<verbatim quote>" (read in the guide, or who supplied it)
History:           <commit that made the behaviour, and its message>
Root cause:        <link pinned to a commit>; read: <claims>; run: <claims, and on which build>
Reprex:            <folder the files were written to>; <cells, years, seed, species and cohorts>
  test case:       <what triggers the defect>; expected: <value>
  positive control: <the one-line change>; expected: <value>
  negative control: <the one-line change>; expected: <value>
  run on:          <the contributor's build>; <default branch at sha>; <fix PR head, if any>
  output:          <verbatim, or "not run">
Consequence:       <what changes>; not affected: <who>
Next step:         <a comment on #N, upstream-issue, or tests-and-ci-first>
```

## 1. Check first

- **The build that showed it.** Write down what the contributor ran: the
  installer version and the versions of the extension and library DLLs, or the
  LANDIS-II image and its digest. An installed release, or the build pinned in an
  image, is not the default branch. A version number in a `.csproj` does not say
  which commit a DLL was built from.
- **The newest default branch.** Read the code at the head of the default branch
  of the LANDIS-II-Foundation repo (`git fetch`, then `git log -1
  <remote>/<default>`), not a local branch, a fork or the release's source. If
  the fetch fails, say so and read `<remote>/<default>` as last fetched. Note
  its SHA: step 4 builds it from source.
- **Open and closed issues and PRs.** Search both, in every state, with two or
  three phrasings (the symptom, the function, the parameter), and read each match
  and its comments:

  ```
  gh issue list --repo LANDIS-II-Foundation/<repo> --state all --search "<words>"
  gh pr list --repo LANDIS-II-Foundation/<repo> --state all --search "<words>"
  ```

  LANDIS-II-Foundation/Extension-Social-Climate-Fire#178 was closed 14 hours
  after it was filed, resolved by PR #177, which was already open.
  - An issue exists: still do steps 2 to 5. The evidence goes on it as a
    comment, not in a new issue.
  - A PR exists: run the reprex in step 4 on that PR's head as well, instead of
    writing a new fix.

## 2. Find the intent

- **The user guide**, usually under `docs/` in the repo, for the version that
  was run. Name its version and section, and quote verbatim the sentences that
  say what should happen. The code shows what happens; the guide says what was
  meant. Guides are PDF or .docx files, which a text search cannot read: open
  the PDF and read the section. If it cannot be opened here (a long PDF needs a
  PDF renderer), ask the contributor for the section's text, and say where the
  quote came from.
  LANDIS-II-Foundation/Extension-Base-Wind#18 quotes the v4.1 guide, sections
  1.6 and 3.2, before it shows any code.
- **The papers the guide cites**, where the guide leaves the question open. Cite
  one only where it adds to the guide, and only with details you have checked.
- **History.** `git log -S'<identifier>' -- <file>`, `git log -L<a>,<b>:<file>`
  and `git blame -L<a>,<b> <file>` find the commit that made the behaviour, and
  its message. A port or refactor that changed it by accident points to a defect;
  a commit that chose it on purpose makes it a question for the maintainer.

## 3. The root cause

- Give it as `file:line`, with a link pinned to a commit:
  `https://github.com/LANDIS-II-Foundation/<repo>/blob/<sha>/<path>#L<a>-L<b>`.
  A link to a branch shows other code once the branch moves.
- Say which claims were read in the code and which were run, and name the build
  for each run. Until step 4 runs, every claim is read.
  LANDIS-II-Foundation/Library-Harvest-Mgmt#34 marks one condition "read from
  the code, not tested separately".

## 4. The reprex

Write it as files before reporting: a folder per case, and a README that gives,
for each case, the one-line change, the expected value and the command that runs
it. When an issue already has a reprex, copy its inputs and cases into the files;
the run on the contributor's build is the new evidence.

- **A minimal synthetic scenario** whose right answer is written down before it
  runs: a few cells, one year, a fixed seed, and cohorts chosen so the expected
  output is plain (for example, every cohort on the site dies).
- **Cases that differ by one line**, shown as a `diff`, with controls:
  - a positive control, where the expected effect must appear, so a null result
    in the test case cannot come from a broken scenario;
  - a negative control, where nothing should change.

  LANDIS-II-Foundation/Extension-ForCS-Succession#10: 6 x 6 cells, one year,
  seed 4357, a reference case and four variants, one of them a positive control.
- **A build the maintainer can name and repeat:** the installer version and the
  extension and library DLL versions, or the LANDIS-II image pinned by digest
  (`<image>@sha256:<digest>`). Run it again on the default branch built from
  source at the SHA from step 1.
- **Verbatim output:** the log lines or table rows that show the result,
  unedited, next to the expected values.
- **Plain text inputs** that a developer on Windows can open, edit and run with
  the installed console. A script that generated them is extra, never required.
- **If LANDIS-II cannot run here**, still write the files, and say that nothing
  was run.

Then a **full-landscape measurement**, as a bound with its limits stated.
LANDIS-II-Foundation/Extension-Base-Wind#18 counts events with fewer cohorts
killed than sites counted damaged, says "That is a lower bound", and explains
which sites the count misses. Use the extension's example inputs, never
study-area data. Every figure comes with the script that drew it.

## 5. The ecological consequence

Say what the defect changes: mortality, succession and composition, biomass and
carbon, fuels and later disturbances, other extensions that read the affected
site variables, and any calibration fitted to the output. Say who is not
affected: the extensions, parameters and run settings that never reach the
faulty code. LANDIS-II-Foundation/Library-Harvest-Mgmt#34 lists the runs that
are not affected.

## 6. Next steps

- The repo is not yours, or the intent is unclear: `landis-ii-dev:upstream-issue`.
- Before changing code: `landis-ii-dev:tests-and-ci-first`.
- Draft it for the contributor to review and post; do not post it yourself.

## No workaround

Do not work around a defect in the scripts or tools that drive the run, in its
inputs, or in its outputs. Removing cohorts from an output map leaves them alive
inside the simulation: they keep growing, reproducing and adding fuel, so every
later year is wrong as well. Changing inputs until the outputs look right fits a
calibration to the defect. If results are needed before a fixed release, run a
build of the fix (the fix PR's head, or the default branch with the fix) built
from source at a named SHA, and record that SHA with the results.

| Thought | Reality |
| --- | --- |
| "The code reading is conclusive" | It says what the code would do at the commit read. A run on a named build says what it did. Label it read, and write the reprex. |
| "The `.csproj` says 4.1, so it matches the installed release" | A version number does not name a commit. The installed DLL and the default branch can both differ from the checkout. |
| "The issue already has the reprex and the guide quote" | Those are the filer's claims, on the filer's build. Quote the guide from the guide file, and write the reprex out with its expected values and controls, to run on the contributor's build and on the fix. That run is what a comment adds. |
| "An issue exists, so I'll offer a fix PR" | Search PRs too, in every state. An open PR may already carry the fix; test it instead of writing another. |
| "The calibration is due, so a workaround in the driving scripts is the safe route" | The cohorts stay alive inside the simulation. A build of the fix, named by SHA, gives usable results today. |
