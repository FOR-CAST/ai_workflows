# Scenario cases for a LANDIS-II extension or library

The cases go in the baseline-case PR: the runner and one folder per case, in
`cases/` inside the repo's existing testing folder (`testing/`, `testings/`,
`tests/` or another name), or in `testing/cases/` if the repo has none. Below,
`<testing folder>` stands for that folder. Set `CASES_DIR` in the CI workflow
([ci-reference.md](ci-reference.md)) to `<testing folder>/cases`.

```
<testing folder>/cases/
  run-cases.ps1
  <name>/
    README.md        what the case shows; its expected result in one line
    scenario.txt     the scenario the console runs
    <inputs>         plain text: the extension and succession inputs, maps as
                     ESRI ASCII grids (.asc)
    expected/        the outputs the check compares, at the paths the run writes
                     them; exit-code.txt when the run is expected to stop
```

- **Put the build under test under the console first.** `landis-ii-8.cmd`
  runs the extension that is installed, not the branch. On Windows, either:
  - install the PR's installer, from the CI run's artifacts
    (`<extension>-pr<N>-<sha7>-setup`); or
  - build the branch, keep a copy of the extension's DLL from
    `C:\Program Files\LANDIS-II-v8\extensions`, copy the built DLL over it
    (from an administrator prompt), and put the kept copy back when done.

  Baseline outputs come the same way from the default branch's build, not
  from the installed release, which can differ from it.
- **Running one case on Windows** with the installed console: copy the case
  folder, leave out `expected/`, and in the copy run
  `landis-ii-8.cmd scenario.txt`. Then compare the outputs with the files in
  `expected/`.
- **Running every case** does the same for each folder:

  ```
  powershell -ExecutionPolicy Bypass -File <testing folder>\cases\run-cases.ps1
  ```

  It needs only the installed console and Windows PowerShell, which every
  Windows has. Add `-Case <name>` (or `-Case <name>,<name>`) to run only those
  cases; a name with no case folder is an error.
- **What it compares.** The runner writes the console's exit code into the
  run's folder as `exit-code.txt`, and compares it with `expected/exit-code.txt`
  (0 when that file is absent). Text outputs (`.txt`, `.csv`, `.asc`) are
  compared line by line, so CRLF on Windows and LF on Linux compare equal.
  Any other output is compared byte for byte.
- **Choose outputs without timestamps.** `Landis-log.txt` has them on every
  line, and its paths differ between Windows and Linux, so it is not an
  expected output; the extension's own logs and maps are.
- **A case that records a run that stops:** `expected/exit-code.txt` holds
  `1`, and the README quotes the error line. The fix commit changes it to `0`
  and adds the outputs the run now writes, so the change shows as a diff.

## `<testing folder>/cases/run-cases.ps1`

Written for Windows PowerShell 5.1, which every Windows has, and for `pwsh`,
which CI uses on Linux.

