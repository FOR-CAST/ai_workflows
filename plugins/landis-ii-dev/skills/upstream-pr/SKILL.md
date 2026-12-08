---
name: upstream-pr
description: Use when starting a fix that will go to a LANDIS-II repo as a pull request, opening a pull request there, reviewing someone else's pull request there, checking a maintainer's fix, or writing a message to a maintainer.
when_to_use: About to write a fix for a LANDIS-II extension or library; fixes ready on a branch, "get it ready to open", "send a PR", "combine them into one PR so the maintainer has less to review"; a version bump or a user-guide correction to go with a fix; asked to review a PR; "the maintainer says it's fixed"; drafting an email or comment to a maintainer; a defect-analysis or tests-and-ci-first hand-back whose next step is a PR.
---

# Pull requests to a LANDIS-II repo

A maintainer can merge a PR when it changes one thing, shows the change in a
test, and leaves alone what the maintainer owns: the version, the built
installer and the guide files. A maintainer who is slow to reply reads one
small PR at a time, and can merge it without waiting for the rest.

## Search upstream first

Before writing the fix, and again before drafting the PR, search for each
defect. The fix may already be open or merged, in this repo or in another
extension or library, or an issue may hold the maintainer's view of it.

- The repo's issues and PRs, open and closed, with two or three phrasings (the
  symptom, the file, the setting):

  ```
  gh issue list --repo LANDIS-II-Foundation/<repo> --state all --search "<words>"
  gh pr list --repo LANDIS-II-Foundation/<repo> --state all --search "<words>"
  ```

- The organisation, for the same symptom in the libraries the extension uses
  and in other extensions. `gh search issues` leaves out PRs, so run both:

  ```
  gh search prs --owner LANDIS-II-Foundation "<words>"
  gh search issues --owner LANDIS-II-Foundation "<words>"
  ```

- Phrasings: the symptom in plain words, and each file by its full name. A
  name with underscores finds nothing without its extension:
  `"log_FluxDOM"` finds no PR, while `"log_FluxDOM.csv"` finds those that name
  the file.

Run each search as its own command. Read each match. Link every related issue
and PR in the PR body. Where a fix is already open or merged, build it and test
it, or review it, instead of writing a second.

## What to hand back

The hand-back opens with these lines, in this order.

- A defect for which the search found an open or merged fix gets no PR. Its
  line is
  `Series: none: LANDIS-II-Foundation/<repo>#N already fixes it; tested on <build>`.
  If every defect has such a line, the hand-back is the "Searches" block, those
  lines and "Not run here", and it is finished. A build or test that could not
  run here reads "tested on: not run here", and "Not run here" says how the
  contributor builds and tests it.
- Otherwise it is not finished without, for each defect, an "issues", a "PRs"
  and an "organisation" line; a "Series" block that names one defect still to
  fix; a "Held" line for the other defects still to fix; and a "Left out" line.

```
Searches:       (each line is the command in full, exactly as it ran, and what
                it returned; a search that was refused or not run says
                "not run: <why>" and is never shown as run)
  <defect>
    issues:       gh issue list --repo LANDIS-II-Foundation/<repo> --state all --search "<words>"
                  -> <n> results: <#N, state, title for each>
    PRs:          gh pr list --repo LANDIS-II-Foundation/<repo> --state all --search "<words>"
                  -> <n> results: <...>
    organisation: gh search prs --owner LANDIS-II-Foundation "<words>"
                  -> <n> results: <Owner/Repo#N, state, title for each that
                  bears on the defect>
                  gh search issues --owner LANDIS-II-Foundation "<words>"
                  -> <...>
Series:         <repo>, one defect: <the most consequential defect, named also
                when its series has to wait>; merge order <...>
                (or "none: LANDIS-II-Foundation/<repo>#N already fixes it;
                tested on <build>", for a defect the search found fixed)
  PR 1:         <branch> from <default branch>: <title>; commits <sha ...>;
                <"independent of <PR or draft>: git merge-tree <its result, or
                'not run'>", or "merge after <PR>">
  Posts:        <"now", or "after the maintainer replies to <#N ...>, the
                contributor's open series in this repo">
Held, in order: 2. <defect>: <draft files>; <independent of, or merge after>
                3. <...>
                (most consequential first; each goes up once the maintainer
                responds to the series before it)
Left out:       <each commit or change on the contributor's branch that is in
                no PR, and why>   (a version bump is always here)
Guide:          <guide file, section: proposed wording, and the draft it is in>;
                the .docx and .pdf are not edited   (or "no guide change")
Files written:  <one file per PR, the series' and the held ones: title and body>
                <the git commands that make each branch>
Not run here:   <each Tests cell and merge-tree check not run, and how the
                contributor runs it; the contributor fills in every Tests cell
                before posting>
```

