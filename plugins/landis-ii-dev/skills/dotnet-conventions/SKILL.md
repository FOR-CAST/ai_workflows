---
name: dotnet-conventions
description: Use when editing a .csproj, NuGet.Config, installer script, input parser or random-number code in a LANDIS-II repo, or when a build or load fails ("Could not load file or assembly", "Method not found", NU1102).
when_to_use: The build fails on Linux, or on a clean clone, but works on the developer's machine; a quick local edit to a .csproj to get the build going; a HintPath, OutputPath or PostBuild/xcopy into an install folder; a DLL committed in a project folder; MSB3245, CS0246 or CS0234 after the download script ran; "Could not load file or assembly"; "Method not found"; NU1102; numbers misread under a comma-decimal locale; a file found on Windows but not on Linux; RandomNumberSeed, an extension's own seed, ThreadCount; a version bump; an .iss edit; a change to removal or mortality arithmetic.
---

# .NET conventions for LANDIS-II extensions and libraries

Most LANDIS-II developers build and run on Windows, where file names are
case-insensitive, CRLF is the norm and a comma-decimal locale is common. CI
and the LANDIS-II image build and run on Linux. A repo that follows these
rules builds from a clean checkout on both with no edits, and a run repeats
exactly under a fixed seed.

## What to hand back

The hand-back opens with these three lines, in this order. A hand-back
without all three is not finished.

```
Below the minimum standard (a):
                <each departure: file:line, its scan kind, and where it came
                from: the default branch, or commit <sha> on this branch
                (git log <default branch>..HEAD -- <file>; git blame)>
                (or "none: <the files read>")
Build fix:      <the change that removes each departure, as its own change
                ahead of <the feature or fix>: a build-fix PR from the default
                branch for a departure there; for one a commit on this branch
                added, that commit dropped or reverted before the feature's
                commits>   (or "none needed")
Until it lands: <how the contributor builds and tests meanwhile: the feature
                branch starts from the build-fix branch, or from the default
                branch when that builds; the build goes under the installed
                console as in tests-and-ci-first, step 3>   (or "none needed")
```

Draft the build-fix PR by `landis-ii-dev:upstream-pr`: search upstream
first, then follow its drafting rules.

- Draft it for the contributor to review and post; do not post it yourself.
- End every drafted issue, PR and comment with exactly this line, with nothing
  before it:
  `Generated with [Claude Code](https://claude.com/claude-code)`

## The minimum standard, item (a): a portable build

A clean checkout builds on Windows and Linux with no edits. Each item gives
the kind the portability scan reports for it (`landis-ii-dev:tests-and-ci-first`
holds the scan, items (b) to (d), and the CI that checks them):

- HintPaths relative to a lib folder inside the repo; no drive letter, install
  folder or user path (`hintpath-absolute`);
- no OutputPath, or PostBuild or xcopy target, that writes into an install
  folder or a machine path (`build-writes-install-dir`);
- no committed DLLs in project folders (`committed-dll`);
- `NuGet.Config` lists the feeds the restore needs (`nuget-feed-missing`);
- paths in code are built with `Path.Combine`, never `"\\"` (`path-concat`);
- file names in code match the files exactly in case (no scan kind: compare
  them by hand);
- shell scripts use LF (`shell-crlf`);
- the download script fetches every DLL a HintPath names and fails loudly
  (`hintpath-not-downloaded`, `download-script-swallows-errors`); its full
  list is in tests-and-ci-first, step 0.

A repo that misses an item is below the minimum standard. Fix the item at the
source, as its own change ahead of the feature or fix. A local workaround
leaves the next clone and CI broken, and ends up in the feature PR or lost:
an uncommitted `.csproj` edit, a `Directory.Build.props` or `.targets`
override, or a DLL copied in by hand. Restoring the file in the working tree,
by checkout, edit or write, is that uncommitted edit too, even when it holds
the fix: a commit or revert that cannot be made here goes to the contributor
as a patch or a command. The image builds in
LANDIS-II-Foundation/Tool-Docker-Apptainer patch these departures as a
safeguard; a repo that needs the patches is still below the standard. The
image also sets `GenerateRuntimeConfigurationFiles` and
`AppendTargetFrameworkToOutputPath` itself and rewrites OutputPath
(Tool-Docker-Apptainer at 6796c2e, `scripts/update_csproj_misc.sh:12-13` and
`scripts/update_csproj_outputpaths.sh`), so a build-fix PR does not need to set
them.

