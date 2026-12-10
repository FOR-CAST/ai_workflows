#!/usr/bin/env bash
# Shared helper, sourced by r-package-dev's hooks; not a hook itself.

# is_r_package <dir>: 0 when <dir> holds an R package, 1 otherwise.
# A package has a DESCRIPTION with a Package: field and no Type: other than
# Package, and a NAMESPACE beside it. A research project often carries a
# DESCRIPTION too, to declare its dependencies, sometimes with a Package: field;
# it says Type: project, or has no NAMESPACE. Package conventions (roxygen into
# man/, .Rbuildignore, NEWS.md headings) do not apply there.
is_r_package() {
  local d="$1" type
  [ -f "$d/DESCRIPTION" ] && [ -f "$d/NAMESPACE" ] || return 1
  grep -q '^Package:' "$d/DESCRIPTION" 2>/dev/null || return 1
  type="$(sed -n 's/^Type:[[:space:]]*//p' "$d/DESCRIPTION" 2>/dev/null | head -n 1 |
    tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
  [ -z "$type" ] || [ "$type" = package ]
}
