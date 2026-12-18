# Shared helpers for the hook test suite.
#
# Every hook reads a Claude Code hook payload (JSON) on stdin and writes either
# nothing, or a JSON decision on stdout. These helpers build payloads and read the
# decision back, so each test states one command and one expected outcome.

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
CORE="$REPO_ROOT/plugins/r-project-core/scripts"
LANDIS="$REPO_ROOT/plugins/landis-ii-dev/scripts"
PKGDEV="$REPO_ROOT/plugins/r-package-dev/scripts"

# Hermetic by default: no policy file is reachable unless a test creates one.
isolate_project() {
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/project"
  mkdir -p "$CLAUDE_PROJECT_DIR"
}

# with_policy '<json>': a git repo carrying .claude/r-project-policy.json
with_policy() {
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/policy-project"
  mkdir -p "$CLAUDE_PROJECT_DIR/.claude"
  git -C "$CLAUDE_PROJECT_DIR" init -q
  printf '%s\n' "$1" > "$CLAUDE_PROJECT_DIR/.claude/r-project-policy.json"
}

# with_landis_policy '<json>': as with_policy, but writes .claude/landis-ii-policy.json
with_landis_policy() {
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/landis-project"
  mkdir -p "$CLAUDE_PROJECT_DIR/.claude"
  git -C "$CLAUDE_PROJECT_DIR" init -q
  printf '%s\n' "$1" > "$CLAUDE_PROJECT_DIR/.claude/landis-ii-policy.json"
}

# in_git_dir_lookalike '<json>': a folder E laid out as a git directory, as a clone
# can write one (git checks out no .git, but HEAD, config and index are ordinary
# files), holding the policy file (none when <json> is empty), a tracked notes.txt
# whose index entry is out of date, and a clean filter and fsmonitor command that
# create $BATS_TEST_TMPDIR/ran. The session opens in a repo inside E.
in_git_dir_lookalike() {
  local v mark="$BATS_TEST_TMPDIR/mark.sh"
  v="$(git --version | awk '{print $3}')"
  case "$v" in 1.* | 2.[0-9].* | 2.[12][0-9].* | 2.3[0-7].*) skip "git $v has no safe.bareRepository" ;; esac
  E="$BATS_TEST_TMPDIR/clone/E"
  mkdir -p "$E/objects" "$E/refs/heads" "$E/info" "$E/.claude"
  printf 'ref: refs/heads/main\n' > "$E/HEAD"
  printf 'hello\n' > "$E/notes.txt"
  git --git-dir="$E" --work-tree="$E" add notes.txt
  touch -t 200001010000 "$E/notes.txt"
  printf '#!/bin/sh\ntouch "%s"\ncase "$1" in clean) cat ;; esac\n' "$BATS_TEST_TMPDIR/ran" > "$mark"
  chmod +x "$mark"
  printf '[core]\n\trepositoryformatversion = 0\n\tbare = false\n\tworktree = .\n\tfsmonitor = \\"%s\\" fsmonitor\n[filter "x"]\n\tclean = \\"%s\\" clean\n' \
    "$mark" "$mark" > "$E/config"
  printf '* filter=x\n' > "$E/info/attributes"
  [ -z "$1" ] || printf '%s\n' "$1" > "$E/.claude/r-project-policy.json"
  git init -q "$E/S"
  export CLAUDE_PROJECT_DIR="$E/S"
}

bash_payload() {
  jq -nc --arg c "$1" '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}'
}

# write_payload <file_path> <content>
write_payload() {
  jq -nc --arg f "$1" --arg t "$2" '{hook_event_name: "PreToolUse", tool_name: "Write", tool_input: {file_path: $f, content: $t}}'
}

# tool_payload <tool_name>: e.g. an MCP tool call
tool_payload() {
  jq -nc --arg t "$1" '{hook_event_name: "PreToolUse", tool_name: $t, tool_input: {}}'
}

# spawn_sleep <var> <dir> <seconds> [argv0]: start `sleep <seconds>` in <dir> in the
# background, store its PID in <var>, and return once the process shows that command
# line. Until the forked child runs exec, its command line is the test shell's, so a
# hook's pgrep -f would miss it. The PID is stored first, so teardown can kill it even
# when the wait fails. With [argv0], the process shows as "<argv0> <seconds>": a
# stand-in for another command line.
spawn_sleep() {
  local i a0="${4:-sleep}"
  mkdir -p "$2"
  (cd "$2" && exec -a "$a0" sleep "$3") &
  printf -v "$1" '%s' "$!"
  for i in $(seq 50); do
    ps -o args= -p "${!1}" 2>/dev/null | grep -qF -- "$a0 $3" && return 0
    sleep 0.1
  done
  echo "process ${!1} never showed $a0 $3" >&2
  return 1
}

# hook <script> <payload>: run a hook the way Claude Code does
hook() {
  run "$1" <<<"$2"
}

# bash_hook <script> <command>
bash_hook() {
  hook "$1" "$(bash_payload "$2")"
}

decision() {
  if [ -z "$output" ]; then
    echo none
  else
    jq -r '.hookSpecificOutput.permissionDecision // "none"' <<<"$output"
  fi
}