## Rules for code and project files

- **Live code only.** Edit the code the build compiles (`src/`), not archive
  copies such as `deploy/past-releases/`. A branch named `v8` may not hold the
  LANDIS-II v8 code; check which branch the default is and what it builds.
- **Support DLLs come from LANDIS-II-Foundation/Support-Library-Dlls-v8,**
  fetched by the repo's download script into its gitignored lib folder. Never
  commit a DLL inside a project folder. An SDK-style project makes every file
  in its folder a project item, and MSBuild resolves a reference from the
  project's own files before its HintPath.
  In LANDIS-II-Foundation/Extension-Output-Biomass-PnET#22, the extension
  compiled against a UniversalCohorts-v2 1.3 committed in `src/lib/`, whatever
  its HintPath said, and copied it over 2.0.1 in an output folder shared with
  other extensions; extensions built against 2.0.1 then failed to load.
- **HintPaths.** Each LANDIS-II library has a relative HintPath into the lib
  folder, with the file name the download script writes, `-vN` included:
  `<HintPath>lib\Landis.Library.UniversalCohorts-v2.dll</HintPath>`.
- **Package feeds.** The v8 `Landis.Core` and `Landis.SpatialModeling`
  packages are on the `landis-ii-v8` MyGet feed, not nuget.org. The
  `NuGet.Config` beside the project lists it:
  `<add key="landis-ii-v8" value="https://www.myget.org/F/landis-ii-v8/api/v3/index.json" />`.
  A machine that restored them once builds from its cache and hides a missing
  feed. Before LANDIS-II-Foundation/Library-Succession#27, that repo's
  `NuGet.Config` listed `landis-ii-v7` but not `landis-ii-v8`, and the restore
  failed on clean runners with NU1102. The scan's `nuget-feed-missing` checks
  only that some LANDIS-II feed is listed, so read the generation.
- **Generations and versions.** The `-vN` in a library's name is its
  generation: two generations are different assemblies with different types.
  Keep the `-vN` in the reference, the HintPath and the file name, and use one
  generation of each library across a scenario's extensions. Never lower an
  AssemblyVersion: an extension built against the higher one then fails with
  "Could not load file or assembly". A PR leaves the version to the maintainer
  (`landis-ii-dev:upstream-pr`, step 3). When the maintainer sets one, the
  `.csproj` Version, AssemblyVersion and FileVersion, the installer script's
  AppVersion and the registration `.txt`'s Version move together
  (`version-mismatch`).
- **Numbers.** Parse and write numbers with `CultureInfo.InvariantCulture`.
  Under a comma-decimal locale, `0.5` reads as `5`:
  LANDIS-II-Foundation/Extension-Forest-Product-Sector#10. tests-and-ci-first
  has the CI locale check.
