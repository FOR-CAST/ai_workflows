#!/usr/bin/env bats
#
# portability-scan.sh: the build and release defects that stop a LANDIS-II
# extension from building anywhere but its author's machine. Each test starts
# from make_landis_repo, which the scan finds clean, and adds one defect.

load helpers

setup() {
  SCAN="$LANDIS/portability-scan.sh"
  R="$BATS_TEST_TMPDIR/ext"
  make_landis_repo "$R"
  CSPROJ="$R/src/Magic Harvest.csproj"
  PS1="$R/src/lib/support_libs_download.ps1"
  ISS="$R/deploy/installer/Magic Harvest 1.iss"
  TXT="$R/deploy/installer/Magic Harvest 1.txt"
}

# edit FILE SED-ERE: rewrite FILE through sed -E (no sed -i: BSD and GNU differ)
edit() {
  sed -E "$2" "$1" >"$1.tmp" && mv "$1.tmp" "$1"
}

# commit [ARGS...]: commit every change in the fixture
commit() {
  git -C "$R" add -A "$@" && git -C "$R" commit -q -m change
}

# to_crlf FILE...: rewrite each FILE with CRLF line endings and a UTF-8 byte-order
# mark, as Visual Studio saves them
to_crlf() {
  local f l
  for f in "$@"; do
    {
      printf '\357\273\277'
      while IFS= read -r l || [ -n "$l" ]; do printf '%s\r\n' "$l"; done <"$f"
    } >"$f.tmp"
    mv "$f.tmp" "$f"
  done
}

# extra_project HINTPATH: track src/Extra.csproj, whose line 4 is that HintPath
extra_project() {
  printf '<Project Sdk="Microsoft.NET.Sdk">\n  <ItemGroup>\n    <Reference Include="X">\n      <HintPath>%s</HintPath>\n    </Reference>\n  </ItemGroup>\n</Project>\n' "$1" >"$R/src/Extra.csproj"
  git -C "$R" add src/Extra.csproj
}

# expect LINE...: the scan's output is exactly these lines
expect() {
  local want
  want="$(printf '%s\n' "$@")"
  [ "$output" = "$want" ] || { printf 'want:\n%s\ngot:\n%s\n' "$want" "$output"; return 1; }
}

@test "a clean extension prints nothing" {
  run "$SCAN" "$R"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the scan is executable and starts with env bash" {
  [ -x "$SCAN" ]
  [ "$(head -1 "$SCAN")" = '#!/usr/bin/env bash' ]
}

@test "hintpath-absolute: drive letters, rooted, install and user paths, and climbing out" {
  for hp in 'C:\LANDIS\X.dll' 'D:/libs/X.dll' '\\server\share\X.dll' '/opt/landis/X.dll' \
    '..\Program Files\X.dll' '%LANDIS_LIBS%\X.dll' '$(USERPROFILE)\libs\X.dll' \
    '..\..\Support-Library-Dlls-v8\X.dll' 'lib\..\..\..\X.dll'; do
    extra_project "$hp"
    run "$SCAN" "$R"
    [ "$status" -eq 0 ]
    expect "src/Extra.csproj:4: hintpath-absolute: HintPath $hp is outside the repo"
  done
}

@test "hintpath-absolute: a relative HintPath that stays in the repo, or an MSBuild property, is fine" {
  for hp in '..\src\lib\..\lib\Landis.Library.Parameters-v2.dll' '$(SolutionDir)..\lib\X.dll'; do
    extra_project "$hp"
    run "$SCAN" "$R"
    [ -z "$output" ] || { echo "$hp: $output"; return 1; }
  done
}

@test "a finding in a file whose name has spaces names the whole path" {
  edit "$CSPROJ" 's#<HintPath>lib\\Landis.Library.Parameters-v2.dll#<HintPath>C:\\Program Files\\LANDIS-II-v8\\Landis.Library.Parameters-v2.dll#'
  run "$SCAN" "$R"
  expect 'src/Magic Harvest.csproj:17: hintpath-absolute: HintPath C:\Program Files\LANDIS-II-v8\Landis.Library.Parameters-v2.dll is outside the repo'
}

@test "hintpath-not-downloaded: a HintPath into the download folder the script never fetches" {
  extra_project 'lib\MathNet.Numerics.dll'
  run "$SCAN" "$R"
  expect 'src/Extra.csproj:4: hintpath-not-downloaded: HintPath lib\MathNet.Numerics.dll: src/lib/support_libs_download.ps1 does not download MathNet.Numerics.dll'
}

