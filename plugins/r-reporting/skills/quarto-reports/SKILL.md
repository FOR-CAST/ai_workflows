---
name: quarto-reports
description: Quarto report mechanics for research deliverables -- project-mode output paths and the stale-PDF trap, rendering from code and in worker processes, ASCII and LaTeX backstops, references-before-appendices structure, reusable include fragments, draft marking for AI-assisted content, and deriving numbers from the project's own registries instead of writing them.
when_to_use: Writing or editing a .qmd or .Rmd report; rendering a report from a script or a worker; a rendered PDF is missing, stale, or lands somewhere unexpected; adding numbers, tables or figures to a report; marking a draft.
paths:
  - "**/*.qmd"
  - "**/*.Rmd"
  - "**/_quarto.yml"
  - "**/reports/**"
---

# Quarto reports

For the *prose* -- audience, structure, plain language -- use `report-writing`, which
also asks the user who the report is for before drafting. For the *design* of any
chart or figure, use the `dataviz` skill, and `r-lib:alt-text` for figure
descriptions. This skill covers only report mechanics and the failures that recur
in them.

## Project mode mirrors the input directory

The single most expensive report trap here. With a `_quarto.yml` present, Quarto is
in **project mode**, and the output **mirrors the input's project-relative
directory** under `output-dir`:

```
reports/fire.qmd   ->   outputs/reports/reports/fire.pdf     ## note: NOT flat
```

Two failures followed from assuming the flat path:

1. A render target aborted with "rendered PDF not found" the first time it ran
   through the pipeline, because it had only ever been rendered by hand before.
2. The fix-of-the-fix: a `!file.exists(flat_path)` guard meant that once *any*
   flat PDF existed, every re-render returned the **stale** flat file while the
   freshly-rendered PDF sat orphaned at the mirrored path. A stale 635 kB PDF was
   published as the deliverable.

Rules:

- **Never reconstruct the flat path.** Take the path the render actually reports
  and copy from there.
- **`file.copy()` only warns on failure.** Unchecked, a failed copy leaves the
  previously published PDF in place and still returns its path -- so the target
  succeeds while shipping the old deliverable. Check the return value and compare
  mtimes.
- Committed deliverable PDFs live in a **sibling** directory (`reports/pdf/`),
  never on the render path.

## Rendering from code

- **Worker processes do not inherit the shell `PATH`.** Resolve the Quarto binary
  explicitly, or prepend its directory, before calling `quarto::quarto_render()`.
  The same applies to any external tool: an interactive IDE exposes it, a callr
  child or a worker does not.
- **Two concurrent renders of one template in one directory clobber each other's
  intermediates.** Render each variant from its own copy of the template.
- A function that renders a report returns the path it wrote.
- A pipeline framework adds its own rules for render steps; for `{targets}`, see
  `targets-project-setup` in `r-targets`.

## ASCII, with a LaTeX backstop

Reports are ASCII-only. Use `--`, `->`, `>=`, `x` in prose, and LaTeX math where
the symbol is genuinely needed (`$\geq$`, `$\times$`, `$\rightarrow$`).

Keep a backstop in `_quarto.yml` so a stray glyph degrades to a warning rather than
killing the render -- an undeclared character is a hard failure with **no output
PDF produced**:

```yaml
format:
  pdf:
    pdf-engine: pdflatex
    include-in-header:
      text: |
        \DeclareUnicodeCharacter{2192}{$\rightarrow$}
        \DeclareUnicodeCharacter{2190}{$\leftarrow$}
        \DeclareUnicodeCharacter{2194}{$\leftrightarrow$}
        \DeclareUnicodeCharacter{00D7}{$\times$}
        \DeclareUnicodeCharacter{2265}{$\geq$}
        \DeclareUnicodeCharacter{2264}{$\leq$}
        \DeclareUnicodeCharacter{2022}{\textbullet}
```

A generated `README.md` should set `format: gfm` **and `from: markdown-smart`**,
which disables smart typography so the output stays ASCII, plus a banner saying it
is generated and which file to edit instead.