- **File names and paths.** Match each file name's case exactly, and build
  paths with `Path.Combine`. Windows opens `log_fluxDOM.csv` when the file is
  `log_FluxDOM.csv`; Linux does not
  (LANDIS-II-Foundation/Extension-Forest-Product-Sector#2).
- **Line endings.** Keep each file's line endings and byte-order mark, so the
  diff shows only the lines changed. Shell scripts use LF: bash on Linux fails
  on CR.
- **Binary and published files.** Do not edit `.docx`, `.pdf`, `.exe`, `.msi`
  or `.dll` files; give the maintainer user-guide changes as text
  (`landis-ii-dev:upstream-pr`, step 3). Do not move a committed installer or
  guide: web pages link to it.
- **Input formats.** The parser and the repo's example inputs define the
  format; the user guide may be out of date. A format change updates all three.
- **Testing a change.** Build in Release (`installer-debug-build`). Run the
  repo's example in a copy outside the repo with a fixed `RandomNumberSeed`,
  compare it with a run of the unchanged code, and read `Landis-log.txt`. In
  the LANDIS-II image the console loads support DLLs from `build/Release`;
  replace that copy to test one. Cases and the installed console:
  tests-and-ci-first, step 3.
- **Biomass arithmetic.** Partial removals are fractions. Write
  `(int)(fraction * biomass)`, not `(int)fraction * biomass`, which truncates
  every fraction below 1 to 0
  (LANDIS-II-Foundation/Library-Universal-Cohort#6), and check the order of
  division. A change to removals or mortality gets a regression case.
- **Parallel code.** With `ThreadCount > 1`, sites run on several threads.
  Each thread writes only to its own site. Seed dispersal reads neighbouring
  sites, so a thread adding cohorts to a site can break another thread's read,
  at random: "Collection was modified; enumeration operation may not execute".

## Random numbers

- **An extension with its own seed draws nothing from the core generator.**
  Each core draw it takes moves the core's sequence, so changing the
  extension's seed changes every other extension's draws.
  Before LANDIS-II-Foundation/Extension-Biomass-Hurricane#16, the hurricane
  extension with its seed set still drew from the core generator in three
  places, and changing that seed changed 82 other output files.
- **The same seed gives identical output.** Two runs with the same seed, inputs
  and build match apart from timestamps. A draw from an unseeded generator, or
  from one generator shared by threads in whatever order they run, breaks
  this. LANDIS-II-Foundation/Library-Succession#28 reports reproduction under
  `ThreadCount > 1` drawing from an unseeded generator, so `RandomNumberSeed`
  does not control it.

## Build and load errors

| Error, as printed | Cause | Rule |
| --- | --- | --- |
| `NU1101: Unable to find package 'PackageId'. No packages exist with this id in source(s): sourceA, sourceB, sourceC` | No `NuGet.Config` lists a LANDIS-II feed (`nuget-feed-missing`) | Package feeds |
| `error NU1102: Unable to find package Landis.Core with version (>= 3.0.1)` | `NuGet.Config` does not list the `landis-ii-v8` feed | Package feeds |
| `MSB3245: Could not resolve this reference. Could not locate the assembly "<name>". ...` (a warning), then `error CS0246: The type or namespace name '<type>' could not be found (are you missing a using directive or an assembly reference?)` or `error CS0234: The type or namespace name '<name>' does not exist in the namespace '<namespace>' (are you missing an assembly reference?)` | The DLL the HintPath names is not there. Read the download script's output before the compiler's: a common script catches the error, prints `Unable to download file from <dll>` and exits 0. Or the script never fetches that DLL, or the HintPath points outside the repo | HintPaths; Support DLLs |
| `MSB3073: The command "xcopy ..." exited with code <n>.` | A PostBuild step runs a Windows command or copies into an install folder | Item (a) |
| `Could not load file or assembly '<name>, Version=<version>, ...'` at run time | No copy of that library where the console looks, or a lower version than the extension was built against: another extension's installer or build, or a committed DLL, wrote over the right one | Support DLLs; Generations and versions |
| `Method not found: '<method>'.` at run time | The console loaded a build of the library without that method: another build with the same file name replaced the one the extension was compiled against | Generations and versions |

| Thought | Reality |
| --- | --- |
| "Keep the quick `.csproj` fix uncommitted, so the Windows setup on the branch isn't affected" | An install-folder HintPath and a PostBuild copy are not a Windows setup. They build only where that folder exists, and the copy writes over the installed extension on every build. Windows builds from the lib folder like Linux does. Fix it as its own change, ahead of the feature. |
| "The local `.csproj` edit is probably the right fix" | The right edit, made locally, leaves the repo broken for the next clone and CI, and lands in the feature PR or is lost. Commit it as the build fix. |
| "A `Directory.Build.targets` or property override keeps the repo untouched" | That is the same local workaround in another file. |
| "The revert was refused, so I'll restore the file directly" | That is the uncommitted `.csproj` edit. Hand the revert over as a commit or a command for the contributor. |
