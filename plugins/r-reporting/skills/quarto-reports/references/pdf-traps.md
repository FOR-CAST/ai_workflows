# Quarto PDF traps

Each of these rendered without an error and gave a wrong PDF or a stale target.

## Cross-references and numbering

- `@sec-` references need `number-sections: true`. Level-4 headings are not numbered
  in PDF by default, so a reference to one renders without a number.
- Number the appendices too, so they can be referenced.

## Tables

- Every table has a label, a numbered caption, and a citation in the text:
  `#| label: tbl-...` with `#| tbl-cap:` for a chunk, or a `: Caption. {#tbl-...}` line
  after a pipe table. A `: caption` line after a code chunk renders nothing.
- A caption is a short key to the table, not the method. Put long reading instructions
  in the prose.
- `tbl-cap` turns a kableExtra table into a `longtable`, which ignores `scale_down`.
- `knitr::kable()` needs `format = "latex"` for kableExtra styling in PDF.
- A table whose cells wrap gets alternate-row shading (kableExtra `striped`, for
  example `gray!12`; a Lua filter for pipe tables).
- Quarto replaces kableExtra's `[!h]` with a bare `table` environment. Set the float
  position in the LaTeX header instead.
- Landscape pages: `::: {.landscape}`, not raw LaTeX.

## Options and configuration

- A document-level `include-in-header` replaces the project-level one; it does not add
  to it. Repeat what the project sets, or move the addition to `_quarto.yml`.
- Captions written in YAML chunk options need doubled backslashes.
- knitr's tangle step drops a chunk whose `eval:` option errors, and the `tar_read()`
  dependencies in that chunk go with it. Use `get0()` in chunk options.
- `targets::tar_quarto()` does not track `_quarto.yml` or Lua filters. Pass them as
  `extra_files`, or invalidate the target when they change.

## Checking the output

Render the changed pages to PNG and look at them, and compare whitespace-normalised
`pdftotext` output. Reading the `.tex` does not show what the PDF shows.
