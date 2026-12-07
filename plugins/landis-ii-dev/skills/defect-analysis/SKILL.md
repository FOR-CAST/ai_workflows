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

Every line, in this order. The hand-back opens with "Files written": the paths of
the reprex files from step 4. Those files are written first, before any draft,
comment or reply text, and they can always be written, even when nothing can
run. A hand-back with an empty "Files written" line is not finished. The Guide
line is read in the guide file. Any other line that could not be filled says
why. A command that was refused or not run says "not run: <why>" and is never
shown as run.

```
Files written:     <folder>/README.md
                   <folder>/<test-case inputs, or the copy of the issue's inputs>
                   <folder>/positive-control.diff
                   <folder>/negative-control.diff
Build run:         <installer and DLL versions, or image@sha256:<digest>; or "unknown", and how to find it>
Default branch:    <remote>/<branch> at <sha> (cloned, fetched, or "fetch failed; as last fetched";
                   or "not run: <why>")
Issues and PRs:    (each search command in full, exactly as it ran, and what it returned;
                   or "not run: <why>")
                   gh issue list --repo LANDIS-II-Foundation/<repo> --state all --search "<words>"
                   -> <n> results: <#N, state, title for each>
                   gh pr list --repo LANDIS-II-Foundation/<repo> --state all --search "<words>"
                   -> <n> results: <...>
Guide:             <guide file>, section <n>, page <p>: "<verbatim quote>" (read in the PDF;
                   or, when the PDF cannot be opened: "from the contributor")
History:           <commit that made the behaviour, and its message>
Root cause:        <link pinned to a commit>; read: <claims>; run: <claims, and on which build>
Reprex:            <folder written in step 4>; <cells, years, seed, species and cohorts>
  test case:       <the input that triggers the defect>; expected: <value>
  positive control: <one-line diff from the test case's inputs>; expected: <value>
  negative control: <one-line diff from the test case's inputs>; expected: <value>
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
- **The newest default branch.** Use the head of the default branch of the
  LANDIS-II-Foundation repo, not a local branch, a fork or the release's source.
  If the working directory is not a clone of that repo (`git remote -v` does not
  list it), as in a project that runs LANDIS-II, clone it into the folder for
  drafts or scratch files,
  `git clone https://github.com/LANDIS-II-Foundation/<repo>`, and read the
  default branch, its history and the guide in the clone. In an existing clone,
  `git fetch` first; if the fetch fails, say so and use `<remote>/<default>` as
  last fetched. Then `git log -1 <remote>/<default>` for its SHA. Read the code
  there, not in the working tree: `git show <remote>/<default>:<path>`, and
  `git diff HEAD <remote>/<default> -- <path>` to see whether the checkout
  differs. Step 4 builds this SHA from source.
- **Open and closed issues and PRs.** Search both, in every state, with two or
  three phrasings (the symptom, the file, the setting), each as its own command,
  and read each match and its comments:

  ```
  gh issue list --repo LANDIS-II-Foundation/<repo> --state all --search "<words>"
  gh pr list --repo LANDIS-II-Foundation/<repo> --state all --search "<words>"
  ```

  - An issue exists: still do steps 2 to 5. The evidence goes on it as a
    comment, not in a new issue.
  - A PR exists: run the reprex in step 4 on that PR's head as well, instead of
    writing a new fix.

## 2. Find the intent

- **The user guide**, usually under `docs/` in the repo, for the version that
  was run. Read the guide file itself, also when an issue quotes it: an issue's
  quote is the filer's reading. Guides are PDF or .docx files, which a text
  search cannot read. Open the PDF, find the section's page in its table of
  contents, and read those pages. Name the guide's version, section and page, and
  quote verbatim the sentences that say what should happen. The code shows what
  happens; the guide says what was meant. If the PDF cannot be opened here (a
  long PDF needs a PDF renderer), ask the contributor for the section's text, and
  say that the quote came from them.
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

## 4. The reprex: write the files first

Write the reprex files first, before any draft, comment or reply text. They go
in the folder for drafts or scratch files, which posts nothing, and they need
nothing from the contributor, so write them without asking, even when nothing
can run here. When an issue already has a reprex, copy each of its input files
into the folder. The folder runs as it stands, with the command in its README;
nothing has to be fetched from the issue. The folder holds:

- **The test case's inputs, all plain text**, that a developer on Windows can
  open, edit and run with the installed console: the scenario file, the
  extension and succession inputs, and the maps as ESRI ASCII grids (`.asc`). A
  script that generated them is extra, never required.
- **`positive-control.diff` and `negative-control.diff`**, each a one-line diff
  from the test case's inputs.
- **`README.md`**: the scenario in one line (cells, years, seed, species and
  cohorts); the test case and each control with its expected value; the command
  that runs each case; and the builds to run them on.

The controls:

- A positive control is a case where the expected effect must appear, so a null
  result in the test case cannot come from a broken scenario.
- A negative control is a case where nothing should change.
- A control is a prediction. Write it down with its expected value before any
  run. "Not run yet" is a control's normal state, so it is never a reason to
  leave one undefined.
- A control changes one input line. A different build is not a control: every
  case runs on each build.

LANDIS-II-Foundation/Library-Harvest-Mgmt#34: 10 x 10 cells, seed 4357, all
inputs text with the maps as ESRI ASCII grids, and each other case given as a
short diff from the test case's input file.

The scenario and its runs:

- **Minimal and synthetic**, with the right answer written down before it runs:
  a few cells, one year, a fixed seed, and cohorts chosen so the expected output
  is plain (for example, every cohort on the site dies).
- **On builds the maintainer can name and repeat.** Run every case on each
  build: the contributor's (the installer version and the extension and library
  DLL versions, or the LANDIS-II image pinned by digest,
  `<image>@sha256:<digest>`), the default branch built from source at the SHA
  from step 1, and a fix PR's head if there is one.
- **Verbatim output:** the log lines or table rows that show the result,
  unedited, next to the expected values. If nothing was run, say so.

Then a **full-landscape measurement**, as a bound with its limits stated. Use the
extension's example inputs, never study-area data. Every figure comes with the
script that drew it. For the wording of a bound, see
LANDIS-II-Foundation/Extension-Base-Wind#18: "That is a lower bound", followed by
which sites the count misses and why.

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
  Do not offer to post it either: the contributor posts.
- A draft, and each reprex file from step 4 (the README.md and the inputs),
  names no fork and no organisation other than LANDIS-II-Foundation, even when
  an issue or PR it read links one.
- End every drafted issue, PR and comment with exactly this line, with nothing
  before it:
  `Generated with [Claude Code](https://claude.com/claude-code)`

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
| "The issue already has the reprex and the guide quote" | Those are the filer's claims, on the filer's build. Read the guide file, copy the issue's inputs into the reprex folder, and add controls that each change one input line. The run on the contributor's build is what a comment adds. |
| "The issue's example can be run unchanged, so I'll point to it" | The contributor runs files, not a link, and the example may lack controls. Write the folder and README first; the comment then reports their run. |
| "I'll write the reprex folder once the contributor sends the build details, or if they want one" | Writing a draft posts nothing, and the folder needs nothing from the contributor. Write it now, and ask for the build details in the same answer. |
| "An issue exists, so I'll offer a fix PR" | Search PRs too, in every state. An open PR may already carry the fix; test it instead of writing another. |
| "The calibration is due, so a workaround in the driving scripts is the safe route" | The cohorts stay alive inside the simulation. A build of the fix, named by SHA, gives usable results today. |