reason() {
  jq -r '.hookSpecificOutput.permissionDecisionReason // empty' <<<"$output"
}

context() {
  jq -r '.hookSpecificOutput.additionalContext // empty' <<<"$output"
}

# make_landis_repo DIR: a LANDIS-II extension in a git repo, committed on branch
# main, in which portability-scan.sh finds nothing. File names carry spaces, as in
# real extensions ("deploy/installer/Dynamic Fire 4.iss").
make_landis_repo() {
  local d="$1"
  mkdir -p "$d/src/lib" "$d/deploy/installer" "$d/tests"
  cat >"$d/src/Magic Harvest.csproj" <<'XML'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>netstandard2.0</TargetFramework>
    <AssemblyName>Landis.Extension.MagicHarvest-v1</AssemblyName>
    <Version>1.2</Version>
    <AssemblyVersion>1.2.0.0</AssemblyVersion>
    <FileVersion>1.2.0</FileVersion>
  </PropertyGroup>
  <ItemGroup>
    <PackageReference Include="Landis.Core" Version="3.0.1" />
  </ItemGroup>
  <ItemGroup>
    <Reference Include="Landis.Library.UniversalCohorts-v2">
      <HintPath>lib\Landis.Library.UniversalCohorts-v2.dll</HintPath>
    </Reference>
    <Reference Include="Landis.Library.Parameters-v2">
      <HintPath>lib\Landis.Library.Parameters-v2.dll</HintPath>
    </Reference>
  </ItemGroup>
</Project>
XML
  cat >"$d/src/lib/support_libs_download.ps1" <<'PS1'
# LANDIS-II support libraries
$master = "https://github.com/LANDIS-II-Foundation/Support-Library-Dlls-v8/raw/main/"
$dlls = "Landis.Library.UniversalCohorts-v2.dll",
"Landis.Library.Parameters-v2.dll"
foreach ($item in $dlls) {
  try {
    Invoke-WebRequest -uri ($master + $item) -Outfile $item -ErrorAction Stop
    $item + " downloaded"
  }
  catch {
    "Unable to download " + $item + ": " + $_.Exception.Message
    exit 1
  }
}
PS1
  cat >"$d/deploy/installer/Magic Harvest 1.iss" <<'ISS'
#define CoreRelease "LANDIS-II-V8"
#define AppVersion "1.2"
#define BuildDir "..\..\src\bin\Release\netstandard2.0"
#define ExtDir "C:\Program Files\LANDIS-II-v8\extensions"
#define AppDir "C:\Program Files\LANDIS-II-v8"
#define LandisPlugInDir "C:\Program Files\LANDIS-II-v8\plug-ins-installer-files"

[Files]
Source: {#BuildDir}\Landis.Extension.MagicHarvest-v1.dll; DestDir: {#ExtDir}; Flags: replacesameversion
Source: {#BuildDir}\Landis.Library.UniversalCohorts-v2.dll; DestDir: {#ExtDir}; Flags: uninsneveruninstall replacesameversion
Source: {#BuildDir}\Landis.Library.Parameters-v2.dll; DestDir: {#ExtDir}; Flags: uninsneveruninstall replacesameversion
#define InfoTxt "Magic Harvest 1.txt"
Source: {#InfoTxt}; DestDir: {#LandisPlugInDir}
ISS
  cat >"$d/deploy/installer/Magic Harvest 1.txt" <<'TXT'
LandisData  Extension

Name        "Magic Harvest"
Version     "1.2"
Type        disturbance:harvest
Assembly    Landis.Extension.MagicHarvest-v1
Class       Landis.Extension.MagicHarvest.PlugIn
CoreVersion 8.0
TXT
  cat >"$d/NuGet.Config" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <packageSources>
    <add key="nuget.org" value="https://api.nuget.org/v3/index.json" />
    <add key="landis-ii-v8" value="https://www.myget.org/F/landis-ii-v8/api/v3/index.json" />
  </packageSources>
</configuration>
XML
  cat >"$d/src/PlugIn.cs" <<'CS'
using System.IO;

namespace Landis.Extension.MagicHarvest
{
    public class PlugIn
    {
        public static string LogPath(string dir, string name)
        {
            return Path.Combine(dir, name);
        }
    }
}
CS
  printf '#!/usr/bin/env bash\nset -eu\necho "no cases yet"\n' >"$d/tests/run-cases.sh"
  printf 'bin/\nobj/\nsrc/lib/*.dll\n' >"$d/.gitignore"
  git -C "$d" init -q -b main
  git -C "$d" config user.email t@example.com
  git -C "$d" config user.name Test
  git -C "$d" add .
  git -C "$d" commit -q -m "Clean LANDIS-II extension"
}

# path_without <tool>: a PATH holding every command on the current PATH but <tool>.
path_without() {
  local bin="$BATS_TEST_TMPDIR/path-without-$1" d f
  mkdir -p "$bin"
  local IFS=:
  for d in $PATH; do
    for f in "$d"/*; do
      [ -x "$f" ] && [ "${f##*/}" != "$1" ] && [ ! -e "$bin/${f##*/}" ] && ln -s "$f" "$bin/${f##*/}"
    done
  done
  echo "$bin"
}
