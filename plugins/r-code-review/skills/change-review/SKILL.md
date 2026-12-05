---
name: change-review
description: Review a finished change to an R project or package before it is reported done, committed or pushed. Run the built-in /code-review at high effort for bugs in the diff, and dispatch the intent-reviewer agent in a fresh context for what the diff cannot show -- a recorded decision the change reverses, a sibling mode or fallback that now gives a different answer, docs or history that say otherwise. Use once per finished feature, fix or refactor that changes code, configuration or parameters.
when_to_use: A feature, fix or refactor is complete; about to commit, push, open a pull request or say the work is done; just added a fallback, default or special case to make something run; asked to review a change, a branch or a commit range.
---

# Review a finished change against its intent

A diff review checks a change against itself. It cannot see that the change reverses a
decision recorded months earlier, or that the mode it touches now gives a different
answer from its sibling. One project moved all simulation weather to a single climate
source. A later fix, to let an offline archive mode run, gave the baseline scenarios a
fallback to the old source. On its own diff the fix was reasonable, and it went
unnoticed for five months.

In a reconstruction of that change, reviewers working in a fresh context found the
reversed decision every time. The missing step was the review itself, by someone other
than the author of the fix. This skill makes that review routine.

## When

Once per finished feature, fix or refactor whose diff changes code, configuration or
parameters: before you report it done, and before you commit it. When the work spans
several commits, review the whole range again before it is pushed or a pull request is
opened.

## Steps

1. **Fix the scope.** Uncommitted work: the working tree against `HEAD`. Committed
   work: the commits not yet pushed, `git log @{upstream}..HEAD`, or
   `git log origin/<default>..HEAD` on a branch that has never been pushed. Before a
   pull request: `git diff <base>...HEAD`, where `<base>` is the branch the pull
   request targets (`origin/development` for a package). Check that each commit in the
   range is yours before reviewing it as yours.
2. **Run the built-in `/code-review high`**, for bugs inside the diff. With no target it reviews
   the session's working directory; give it the branch for committed work, and the
   repository's path when the change is in a package submodule or another clone.
   Check that the files it reports on are the files in the scope from step 1. If they
   are not, run it again with those files as the target.
3. **Dispatch `r-code-review:intent-reviewer` at the same time.** Give it the scope,
   the files touched, and the task in the user's words, quoted. Do not give it your
   reasoning or your view that the change is right. The review is worth having
   because it is not anchored on yours.
4. **Add the domain reviewers the diff calls for:** `spatial-correctness-reviewer`
   for sf or terra code, `dependency-auditor` for `DESCRIPTION`, `renv.lock` or
   submodule pointers, and the framework plugins' auditors where they apply.
5. **Check each finding** against the cited line, commit or document before acting
   on it. Reviewers are sometimes wrong, including about the fix they suggest.
6. **Act on what holds up:**
   - A defect in your own change: fix it, then review the fix.
   - A conflict with a recorded decision, or a defect in earlier work: put it to the
     user in one prompt, with the `file:line` and the commit or document that records
     the decision. Do not commit the change while that question is open.
7. **Report** which reviews ran, what each found, what you changed, and what was not
   checked. A pull request lists them under how the change was verified.

| Thought | Reality |
| --- | --- |
| "It's a five-line fix" | The fallback in the example above was five lines. |
| "I wrote it, so I know what it does" | You know what you meant. The review checks what the project decided. |
| "The tests pass" | The new test pinned the fallback. Passing tests confirm the change, not the intent. |
| "It only runs in a rare mode" | A mode that skips work must give the same answer as the mode that does it. |
| "The user asked for exactly this" | Then a conflict with an earlier decision is still theirs to see before it is committed. |

Proving a numerical change is right, not only consistent with the record:
`verification-method`.
