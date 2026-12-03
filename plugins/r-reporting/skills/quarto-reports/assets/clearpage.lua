-- Make Quarto's {{< pagebreak >}} a \clearpage in LaTeX output.
--
-- The shortcode emits \newpage{}, which starts a new page but leaves any deferred
-- figure queued, so it can land after the next heading -- in the references or an
-- appendix. \clearpage places every queued figure before the break. Other formats keep
-- the shortcode's own page break.
--
-- Register it to run after Quarto's filters have resolved the shortcode:
--
--   filters:
--     - path: reports/_filters/clearpage.lua
--       at: post-quarto
function RawBlock(el)
  if (el.format == "tex" or el.format == "latex") and el.text == "\\newpage{}" then
    return pandoc.RawBlock("tex", "\\clearpage")
  end
end
