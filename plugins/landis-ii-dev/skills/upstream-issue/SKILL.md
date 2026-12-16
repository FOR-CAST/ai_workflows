---
name: upstream-issue
description: Use when about to open an issue, or comment on one, in a LANDIS-II repo that the contributor does not maintain, including when several findings are ready to file at once.
when_to_use: Asked to file an issue, draft the issues, "draft them so I can post", report something upstream, or comment on an existing issue; several defects found in one extension or library; a defect-analysis hand-back whose next step is upstream-issue; correcting a comment already posted.
---

# Draft issues for a LANDIS-II repo

Each new issue asks for a maintainer's time, and the answer to one often changes
the next. So the contributor files one issue per repo at a time, short enough to
read in a few minutes, and holds the rest as drafts, most consequential first.

## What to hand back

The hand-back opens with these lines, in this order. A hand-back without a
"Post now" line and a "Held" line is not finished.

```
Post now:       <draft file>: <title>
                (one per repo; or "none: #N is still awaiting a first reply")
Held, in order: 2. <draft file>: <title>
                3. <draft file>: <title>
                (each is posted once the one before it has a reply)
Visible words:  <draft file>: <n>, for every draft, the output of
                sed '/<details>/,/<\/details>/d' <draft file> | wc -w
Check before posting: <each claim, caveat or correction not yet checked
                against a build, and how to check it>
```

Write each draft to its own file in the folder for drafts or scratch files,
which posts nothing.

## 1. One at a time, most consequential first

- **The pace rule:** at most one new issue per repo awaiting a first reply. List
  the contributor's open issues in the repo first:

  ```
  gh issue list --repo LANDIS-II-Foundation/<repo> --author "@me" --state open
  ```

  If one of them has no reply from anyone else, "Post now" is "none", and every
  draft waits.
- **Rank** by what each defect does to users' runs: results that are wrong with
  no error first; then a run that stops or will not start; then problems
  building, installing or developing the extension. The first draft is "Post
  now"; the rest are "Held", in that order.
- **One defect per issue.** A secondary finding, including one met while making
  the reprex, gets its own draft and its own place in the ranking.

## 2. The title

- A statement of the behaviour, with the mechanism in parentheses:
  `<what happens, in model terms> (<the code that does it>)`.
- When the code contradicts the guide or a paper but could be deliberate, ask
  instead: `Is <behaviour> intended? (<mechanism>)`.

## 3. The body

Fill this in, in this order. The visible part, everything outside `<details>`,
is about 300 words or fewer, code blocks included.
LANDIS-II-Foundation/Extension-Biomass-Hurricane#17 used 172. Inputs, input
diffs, commands, scripts, the full console output and backstory go in
`<details>`, or in an attached kit with a README.

```
Title: <section 2>

<Summary, two or three sentences in model terms: what happens, to which
cohorts, sites or runs. When the guide says what should happen, quote it,
with its version and section (landis-ii-dev:defect-analysis, step 2, finds
it).>

**Why it matters**
<one to three sentences: who is affected, and what changes in their runs
or results>

**Reprex**
<one sentence: which inputs, which build>
Expected: <...>
Observed: <the output line that shows it, verbatim; or "not run: read in
the code at <sha>">

**Where in the code**
<file:line, as a link pinned to a commit, and at most one sentence>

**Questions**
1. <one line each>
<Whether a PR will follow, in one line.>

**References**
<LANDIS-II-Foundation/<repo>#N in full; other repos' files as links pinned
to a commit>

<details><summary>Inputs and full output</summary>

<input files or diffs, commands, scripts, the full console output, and the
sample diffs of a fix>

</details>

Generated with [Claude Code](https://claude.com/claude-code)
```

- **When the fix depends on the answer,** give one sample diff for each answer,
  say when each applies, and say whether a PR will follow.
  LANDIS-II-Foundation/Extension-Base-Wind#20 asked two questions, gave a diff
  for each answer, and said the PR would wait for the answers. The answers ruled
  out the first diff, and LANDIS-II-Foundation/Extension-Base-Wind#21 carries the
  second.
- **Binary guides** (.pdf, .docx): give the section and the proposed wording;
  the maintainer edits the file.
- **Scope:** keep the post to that repo's concerns. Write `Owner/Repo#N` in
  full, and link other repos' files at a commit:
  `https://github.com/LANDIS-II-Foundation/<repo>/blob/<sha>/<path>#L<n>`.
- **Leave out:**
  - project names and study areas, including a study region named in passing
    inside an example or a measurement;
  - private attributions such as "Confirmed by <person>";
  - "as discussed", pointing at conversations readers cannot see;
  - forks: a draft names no fork and no organisation other than
    LANDIS-II-Foundation, even when an issue or PR it read links one.
- **Check every claim, caveat and correction against a build before posting.**
  Whatever is not checked here goes on the "Check before posting" line.
- **Correcting a posted comment:** edit it in place. Add a correction comment
  only when someone has replied relying on the wrong text.

## 4. Posting

- Draft it for the contributor to review and post; do not post it yourself.
  Do not offer to post it either: the contributor posts.
- End every drafted issue, PR and comment with exactly this line, with nothing
  before it:
  `Generated with [Claude Code](https://claude.com/claude-code)`