```powershell
# <testing folder>/cases/run-cases.ps1
#
# Runs each case in this folder with the LANDIS-II console and compares what
# the run wrote with the case's expected/ folder. Put the build under test
# under the console first: install its installer, or copy its DLL into the
# install's extensions folder.
#
#   powershell -ExecutionPolicy Bypass -File <testing folder>\cases\run-cases.ps1
#   powershell -ExecutionPolicy Bypass -File <testing folder>\cases\run-cases.ps1 -Case <name>,<name>
#
#   -Console  the console command (default landis-ii-8.cmd, which the LANDIS-II
#             installer puts on PATH)
#   -Out      where the runs go (default landis-ii-cases in the temp folder)
#   -Case     run only the cases with these folder names; a name with no case
#             folder is an error
#
# A case is a folder holding scenario.txt, its inputs and expected/. It runs in
# a copy of the folder under -Out, without expected/. The console's exit code
# is written there as exit-code.txt and compared with expected/exit-code.txt,
# or with 0 when that file is absent. Each other file under expected/ is
# compared with the run's file at the same path: .txt, .csv and .asc line by
# line, so CRLF and LF compare equal; anything else byte for byte.
# Exit 1 if any case differs.
param(
  [string]$Console = "landis-ii-8.cmd",
  [string]$Out = (Join-Path ([IO.Path]::GetTempPath()) "landis-ii-cases"),
  [string[]]$Case = @()
)

if (-not (Get-Command $Console -ErrorAction SilentlyContinue)) {
  throw "no console command '$Console': install LANDIS-II, or pass -Console"
}
## under -File, "-Case a,b" arrives as the one string "a,b"
$Case = @($Case | ForEach-Object { $_ -split "," } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$all = @(Get-ChildItem -LiteralPath $PSScriptRoot -Directory |
  Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "scenario.txt") })
$cases = $all
if ($Case.Count -gt 0) {
  $unknown = @($Case | Where-Object { @($all.Name) -notcontains $_ })
  if ($unknown.Count -gt 0) {
    "no case named: $($unknown -join ', '). Cases here: $(@($all.Name) -join ', ')"
    exit 1
  }
  $cases = @($all | Where-Object { $Case -contains $_.Name })
}
if ($cases.Count -eq 0) { "no cases to run in $PSScriptRoot"; exit 0 }
New-Item -ItemType Directory -Force -Path $Out | Out-Null
"runs go to $Out"

$failed = @()
foreach ($c in $cases) {
  $run = Join-Path $Out $c.Name
  if (Test-Path -LiteralPath $run) { Remove-Item -LiteralPath $run -Recurse -Force }
  Copy-Item -LiteralPath $c.FullName -Destination $run -Recurse
  $runExp = Join-Path $run "expected"
  if (Test-Path -LiteralPath $runExp) { Remove-Item -LiteralPath $runExp -Recurse -Force }

  "== $($c.Name)"
  Push-Location -LiteralPath $run
  & $Console scenario.txt
  $code = $LASTEXITCODE
  Pop-Location
  Set-Content -LiteralPath (Join-Path $run "exit-code.txt") -Value $code

  $bad = $false
  $exp = Join-Path $c.FullName "expected"
  $want = 0
  $wantFile = Join-Path $exp "exit-code.txt"
  if (Test-Path -LiteralPath $wantFile) { $want = [int](Get-Content -LiteralPath $wantFile -TotalCount 1) }
  if ($code -eq $want) { "  same:    exit code $code" }
  else { "  differs: exit code $code, expected $want"; $bad = $true }

  if (Test-Path -LiteralPath $exp) {
    $root = (Get-Item -LiteralPath $exp).FullName
    foreach ($e in @(Get-ChildItem -LiteralPath $root -Recurse -File)) {
      $rel = $e.FullName.Substring($root.Length).TrimStart('\', '/')
      if ($rel -eq "exit-code.txt") { continue }
      $got = Join-Path $run $rel
      if (-not (Test-Path -LiteralPath $got)) { "  missing: $rel"; $bad = $true; continue }
      if ($e.Extension -in ".txt", ".csv", ".asc") {
        $a = @(Get-Content -LiteralPath $e.FullName)
        $b = @(Get-Content -LiteralPath $got)
        $first = -1
        for ($i = 0; $i -lt [Math]::Max($a.Count, $b.Count); $i++) {
          if ($a[$i] -cne $b[$i]) { $first = $i; break }
        }
        if ($first -lt 0) { "  same:    $rel" }
        else {
          "  differs: $rel, first at line $($first + 1)"
          "    expected: $($a[$first])"
          "    got:      $($b[$first])"
          $bad = $true
        }
      } elseif ((Get-FileHash -LiteralPath $e.FullName).Hash -ne (Get-FileHash -LiteralPath $got).Hash) {
        "  differs: $rel (bytes)"
        $bad = $true
      } else { "  same:    $rel" }
    }
  }
  if ($bad) { $failed += $c.Name }
}

if ($failed.Count -gt 0) { "cases that differ: $($failed -join ', ')"; exit 1 }
"all $($cases.Count) case(s) match"
exit 0
```
