---
name: change-review
description: Review a finished change to a LANDIS-II extension or library (C#/.NET) when it is complete, and the whole branch again against upstream before a pull request is opened. Run the built-in /code-review at high effort for bugs in the diff, and dispatch the intent-reviewer agent in a fresh context for what the diff cannot show -- the user guide, upstream decisions and the maintainers' recent commits, the shared random-number stream, other extensions' state, version strings and the extensions that consume a library.
when_to_use: Working in a LANDIS-II extension or library repository and a feature, fix or refactor is complete; about to commit, push, say the work is done, or open a pull request to the upstream repository; asked to review a branch, a commit range or a pull request there.
---

# Review a LANDIS-II change against its intent

A diff review checks a change against itself. In a LANDIS-II extension the costly
misses are elsewhere: the user guide says something else, a maintainer changed the
same code upstream that week, an extra draw from the core's generator shifted every
other extension's random numbers, or the change reads another extension's site
variable before that extension has registered it. Each of these has happened in recent
extension work.

## When

1. **When a change is complete:** once per finished feature, fix or refactor whose
   diff changes code, input parsing, example inputs or the guide. Do this before you
   report it done and before you commit it.
2. **Before a pull request:** the whole branch, against upstream's default branch,
   after `git fetch upstream`. Do this even when every commit was reviewed on its
   own. The branch is what the maintainers will merge, and upstream may have moved
   since.

## Steps

1. **Fix the scope.** Uncommitted work: the working tree against `HEAD`. Before a
   pull request: `git diff upstream/<default>...HEAD`, the branch's own changes since
   it left upstream. Check that each commit on the branch is yours.
2. **Run the built-in `/code-review high`**, for bugs inside the diff. With no target it reviews
   the session's working directory; give it the branch before a pull request, and the
   repository's path when the session is in another directory. Check that the files
   it reports on are the files in the scope from step 1 (before a pull request,
   `git diff --stat upstream/<default>...HEAD`): in a fork whose default branch lags
   upstream it can compare against the fork's branch instead. If they are not the
   same, run it again with those files as the target.
3. **Dispatch `landis-ii-dev:intent-reviewer` at the same time.** Give it the
   scope, the upstream remote and default branch, the files touched, the upstream
   issue if there is one, and the task in the user's words, quoted. Do not give it
   your reasoning or your view that the change is right. The review is worth having
   because it is not anchored on yours.
4. **Check each finding** against the cited line, commit, issue or guide page before
   acting on it. Reviewers are sometimes wrong, including about the fix they suggest.
5. **Act on what holds up:**
   - A defect in your own change: fix it, then review the fix.
   - A conflict with the guide, an upstream decision or a maintainer's recent work:
     put it to the user in one prompt, with the `file:line` and the source. Some of
     these belong in the pull request as a question to the maintainers. The user
     decides which.
   - Do not commit, push or open the pull request while such a question is open.
6. **Report** which reviews ran, what each found, what you changed, and what was not
   checked. The pull request body lists them under how the change was verified,
   with the build and test runs, and names any guide change the code needs. Name
   the test case that shows the change (`tests-and-ci-first`).

| Thought | Reality |
| --- | --- |
| "Each commit was already reviewed" | The pull request merges the branch, onto an upstream that may have moved. |
| "It merges cleanly" | Two intents can merge without a conflict and still disagree. |
| "The guide is out of date anyway" | Then the pull request gives the guide file, section and proposed wording under "Guide and code differ" (`landis-ii-dev:upstream-pr`); the maintainer edits the .docx or .pdf. |
| "It's one extra random draw" | Every extension that draws after it now gets different numbers for the same seed. |
| "The maintainers will review it" | They see the diff, not what you checked. A conflict found before the pull request costs them nothing. |
