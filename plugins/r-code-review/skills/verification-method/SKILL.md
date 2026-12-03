---
name: verification-method
description: The measure-first method these projects use to establish that a change is correct -- state the number you predict, measure against an independent reference, compare per-cell or on medians rather than aggregates, hold versions fixed, and record falsified hypotheses so dead ends are not retried. Use before claiming a scientific or numerical change is correct.
when_to_use: About to assert that a fix works, a parameter is better, or two outputs agree; designing a validation; comparing model output against a reference; a plausible explanation needs testing before it is acted on.
---

# Establishing that a change is actually correct

Research code fails by producing a plausible number. Tests catch the errors; this
method catches the rest. It is reconstructed from the incidents where it worked,
and from several where skipping it was expensive.

## The five steps

1. **State the hypothesis and the number it predicts.** Before measuring. "This
   should reduce mean absolute error" is not a prediction; "this should bring
   biomass MAE below 900 t/ha" is. A prediction you write afterwards is not a test.

2. **Measure against an *independent* reference.** Not another product of the same
   pipeline, and not the thing you just changed. Two independent products
   disagreeing is information; one product agreeing with itself is not. Where a
   low-level check is possible, use a different tool entirely -- e.g. read cell
   values with a command-line GDAL utility rather than the same R package that
   wrote them.

3. **Compare per-cell, or on medians. Never on aggregates.** This is the step that
   is actually skipped, and it is the one that matters:

   > stand age differs 4,848 cells (0.181%); biomass differs 90,883 cells
   > (3.385%) ... landscape mean age 91.3 vs 91.3; landscape mean B 11629.5 vs
   > 11620.6 (0.08%). **The stable aggregates are why this went unnoticed.**

   A related case: a systematic 5-year offset hid inside a +/-5-year agreement
   check that reported 100% agreement, and was visible only in the medians.

4. **Hold everything else fixed.** One comparison was invalidated because a library
   sync landed between the two runs. **Do not change packages mid-test.** If the
   environment must change, re-run both arms afterwards.

5. **Record the result next to the setting, especially when the hypothesis fails.**

## Recording a falsified hypothesis

A revert that leaves no trace will be re-proposed -- possibly by you, next month.
The house practice is to keep the rejected option explicit:

```r
## overrideBiomassInFires stays TRUE. Setting it FALSE was tried and measured
## against the independent reference: biomass MAE 812 -> 1104 t/ha. NOT DISCARDED --
## the numbers are here so this is not re-derived and re-adopted.
```

and in the commit body, with the measurement table. One project states the reason
directly: *"without the specific reasons written down this is easy to re-derive and
re-adopt."*

Record **false alarms** the same way. A commit exists whose only purpose is
correcting a hazard that had been flagged and, on checking, did not exist -- kept
*"so the false alarm isn't re-raised."*

## Beware the plausible diagnosis

The clearest cautionary tale in this corpus: a confident, coherent explanation for
a failure led to a fix that was *"redundant and actively harmful"* -- it masked the
real bug and made a broken fetch appear to work non-reproducibly. It was disproved
only by reading the upstream source.

So: before acting on a diagnosis you find persuasive, identify the observation that
would **falsify** it, and go and make that observation. If the only evidence for a
diagnosis is that it would explain the symptom, it is a hypothesis, not a finding --
say so in those words.

Test the cheap version of a hypothesis first: a small case that could falsify it in
minutes. A reproduction must make the same call the real code makes, with the same
arguments and inputs; a simplified one tests something else. Before a PR, check the
fix on production-like inputs and worker counts, and put those numbers in the PR.

## Absence needs a search that could have found it

"There is no X" is a claim, and the search behind it must be able to find X:

- `grep` in an agent's shell can be an alias or function (ugrep can be configured to
  skip gitignored files). Check with `type grep`, or call `/usr/bin/grep`.
- `find` does not descend into symlinked directories without `-L`.
- Output cut by `head` hides matches past the cut.
- `pgrep -f` matches any process whose command line holds the pattern, including the
  shell running the check.
- Read the file on disk, not the copy from earlier in the session; it may have changed.

Before warning that one project, node or session will interfere with another, check
the configuration that would make it real: a shared library, cache, home directory or
mount.

## Warnings are findings

Read the function before dismissing a library warning. ggplot's "Removed N rows" means
data are missing from the figure: treat it as an error. Code that meets a missing
input stops with an error; a warning scrolls past.

## Ecological claims need literature or data

An idealised model test shows the model's mechanics, not how the system behaves. Report
it as mechanics ("in this two-cohort test ..."), say what it leaves out (regeneration,
dispersal, disturbance), and support ecological conclusions with peer-reviewed sources
or data. Validate a landscape fire model against regional fire-regime statistics, never
fire by fire. Set validation thresholds from data, and before calling a trend a defect,
check it is not the spin-up period the analysis already excludes.

## Stochastic comparisons

- Common random numbers cancel noise in the difference between two parameter points,
  not in their levels: a root or crossing point still carries the full noise.
- Pair runs only within one build of the inputs. A shared seed across a rebuild
  compares different landscapes.
- Validate on fresh seeds. A validation that reuses the selection's seeds reproduces
  the winner exactly and is not independent.
- Before declaring one point better, bootstrap the paired difference and report its
  interval, and how many replicates would resolve it.
- Before quoting a share, use the denominator of the expression it will be compared
  with. Say "SE of what": a replicate SD and the SE of the mean differ by sqrt(n).
- An objective component that is exactly zero, or constant, across a whole search is a
  dead code path until shown otherwise. Check each parameter's rank correlation with the
  total loss: near zero for a parameter that should matter is the signal.

## Pin the number in a test

Where the quantity is computable in closed form, build a synthetic case and assert
the exact value rather than the current behaviour:

```r
## concentric squares: interior area after a 25 m edge buffer is (1200 - 2*25)^2
expect_equal(interior_area(synthetic, age_class = "old"),      132.25, tolerance = 1e-6)
expect_equal(interior_area(synthetic, age_class = "mature_old"), 223.80, tolerance = 1e-6)
```

A test that asserts today's output only tells you the code has not changed. A test
that asserts an independently derived number tells you it is right.

## Reporting the result

Show the evidence, not the conclusion: the command run, the numbers returned, and
the comparison. State plainly if a check was not run. "Verified" without a number
attached should not appear in a commit message or a report.