## Structure

- One sentence per line in the report source. It makes diffs readable and review
  specific. (Text for GitHub or email is the opposite -- see `report-writing`.)
- Chunk options as `#|` pipe comments, not fence-header options.
- Reference sections and figures **by name**, never by line number.
- No raw LaTeX in the body: it breaks HTML and Word output and hides layout in the
  prose. Use Quarto options, kableExtra, `::: {.landscape}` and shortcodes.
- End with `{{< pagebreak >}}`, `# References {.unnumbered}`, and a `::: {#refs} :::`
  div, so references render on a new page **before** any appendices. In PDF the
  shortcode emits `\newpage{}`, which leaves pending figures queued, so one can drift
  past the references into an appendix. Copy `assets/clearpage.lua` into the project
  and register it after Quarto's own filters; it turns that into `\clearpage`, which
  places them first. One project enforces this ending in a test.
  ```yaml
  filters:
    - path: reports/_filters/clearpage.lua
      at: post-quarto
  ```
- Underscore-prefixed fragments (`reports/_provenance-appendix.qmd`) are includes,
  never rendered standalone; pull them in with
  `{{< include _provenance-appendix.qmd >}}`.
- Restrict the project render list so only real reports are built:
  ```yaml
  project:
    render:
      - reports/*.qmd
  ```

## Derive numbers; do not write them

The recurring quality failure is prose and tables drifting from the artifacts they
describe. The fix is structural: **generate report tables from the same registry
the code uses**, so the report cannot drift from the code.

Quarto sets the working directory to the report's own folder, so walk up to the
project root -- to a file only the root has -- rather than assuming either location:

```r
.root <- normalizePath(".")
while (!file.exists(file.path(.root, "renv.lock")) && dirname(.root) != .root) {
  .root <- dirname(.root)
}
```

If a number must be hard-coded, mark it `TODO(curate)` and say what would verify it.

**A missing value stops the render.** When a value the report needs is unbuilt,
failed or stale, stop with an error that names the target. Never print "(not
available)" or another placeholder: it ships a report with holes nobody notices. The
exception is the user's to make, one value at a time: while a new report is being
built and tested, the user may approve a placeholder for a named value when asked.
Ask; never assume it.

Verdicts in captions and prose ("too severe"), and parameter names and values on a
figure, are computed from the result shown, and the figure says which parameter set it
shows. Class labels carry units ("<10 ha", "10-100 ha"), not interval notation.

## PDF traps

`references/pdf-traps.md` lists the Quarto PDF failures that render without an error:
cross-reference numbering, table captions and longtables, header includes that
replace rather than add, what `tar_quarto()` does not track, and how to check the
output (pages as PNG, not the `.tex`). Read it before changing tables, cross-references
or `_quarto.yml`.

## Figures: local additions to `dataviz`

- **Every map** gets a north arrow pointing to true north, a scale bar, Longitude and
  Latitude axis titles, and `theme_bw()`
  (`ggspatial::annotation_north_arrow(which_north = "true")`,
  `ggspatial::annotation_scale()`).
- **Save each reference figure as a standalone PNG** beside its data, as well as
  rendering it in the report, with `ragg` as the device:
  `ggplot2::ggsave(path, plot, device = ragg::agg_png)`.

## Mark drafts and AI-assisted content

Stamp a DRAFT watermark on every non-final PDF:

```yaml
include-in-header:
  text: |
    \usepackage{draftwatermark}
    \SetWatermarkText{DRAFT}
    \SetWatermarkScale{1}
    \SetWatermarkColor[gray]{0.9}
```

And carry an explicit callout where content was drafted with AI assistance:

```markdown
::: {.callout-warning}
**Draft -- pending human review.** Portions were drafted with generative-AI
assistance from pinned metadata and have not been fully reviewed. Verify against
the actual source before relying on any entry.
:::
```

Never write a citation into a report without verifying it -- see
`citation-integrity` in `r-project-core`, and note that a DOI-checking hook runs
on every edit to a `.qmd` or `.bib`.