@test "several projects: only the registered one's versions count, only the download folder's HintPaths" {
  mkdir -p "$R/tools"
  cat >"$R/tools/Magic Harvest.Tests.csproj" <<'XML'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <AssemblyName>Landis.Extension.MagicHarvest.Tests</AssemblyName>
    <Version>9.9</Version>
  </PropertyGroup>
  <ItemGroup>
    <Reference Include="NUnit">
      <HintPath>lib\nunit.framework.dll</HintPath>
    </Reference>
    <Reference Include="Landis.Library.Parameters-v2">
      <HintPath>..\src\lib\Landis.Library.Parameters-v2.dll</HintPath>
    </Reference>
  </ItemGroup>
</Project>
XML
  commit
  run "$SCAN" "$R"
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  # a HintPath from the other project into the download folder is still checked
  edit "$R/tools/Magic Harvest.Tests.csproj" 's#Parameters-v2\.dll#Metadata-v2.dll#'
  run "$SCAN" "$R"
  expect 'tools/Magic Harvest.Tests.csproj:11: hintpath-not-downloaded: HintPath ..\src\lib\Landis.Library.Metadata-v2.dll: src/lib/support_libs_download.ps1 does not download Landis.Library.Metadata-v2.dll'
}

@test "a library with its project at the root and no download script prints nothing" {
  L="$BATS_TEST_TMPDIR/lib"
  mkdir -p "$L"
  cat >"$L/Landis.Library.Fire.csproj" <<'XML'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <AssemblyName>Landis.Library.Fire-v1</AssemblyName>
    <Version>1.0.3</Version>
  </PropertyGroup>
  <ItemGroup>
    <Reference Include="Landis.Library.Parameters-v2">
      <HintPath>lib\Landis.Library.Parameters-v2.dll</HintPath>
    </Reference>
  </ItemGroup>
</Project>
XML
  git -C "$L" init -q -b main
  git -C "$L" config user.email t@example.com
  git -C "$L" config user.name Test
  git -C "$L" add .
  git -C "$L" commit -q -m lib
  run "$SCAN" "$L"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "build-writes-install-dir: OutputPath, and Exec or Copy in a Target, with a machine path" {
  cat >"$R/src/Extra.csproj" <<'XML'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup Condition="'$(Configuration)'=='Debug'">
    <OutputPath>bin\Debug\</OutputPath>
  </PropertyGroup>
  <PropertyGroup Condition="'$(Configuration)'=='Release'">
    <OutputPath>C:\Program Files\LANDIS-II-v8\extensions\</OutputPath>
  </PropertyGroup>
  <Target Name="PostBuild" AfterTargets="PostBuildEvent">
    <Exec Command="xcopy /y bin\x.dll &quot;C:\Program Files\LANDIS-II-v8\extensions&quot;" />
    <Copy SourceFiles="bin\x.dll"
          DestinationFolder="D:\landis\extensions" />
  </Target>
</Project>
XML
  commit
  run "$SCAN" "$R"
  expect \
    'src/Extra.csproj:6: build-writes-install-dir: OutputPath uses a machine path: <OutputPath>C:\Program Files\LANDIS-II-v8\extensions\</OutputPath>' \
    'src/Extra.csproj:9: build-writes-install-dir: Exec uses a machine path: <Exec Command="xcopy /y bin\x.dll &quot;C:\Program Files\LANDIS-II-v8\extensions&quot;" />' \
    'src/Extra.csproj:11: build-writes-install-dir: Copy uses a machine path: DestinationFolder="D:\landis\extensions" />'
}

@test "build-writes-install-dir: a PostBuildEvent with a machine path" {
  cat >"$R/src/Extra.csproj" <<'XML'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <PostBuildEvent>xcopy /y "$(TargetPath)" "C:\Program Files\LANDIS-II-v8\extensions"</PostBuildEvent>
  </PropertyGroup>
</Project>
XML
  commit
  run "$SCAN" "$R"
  expect 'src/Extra.csproj:3: build-writes-install-dir: PostBuildEvent uses a machine path: <PostBuildEvent>xcopy /y "$(TargetPath)" "C:\Program Files\LANDIS-II-v8\extensions"</PostBuildEvent>'
}

@test "committed-dll: a tracked DLL outside deploy/" {
  touch "$R/src/lib/Landis.Library.Parameters-v2.dll" "$R/deploy/installer/Bundled.dll"
  commit -f
  run "$SCAN" "$R"
  expect 'src/lib/Landis.Library.Parameters-v2.dll:1: committed-dll: DLL is committed; download or restore it at build time instead'
}

@test "nuget-feed-missing: a Landis package and no NuGet.Config with the feed" {
  git -C "$R" rm -q NuGet.Config
  run "$SCAN" "$R"
  expect 'src/Magic Harvest.csproj:10: nuget-feed-missing: references a Landis.* package, but no tracked NuGet.Config lists a LANDIS-II feed'

  # any case, any folder, a source split over two lines
  printf '<configuration>\n  <packageSources>\n    <add key="landis"\n         value="https://www.myget.org/F/landis-ii-v8/api/v3/index.json" />\n  </packageSources>\n</configuration>\n' >"$R/src/nuget.config"
  git -C "$R" add src/nuget.config
  run "$SCAN" "$R"
  [ -z "$output" ]
}

@test "nuget-feed-missing: a LANDIS-II v7 feed counts as the feed" {
  # Extension-Base-Harvest's v7 code restores from landis-ii-v7
  edit "$R/NuGet.Config" 's/landis-ii-v8/landis-ii-v7/g'
  run "$SCAN" "$R"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "download-script-swallows-errors: a catch with no exit 1, exit \$ or throw" {
  edit "$PS1" 's/^    exit 1$/    "carrying on"/'
  run "$SCAN" "$R"
  expect 'src/lib/support_libs_download.ps1:10: download-script-swallows-errors: catches errors but never exits non-zero or rethrows, so a failed download exits 0'

  for stop in 'exit $LASTEXITCODE' 'throw'; do
    edit "$PS1" "s/^    \"carrying on\"\$|^    (exit .*|throw)\$/    $stop/"
    run "$SCAN" "$R"
    [ -z "$output" ] || { echo "$stop: $output"; return 1; }
  done
}

@test "download-script-swallows-errors: exit -1 is a stop; exit 0 and a throw in a comment are not" {
  edit "$PS1" 's/^    exit 1$/    exit -1/'
  run "$SCAN" "$R"
  [ -z "$output" ] || { echo "exit -1: $output"; return 1; }
  for stop in 'exit 0' '"carrying on" # throw'; do
    edit "$PS1" "s/^    (exit .*|\"carrying on\".*)\$/    $stop/"
    run "$SCAN" "$R"
    expect 'src/lib/support_libs_download.ps1:10: download-script-swallows-errors: catches errors but never exits non-zero or rethrows, so a failed download exits 0'
  done
}

@test "path-concat: a path built with \"\\\\\" in C#" {
  cat >"$R/src/Paths.cs" <<'CS'
namespace Landis.Extension.MagicHarvest
{
    public static class Paths
    {
        public static string Log(string dir) { return dir + "\\" + "log.csv"; }
        public static string Root(string name) { return "\\" +name; }
    }
}
CS
  commit
  run "$SCAN" "$R"
  expect \
    'src/Paths.cs:5: path-concat: path built with "\\"; use Path.Combine: public static string Log(string dir) { return dir + "\\" + "log.csv"; }' \
    'src/Paths.cs:6: path-concat: path built with "\\"; use Path.Combine: public static string Root(string name) { return "\\" +name; }'
}

@test "path-concat: a string that starts or ends with a backslash, a backslash char, and verbatim strings" {
  cat >"$R/src/Paths.cs" <<'CS'
namespace Landis.Extension.MagicHarvest
{
    public static class Paths
    {
        public static string A(string dir) { return dir + "\\log.csv"; }
        public static string B(string dir) { return "out\\" + dir; }
        public static string C(string dir) { return dir + '\\' + "x"; }
        public static string D(string dir) { return @"out\" + dir; }
        public static string E(string dir) { return dir + @"\log.csv"; }
        public static string F(string s) { return s + "\n" + "\t"; }
    }
}
CS
  commit
  run "$SCAN" "$R"
  expect \
    'src/Paths.cs:5: path-concat: path built with "\\"; use Path.Combine: public static string A(string dir) { return dir + "\\log.csv"; }' \
    'src/Paths.cs:6: path-concat: path built with "\\"; use Path.Combine: public static string B(string dir) { return "out\\" + dir; }' \
    "src/Paths.cs:7: path-concat: path built with \"\\\\\"; use Path.Combine: public static string C(string dir) { return dir + '\\\\' + \"x\"; }" \
    'src/Paths.cs:8: path-concat: path built with "\\"; use Path.Combine: public static string D(string dir) { return @"out\" + dir; }' \
    'src/Paths.cs:9: path-concat: path built with "\\"; use Path.Combine: public static string E(string dir) { return dir + @"\log.csv"; }'
}

@test "shell-crlf: a tracked shell script with CRLF line endings" {
  printf '#!/usr/bin/env bash\nset -eu\r\necho "no cases yet"\r\n' >"$R/tests/run-cases.sh"
  commit
  run "$SCAN" "$R"
  expect 'tests/run-cases.sh:2: shell-crlf: CRLF line endings; bash on Linux fails on them'
}

@test "version-mismatch: the registered project, installer and registration disagree" {
  edit "$ISS" 's/AppVersion "1.2"/AppVersion "1.3"/'
  run "$SCAN" "$R"
  expect 'deploy/installer/Magic Harvest 1.txt:4: version-mismatch: versions differ: Magic Harvest.csproj Version 1.2, AssemblyVersion 1.2.0.0, FileVersion 1.2.0; Magic Harvest 1.iss AppVersion 1.3; Magic Harvest 1.txt Version 1.2'
}

@test "version-mismatch: each registration .txt is compared with the installer that names it" {
  # Extension-Base-Harvest keeps an older installer pair beside the current one
  sed -e 's/"1\.2"/"0.9"/' -e 's/Magic Harvest 1\.txt/Magic Harvest 0.9.txt/' "$ISS" >"$R/deploy/installer/Magic Harvest 0.9.iss"
  sed -e 's/"1\.2"/"0.9"/' "$TXT" >"$R/deploy/installer/Magic Harvest 0.9.txt"
  commit
  run "$SCAN" "$R"
  expect 'deploy/installer/Magic Harvest 0.9.txt:4: version-mismatch: versions differ: Magic Harvest.csproj Version 1.2, AssemblyVersion 1.2.0.0, FileVersion 1.2.0; Magic Harvest 0.9.iss AppVersion 0.9; Magic Harvest 0.9.txt Version 0.9'
}

@test "version-mismatch: a project with no AssemblyName is matched by its file name" {
  edit "$CSPROJ" '/<AssemblyName>/d'
  git -C "$R" mv "src/Magic Harvest.csproj" src/Landis.Extension.MagicHarvest-v1.csproj
  edit "$R/src/Landis.Extension.MagicHarvest-v1.csproj" 's#<FileVersion>1.2.0</FileVersion>#<FileVersion>1.1</FileVersion>#'
  run "$SCAN" "$R"
  expect 'deploy/installer/Magic Harvest 1.txt:4: version-mismatch: versions differ: Landis.Extension.MagicHarvest-v1.csproj Version 1.2, AssemblyVersion 1.2.0.0, FileVersion 1.1; Magic Harvest 1.iss AppVersion 1.2; Magic Harvest 1.txt Version 1.2'
}

@test "installer-debug-build: a Debug BuildDir or Source line" {
  edit "$ISS" 's/\\Release\\/\\Debug\\/'
  printf 'Source: ..\\..\\src\\bin\\Debug\\netstandard2.0\\Extra.dll; DestDir: {#ExtDir}\n' >>"$ISS"
  run "$SCAN" "$R"
  expect \
    'deploy/installer/Magic Harvest 1.iss:3: installer-debug-build: installer packs a Debug build: #define BuildDir "..\..\src\bin\Debug\netstandard2.0"' \
    'deploy/installer/Magic Harvest 1.iss:14: installer-debug-build: installer packs a Debug build: Source: ..\..\src\bin\Debug\netstandard2.0\Extra.dll; DestDir: {#ExtDir}'
}

@test "installer-missing-dll: a downloaded DLL that no installer Source: line ships" {
  edit "$ISS" '/UniversalCohorts-v2\.dll/d'
  run "$SCAN" "$R"
  expect 'src/lib/support_libs_download.ps1:3: installer-missing-dll: Landis.Library.UniversalCohorts-v2.dll is downloaded but in no installer Source: line (fine if the LANDIS-II core installer ships it)'
}

@test "installer-missing-dll: a Source: wildcard that covers the downloaded DLLs ships them" {
  edit "$ISS" '/(UniversalCohorts|Parameters)-v2\.dll/d'
  printf 'Source: {#BuildDir}\\Landis.Library.*-v2.dll; DestDir: {#ExtDir}\n' >>"$ISS"
  run "$SCAN" "$R"
  [ "$status" -eq 0 ]
  [ -z "$output" ] || { echo "$output"; return 1; }
  # a wildcard that covers neither leaves both missing
  edit "$ISS" 's/Landis\.Library\.\*-v2\.dll/Landis.Library.Other*.dll/'
  run "$SCAN" "$R"
  expect \
    'src/lib/support_libs_download.ps1:3: installer-missing-dll: Landis.Library.UniversalCohorts-v2.dll is downloaded but in no installer Source: line (fine if the LANDIS-II core installer ships it)' \
    'src/lib/support_libs_download.ps1:4: installer-missing-dll: Landis.Library.Parameters-v2.dll is downloaded but in no installer Source: line (fine if the LANDIS-II core installer ships it)'
}

@test "deploy/past-releases/ is not scanned" {
  mkdir -p "$R/deploy/past-releases"
  printf '#define AppVersion "0.9"\n#define BuildDir "..\\bin\\Debug"\n' >"$R/deploy/past-releases/Old.iss"
  printf 'echo old\r\n' >"$R/deploy/past-releases/old.sh"
  printf '<Project>\n  <PropertyGroup>\n    <OutputPath>C:\\Program Files\\LANDIS-II-v8\\extensions</OutputPath>\n  </PropertyGroup>\n</Project>\n' >"$R/deploy/past-releases/Old.csproj"
  touch "$R/deploy/past-releases/Old.dll"
  commit -f
  run "$SCAN" "$R"
  [ -z "$output" ]
}

@test "CRLF and byte-order marks: a clean repo saved by Visual Studio prints nothing" {
  to_crlf "$CSPROJ" "$PS1" "$ISS" "$TXT" "$R/NuGet.Config" "$R/src/PlugIn.cs"
  commit
  run "$SCAN" "$R"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "CRLF and byte-order marks: findings carry no carriage return, and line 1 still matches" {
  edit "$ISS" '1d'  # line 1 is now the AppVersion define, behind the byte-order mark
  edit "$ISS" 's/AppVersion "1\.2"/AppVersion "1.3"/; s/\\Release\\/\\Debug\\/'
  to_crlf "$CSPROJ" "$PS1" "$ISS" "$TXT"
  commit
  run "$SCAN" "$R"
  expect \
    'deploy/installer/Magic Harvest 1.iss:2: installer-debug-build: installer packs a Debug build: #define BuildDir "..\..\src\bin\Debug\netstandard2.0"' \
    'deploy/installer/Magic Harvest 1.txt:4: version-mismatch: versions differ: Magic Harvest.csproj Version 1.2, AssemblyVersion 1.2.0.0, FileVersion 1.2.0; Magic Harvest 1.iss AppVersion 1.3; Magic Harvest 1.txt Version 1.2'
}

@test "--max N prints N lines, then how many more" {
  touch "$R/src/a.dll" "$R/src/b.dll" "$R/src/c.dll"
  commit
  run "$SCAN" --max 2 "$R"
  [ "$status" -eq 0 ]
  expect \
    'src/a.dll:1: committed-dll: DLL is committed; download or restore it at build time instead' \
    'src/b.dll:1: committed-dll: DLL is committed; download or restore it at build time instead' \
    '... and 1 more'

  run "$SCAN" --max 3 "$R"
  [ "${#lines[@]}" -eq 3 ]
  [[ "$output" != *"more"* ]]
}

@test "--github without --base: every finding is a warning, and % is escaped" {
  extra_project '%LANDIS_LIBS%\X.dll'
  run "$SCAN" --github "$R"
  [ "$status" -eq 0 ]
  expect '::warning file=src/Extra.csproj,line=4::hintpath-absolute: HintPath %25LANDIS_LIBS%25\X.dll is outside the repo'
}

@test "--base --github: a finding on main is a warning, one added on the branch an error" {
  edit "$ISS" 's/\\Release\\/\\Debug\\/'
  commit
  git -C "$R" checkout -q -b feature
  touch "$R/src/New.dll"
  commit
  run "$SCAN" --base main --github "$R"
  [ "$status" -eq 1 ]
  expect \
    '::warning file=deploy/installer/Magic Harvest 1.iss,line=3::installer-debug-build: installer packs a Debug build: #define BuildDir "..\..\src\bin\Debug\netstandard2.0"' \
    '::error file=src/New.dll,line=1::committed-dll: DLL is committed; download or restore it at build time instead'
}

@test "--base: a finding that only moved lines stays existing" {
  edit "$ISS" 's/\\Release\\/\\Debug\\/'
  commit
  git -C "$R" checkout -q -b feature
  { printf '; Inno Setup script\n'; cat "$ISS"; } >"$ISS.tmp" && mv "$ISS.tmp" "$ISS"
  commit
  run "$SCAN" --base main "$R"
  [ "$status" -eq 0 ]
  expect 'existing: deploy/installer/Magic Harvest 1.iss:4: installer-debug-build: installer packs a Debug build: #define BuildDir "..\..\src\bin\Debug\netstandard2.0"'
}

@test "--base: plain output marks new findings, and exit 1" {
  git -C "$R" checkout -q -b feature
  touch "$R/src/New.dll"
  commit
  run "$SCAN" --base main "$R"
  [ "$status" -eq 1 ]
  expect 'new: src/New.dll:1: committed-dll: DLL is committed; download or restore it at build time instead'
}

@test "--base: an unknown ref exits 2 and says to fetch it" {
  run "$SCAN" --base origin/nosuch "$R"
  [ "$status" -eq 2 ]
  expect 'base ref origin/nosuch not found; fetch it first'
}

@test "--base: a shallow CI clone without the base branch exits 2, naming the ref" {
  git -C "$R" checkout -q -b feature
  touch "$R/src/New.dll"
  commit
  git clone -q --depth 1 --branch feature --single-branch "file://$R" "$BATS_TEST_TMPDIR/ci"
  run "$SCAN" --base origin/main --github "$BATS_TEST_TMPDIR/ci"
  [ "$status" -eq 2 ]
  expect 'base ref origin/main not found; fetch it first'
}

@test "--base leaves the checkout, branches and worktrees alone, and removes its temp files" {
  git -C "$R" checkout -q -b feature
  touch "$R/src/New.dll"
  commit
  edit "$ISS" 's/\\Release\\/\\Debug\\/'
  before="$(git -C "$R" status --porcelain; git -C "$R" branch; git -C "$R" worktree list; git -C "$R" stash list)"
  mkdir "$BATS_TEST_TMPDIR/tmp"
  TMPDIR="$BATS_TEST_TMPDIR/tmp" run "$SCAN" --base main "$R"
  [ "$status" -eq 1 ]
  after="$(git -C "$R" status --porcelain; git -C "$R" branch; git -C "$R" worktree list; git -C "$R" stash list)"
  [ "$before" = "$after" ]
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/tmp")" ]
}

@test "an inherited CHECKOUT variable never makes the scan write to the checkout" {
  git -C "$R" checkout -q -b feature
  printf '<!-- staged -->\n' >>"$CSPROJ"
  git -C "$R" add "src/Magic Harvest.csproj"
  printf '<!-- unstaged -->\n' >>"$CSPROJ"
  edit "$ISS" 's/\\Release\\/\\Debug\\/'
  state() { cat "$CSPROJ" "$ISS"; git -C "$R" status --porcelain; git -C "$R" diff; }
  before="$(state)"

  CHECKOUT=1 run "$SCAN" "$R"
  [[ "$output" == *"installer-debug-build"* ]]
  [ "$(state)" = "$before" ]

  CHECKOUT=1 run "$SCAN" --base main "$R"
  [[ "$output" == *"new: deploy/installer/Magic Harvest 1.iss:3: installer-debug-build"* ]]
  [ "$(state)" = "$before" ]
}

@test "with no DIR, the scan covers the git root of the current directory" {
  touch "$R/src/lib/x.dll"
  commit -f
  cd "$R/deploy/installer"
  run "$SCAN"
  expect 'src/lib/x.dll:1: committed-dll: DLL is committed; download or restore it at build time instead'
}

@test "a scan that cannot list the repo's files exits 2, not 0" {
  printf 'not an index' >"$R/.git/index"
  run "$SCAN" "$R"
  [ "$status" -eq 2 ]
}

@test "usage errors exit 2" {
  run "$SCAN" --max
  [ "$status" -eq 2 ]
  run "$SCAN" --max two "$R"
  [ "$status" -eq 2 ]
  run "$SCAN" --nosuch "$R"
  [ "$status" -eq 2 ]
}
