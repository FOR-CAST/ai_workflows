#!/usr/bin/env bats
#
# Static checks that keep the hook scripts runnable on macOS (bash 3.2, BSD
# userland) as well as Linux. Behaviour is covered by the other test files; the
# macOS CI leg runs those too. These catch the constructs that fail there.

load helpers

scripts() {
  ls "$CORE"/*.sh "$PKGDEV"/*.sh "$LANDIS"/*.sh "$REPO_ROOT"/.github/scripts/*.sh
}

# code_lint <ERE>: fail listing every non-comment line that matches.
code_lint() {
  local hits
  hits="$(grep -nE "$1" $(scripts) | grep -Ev '^[^:]+:[0-9]+:[[:space:]]*#' || true)"
  [ -z "$hits" ] || { echo "$hits"; return 1; }
}

@test "every hook script is executable and uses env bash" {
  for f in $(scripts); do
    [ -x "$f" ] || { echo "not executable: $f"; return 1; }
    [ "$(head -1 "$f")" = '#!/usr/bin/env bash' ] || { echo "bad shebang: $f"; return 1; }
  done
}

@test "no bash-4-only builtins (mapfile, readarray, declare -A, namerefs, case modification)" {
  code_lint '(^|[^[:alnum:]_])(mapfile|readarray)([^[:alnum:]_]|$)|declare +-A|(declare|local|typeset) +-[a-zA-Z]*n|\$\{[A-Za-z_]+(,,|\^\^)'
}

@test "no GNU-only tool flags (pgrep -a, sed -i, grep -P, date -d, stat -c)" {
  code_lint 'pgrep +-[a-zA-Z]*a|sed +-i|grep +-[a-zA-Z]*P|date +-d|stat +-c'
}

@test "no GNU regex escapes (\\b \\s \\w) in patterns" {
  code_lint '\\[bsw][^a-zA-Z]'
}

@test "no empty alternative in a regex (BSD regcomp rejects ( .*|) and (|a))" {
  code_lint '(^|[^\\&;[:space:]])\|\)|(^|[^\\])\(\|'
}

@test "no \$'...' holding a backslash as an expansion pattern (bash 3.2 reads it as an escape)" {
  q="'"
  code_lint '\$\{[A-Za-z0-9_]+[/#%]{1,2}\$'"$q"'[^'"$q"']*\\\\'
}

@test "no heredoc opened inside \$( ) (bash 3.2 cannot parse one)" {
  # inq(s): 1 when the end of s is inside a quote; SUB is 1 when it is inside $( ).
  # Heredoc bodies and comments are skipped.
  hits="$(awk '
    function inq(s,   i, c, n, st, sp) {
      sp = 1; st[1] = ""; n = length(s)
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (st[sp] == "\047") { if (c == "\047") st[sp] = ""; continue }
        if (c == "\\") { i++; continue }
        if (c == "$" && substr(s, i + 1, 1) == "(") { st[++sp] = ""; i++; continue }
        if (st[sp] == "\"") { if (c == "\"") st[sp] = ""; continue }
        if (c == ")" && sp > 1) { sp--; continue }
        if (c == "\"" || c == "\047") st[sp] = c
      }
      SUB = sp > 1
      return st[sp] != ""
    }
    hd != "" { t = $0; sub(/^\t+/, "", t); if (t == hd) hd = ""; next }
    /^[[:space:]]*#/ { next }
    match($0, /[^<]<<-?[[:space:]]*["\047]?[A-Za-z_][A-Za-z0-9_]*["\047]?([[:space:]]|$)/) {
      if (!inq(substr($0, 1, RSTART))) {
        if (SUB) print FILENAME ":" FNR ": " $0
        w = substr($0, RSTART + 1, RLENGTH - 1); sub(/^<<-?[[:space:]]*/, "", w)
        gsub(/["\047[:space:]]/, "", w); hd = w
      }
    }' $(scripts) "$REPO_ROOT"/tests/hooks/*.bats "$REPO_ROOT"/tests/hooks/*.bash)"
  [ -z "$hits" ] || { echo "$hits"; return 1; }
}

@test "USER is never expanded without a fallback (set -u aborts where it is unset)" {
  code_lint '\$USER([^[:alnum:]_]|$)|\$\{USER\}'
}

@test "shellcheck is clean" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  run shellcheck -x $(scripts)
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}