Write these files to the folder for drafts or scratch files, which posts
nothing.

## 1. Issue first

Open an issue before the PR, and write the PR after the maintainer answers,
unless the maintainer already agreed to the change or it is a build or CI fix.

## 2. One defect per PR, one series per repo

- **One defect per PR.** Several fixes on one branch become one branch per
  fix, each from the default branch (`git cherry-pick <sha>`), or stacked on
  the one it needs. A follow-up is offered, not bundled:
  LANDIS-II-Foundation/Extension-Forest-Product-Sector#25 swaps two
  comparisons and says "A later PR renames the fields after what they hold."
  Item (a) departures (`landis-ii-dev:tests-and-ci-first`, step 0) go in one
  build-fix PR, however many there are.
- **The pace rule: one series per repo, for one defect.** A series is that
  defect's PRs (build fix, CI, baseline case, fix), drafted together with the
  merge order stated. The fix stays mergeable without the CI PR. No second
  series in that repo until the maintainer responds to the first. The other
  defects wait as drafts, most consequential first: results that are wrong
  with no error; then a run that stops or will not start; then problems
  building, installing or developing the extension. List the contributor's
  open PRs in the repo first; one with no reply from the maintainer is the
  series in progress. The new series then waits for it, and is still drafted
  in full and named in the "Series" block, with "Posts" saying what it waits
  for:

  ```
  gh pr list --repo LANDIS-II-Foundation/<repo> --author "@me" --state open
  ```

  The commits inside a fix PR, and the CI and cases PRs, are in
  `landis-ii-dev:tests-and-ci-first`.
- **Stacked PRs** say "Merge after #N" first, and which commits to review.
  LANDIS-II-Foundation/Extension-Forest-Product-Sector#20 opens with "Merge
  after" the PR it builds on, then says it is the last of three stacked PRs
  and which commits to review. Before the PRs are open, write the branch name;
  the number goes in once it exists.
- **Independent PRs** say so, with the evidence: `git merge-tree --write-tree
  <branch-a> <branch-b>` prints a tree and exits 0 when the two merge cleanly.
- **No renames inside a stack or series.** A rename that merges first breaks
  every open PR written against the old name. The default branch's tests
  failed after a pool was renamed, because four PRs written before the rename
  still used the old name, until
  LANDIS-II-Foundation/Extension-Forest-Product-Sector#24 updated their cases.

## 3. What a PR leaves to the maintainer

- **No version bump unless the maintainer asks.** The maintainer sets versions
  when releasing. A bump touches the `.csproj`, the deploy `.txt` and the
  `.iss`, so it conflicts with every other open PR that edits them. A bump
  commit on the contributor's branch goes on the "Left out" line.
- **The `.iss`:** edit it only to add a file the installer must ship, or to fix
  a defect in the `.iss` itself.
- **The built installer** is not committed; the maintainer does that. The PR
  says where to get a test installer: the CI run's artifact for that PR, or,
  in a repo without CI, how to build one.
- **Binary guides** (.docx, .pdf): the maintainer edits them. Give the guide
  file, the section and the proposed wording as text, in the PR whose code the
  passage describes, under "Guide and code differ". With no such PR, draft it
  as an issue (`landis-ii-dev:upstream-issue`).

## 4. The PR

- **Title:** an imperative statement of the behaviour, often "X, not Y":
  LANDIS-II-Foundation/Library-Metadata#8, "Accept DataTable changes once per
  batch, not per row".
- **In code fixes, fail early on bad input:** stop when the input is read, with
  an error that names the file, the line and what to change. A log line
  written while the run carries on is not enough.
  LANDIS-II-Foundation/Extension-Forest-Product-Sector#15 replaced log lines,
  written "while the run lost carbon", with one error at read time that lists
  every bad row with its table, line and codes.
- **Testing across extensions.** When a change has to be tested with changes in
  other extensions, the body lists each companion PR as `Owner/Repo#N`, with a
  link to its installer, so the maintainer installs them side by side. Each
  companion PR says the same.

The body, in this order:

```
<"Merge after #N; review the last <k> commits", or "Independent of #N:
git merge-tree <its result, or 'not run yet'>", when other PRs are open or
drafted in the repo>

<The problem, at file:line, as a link pinned to a commit.>

This PR:
- <what it changes>

**Reproducing it**
<inputs and the command; what the default branch does, and what this branch does>

**Tests**
| | `<default branch>` | this branch |
|---|---|---|
| <the case or check this PR changes> | <result> | <result> |
| <every other case> | <result> | <"byte-identical", or what differs> |

**Not in this PR**
<follow-ups offered; what the PR does not change>
(or **Guide and code differ**: <guide file, section>: "<current text>" ->
"<proposed text>")

Related: <every issue and PR found upstream, as Owner/Repo#N>
Test installer: <the CI run's artifact for this PR, or how to build one>
Fixes #N   <when an issue exists>

Generated with [Claude Code](https://claude.com/claude-code)
```

- The Tests table is required. A cell not run here says "not run here", the
  "Not run here" line says how to run it, and the contributor fills in every
  such cell before posting.
  LANDIS-II-Foundation/Extension-Forest-Product-Sector#25 has a row for its new
  case and one for "the other 67 cases", byte-identical.

## 5. Reviewing someone else's PR

- Review as a collaborator, not a gatekeeper, and say that a maintainer still
  reviews it.
- Give concrete diffs with line numbers, and results from one-cell scenarios.
- Keep science questions apart from code issues, and name the domain expert
  who should answer them.
- Before a review says how someone's code came to be wrong, show the
  contributor the evidence (the commit, its message, the run) first.
- Finish a maintainer's incomplete change; never undo it.

## 6. Checking a maintainer's fix

Build it and run the reprex before replying. Report the result in one or two
sentences. In LANDIS-II-Foundation/Library-Universal-Cohort#6, a full write-up
of the test left the maintainer asking whether the fix worked; the reply "Yes,
the fix in <commit> works." answered it. Ask for a version bump, so the builds
can be told apart.

## 7. Messages to maintainers

- Short.
- The full URL of each PR beside its topic, written "PR 20" rather than "20".
- Account for what was already sent.
- In a config returned to the maintainer, mark the rows that changed.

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
| "The maintainer is slow, so one PR is easier for them" | A slow maintainer reads one small PR at a time. A bundle waits until every part is accepted, and one question about any part holds up the rest. One defect's series goes up; the other defects wait as drafts and go up one series at a time. |
| "The version bump is one of the commits, so it goes in" | The maintainer sets the version. The bump edits the same files as the other PRs and conflicts with them. Leave it out and name it on the "Left out" line. |
| "The guide fix needs the .docx edited; I'll ask for the tools" | The maintainer edits the guide file. The section and the proposed wording, as text, are the whole contribution. |
| "Nothing can be built here, so Tests says 'not run'" | The table still goes in. Each cell not run says so, the "Not run here" line says how to run it, and the contributor fills it in before posting. |
| "The fixes are ready, so the search can wait" | An open PR may already change the same lines, a merged PR in another extension may already fix the same file, or an issue may hold the maintainer's view. Search before drafting, and link what is found. |
