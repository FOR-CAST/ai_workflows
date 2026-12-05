# CI reference for a LANDIS-II extension or library

What the CI PR adds to the repo, and nothing else. Each block below starts
with the path it goes to. Change the lines marked `EDIT`; leave the rest.

| File | What it does |
| --- | --- |
| `.github/workflows/ci.yml` | Builds on Linux and runs the cases in the LANDIS-II image; scans for portability problems; builds, installs and runs the Windows installer. A comma-decimal locale run is there, off until the core reads such a locale. |
| `.github/dependabot.yml` | Keeps the action versions current. |
| `.github/scripts/portability-scan.sh` | The scan the workflow runs. |

The workflow runs the cases with `run-cases.ps1`, which the baseline-case PR
adds ([cases.md](cases.md)). Until that PR is merged, the case steps print a
notice and pass, so the CI PR can be merged first.

## (a) The workflow

On a first-time contributor's PR, upstream workflows wait for a maintainer's
approval, so link the runs on the contributor's own copy of the repo in the PR.
The "Run workflow" button appears once the workflow is on the default branch.

```yaml
# .github/workflows/ci.yml
#
# CI for a LANDIS-II extension or library. Change the lines marked EDIT.
#
# - linux: builds from a clean checkout with the repo's download script, runs
#   every case in the LANDIS-II image (:latest, digest printed), then again
#   under a comma-decimal locale if LOCALE_CHECK is on, and uploads the outputs.
# - portability: .github/scripts/portability-scan.sh. On a pull request, a
#   finding it adds fails the job; one already on the base branch is a warning.
# - windows: builds the installer, installs LANDIS-II and the installer, runs
#   the same cases with the installed console, and uploads the installer as
#   <extension>-pr<N>-<sha7>-setup.exe.
# - By hand (Actions, CI, "Run workflow"): merges the listed pull requests onto
#   the base branch, in order, and builds one installer from them.
#
# Actions are pinned by major version; Dependabot (.github/dependabot.yml)
# keeps them current.
name: CI

on:
  push:
    branches: [master]                  # EDIT: the default branch
    paths-ignore: ["docs/**", "**.md"]
  pull_request:
    paths-ignore: ["docs/**", "**.md"]
  workflow_dispatch:
    inputs:
      prs:
        description: "Pull request numbers to merge, in order, separated by spaces (e.g. 18 19 20). Empty: the base branch alone."
        required: false
        default: ""
        type: string
      base:
        description: "The branch to build, or to merge the pull requests onto"
        required: false
        default: master                 # EDIT: the default branch
        type: string

permissions:
  contents: read

env:
  EXTENSION: my-extension               # EDIT: short name for the installer and artifacts
  CSPROJ: src/my-extension.csproj       # EDIT: the extension's or library's project
  LIB_DIR: src/lib                      # EDIT: the folder the download script fills
  CASES_DIR: testing/cases              # EDIT: the folder holding run-cases.ps1 and the cases
  LANDIS_IMAGE: ghcr.io/landis-ii-foundation/landis-ii-v8-uclv2-release:latest
  CORE_MSI: https://github.com/LANDIS-II-Foundation/Core-Model-v8/raw/master/deploy/installer/en-us/LANDIS-II-8.0-setup64.msi
  # EDIT: the installers of the other extensions the cases use (a succession
  # extension, output extensions), as URLs separated by spaces, %20 for a space.
  OTHER_INSTALLERS: ""
  # EDIT: "true" runs the cases again under a comma-decimal locale. Off by
  # default: under that locale the LANDIS-II v8 console warns, and the core
  # stops reading the species file ("0.5 is not between 0 and 1.0") before any
  # extension runs. Turn it on once the core reads such a locale.
  LOCALE_CHECK: "false"

jobs:
  linux:
    name: Linux build and cases
    if: github.event_name != 'workflow_dispatch'
    runs-on: ubuntu-24.04
    timeout-minutes: 60
    steps:
      - uses: actions/checkout@v7
        with:
          persist-credentials: false

      - uses: actions/setup-dotnet@v6
        with:
          dotnet-version: "8.0.x"

      # The repo's own script, so CI tests the documented build. It must exit
      # non-zero and name the file when a download fails.
      - name: Download the support libraries
        shell: pwsh
        working-directory: ${{ env.LIB_DIR }}
        run: ./support_libs_download.ps1    # EDIT: the repo's download script

      - name: Check that every HintPath target exists
        run: |
          status=0
          while IFS= read -r proj; do
            dir=$(dirname "$proj")
            while IFS= read -r hint; do
              f="$dir/${hint//\\//}"
              if [ -s "$f" ]; then
                echo "found: $f"
              else
                echo "::error file=$proj::HintPath target missing: $hint"
                status=1
              fi
            done < <(tr -d '\r' <"$proj" | sed -n 's:.*<HintPath>\(.*\)</HintPath>.*:\1:p')
          done < <(git ls-files '*.csproj' ':!deploy/past-releases/')
          exit "$status"

      - name: Build
        run: |
          dotnet build "$CSPROJ" -c Release -o "$RUNNER_TEMP/build"
          asm=$(tr -d '\r' <"$CSPROJ" | sed -n 's:.*<AssemblyName>\(.*\)</AssemblyName>.*:\1:p' | head -n 1)
          asm=${asm:-$(basename "$CSPROJ" .csproj)}
          test -s "$RUNNER_TEMP/build/$asm.dll" || { echo "::error::the build wrote no $asm.dll"; exit 1; }
          echo "ASSEMBLY=$asm" >>"$GITHUB_ENV"

      # Each case runs with the image's console, with this build copied over the
      # image's copy of the extension. An extension the image does not ship
      # must also be registered in the container first:
      # dotnet "$LANDIS_EXT_TOOL" add "<its registration .txt>".
      - name: Run the cases in the LANDIS-II image
        run: |
          if [ ! -f "$CASES_DIR/run-cases.ps1" ]; then
            echo "::notice::no $CASES_DIR/run-cases.ps1 yet, so no cases to run"
            exit 0
          fi
          docker pull -q "$LANDIS_IMAGE"
          echo "image: $(docker inspect --format '{{index .RepoDigests 0}}' "$LANDIS_IMAGE")"
          cat >"$RUNNER_TEMP/landis-in-image" <<'EOF'
          #!/usr/bin/env bash
          # landis-in-image <scenario>: the image's console, run in this folder
          loc=${CASE_LOCALE:-C.UTF-8}
          exec docker run --rm -e ASSEMBLY -e LC_ALL="$loc" -e LANG="$loc" \
            -v "$PWD:/case" -v "$RUNNER_TEMP/build:/build:ro" -w /case "$LANDIS_IMAGE" \
            bash -c 'rel=$(dirname "$LANDIS_CONSOLE")
              for d in "$rel" "${rel%/*}/extensions"; do
                if [ -d "$d" ]; then cp "/build/$ASSEMBLY.dll" "$d/"; fi
              done
              dotnet "$LANDIS_CONSOLE" "$@"' landis "$@"
          EOF
          chmod +x "$RUNNER_TEMP/landis-in-image"
          pwsh -NoProfile -File "$CASES_DIR/run-cases.ps1" \
            -Console "$RUNNER_TEMP/landis-in-image" -Out "$RUNNER_TEMP/out/linux"

      # Under a comma-decimal locale, a parser that follows the culture reads
      # "0.5" as 5. Same cases, same expected outputs. See LOCALE_CHECK.
      - name: Run the cases under a comma-decimal locale
        if: env.LOCALE_CHECK == 'true'
        env:
          CASE_LOCALE: de_DE.UTF-8
        run: |
          if [ ! -f "$CASES_DIR/run-cases.ps1" ]; then exit 0; fi
          pwsh -NoProfile -File "$CASES_DIR/run-cases.ps1" \
            -Console "$RUNNER_TEMP/landis-in-image" -Out "$RUNNER_TEMP/out/locale"

      - name: Upload the outputs
        if: always()
        uses: actions/upload-artifact@v7
        with:
          name: ${{ env.EXTENSION }}-cases-linux
          path: ${{ runner.temp }}/out
          if-no-files-found: warn

  portability:
    name: Portability scan
    if: github.event_name != 'workflow_dispatch'
    runs-on: ubuntu-24.04
    timeout-minutes: 10
    steps:
      # The whole history, so the base branch is there to compare with.
      - uses: actions/checkout@v7
        with:
          fetch-depth: 0
          persist-credentials: false

      # The base branch name goes through env, not into the script text.
      - name: Scan, failing on findings this pull request adds
        if: github.event_name == 'pull_request'
        env:
          BASE_REF: ${{ github.base_ref }}
        run: bash .github/scripts/portability-scan.sh --base "origin/$BASE_REF" --github

      - name: Scan (every finding a warning)
        if: github.event_name != 'pull_request'
        run: bash .github/scripts/portability-scan.sh --github

  windows:
    name: Windows installer and cases
    runs-on: windows-2022                 # has Inno Setup 6 and the .NET 8 SDK
    timeout-minutes: 60
    defaults:
      run:
        shell: pwsh
    steps:
      - uses: actions/checkout@v7
        with:
          ref: ${{ github.event_name == 'workflow_dispatch' && inputs.base || '' }}
          fetch-depth: 0
          persist-credentials: false

      # A pull request is built merged onto its base. By hand, the listed pull
      # requests are merged onto the base in order; the run stops at one that
      # cannot be fetched or does not merge cleanly.
      - name: Merge the requested pull requests
        env:
          PRS: ${{ inputs.prs }}
          BASE: ${{ inputs.base }}
          PR_NUMBER: ${{ github.event.pull_request.number }}
          PR_HEAD: ${{ github.event.pull_request.head.sha }}
        run: |
          $out = Join-Path $env:RUNNER_TEMP "installer"
          New-Item -ItemType Directory -Force $out | Out-Null
          $info = Join-Path $out "BUILD-INFO.txt"
          "event:  $env:GITHUB_EVENT_NAME" | Set-Content $info
          if ($env:GITHUB_EVENT_NAME -eq "pull_request") {
            "pull request #$env:PR_NUMBER at $env:PR_HEAD, merged onto its base" | Add-Content $info
            $label = "pr$env:PR_NUMBER-" + $env:PR_HEAD.Substring(0, 7)
          } elseif ($env:GITHUB_EVENT_NAME -eq "workflow_dispatch") {
            $base = git rev-parse HEAD
            "base:   $env:BASE at $base" | Add-Content $info
            git config user.name "ci"
            git config user.email "ci@users.noreply.github.com"
            $nums = @($env:PRS -split "[,\s]+" | Where-Object { $_ })
            foreach ($n in $nums) {
              if ($n -notmatch "^\d+$") { throw "not a pull request number: '$n'" }
              git fetch --no-tags origin "pull/$n/head"
              if ($LASTEXITCODE -ne 0) { throw "cannot fetch pull request #$n" }
              "merged: #$n at $(git rev-parse FETCH_HEAD)" | Add-Content $info
              git merge --no-ff --no-edit -m "Merge pull request #$n" FETCH_HEAD
              if ($LASTEXITCODE -ne 0) { throw "pull request #$n does not merge cleanly onto $env:BASE and the ones before it" }
            }
            $what = if ($nums.Count -gt 0) { "pr" + ($nums -join "-") } else { $env:BASE -replace "[^A-Za-z0-9._-]", "-" }
            $label = "$what-" + $base.Substring(0, 7)
          } else {
            $label = ($env:GITHUB_REF_NAME -replace "[^A-Za-z0-9._-]", "-") + "-" + $env:GITHUB_SHA.Substring(0, 7)
          }
          "built:  $(git rev-parse HEAD)" | Add-Content $info
          "LABEL=$label" | Add-Content $env:GITHUB_ENV

      - uses: actions/setup-dotnet@v6
        with:
          dotnet-version: "8.0.x"

      - name: Download the support libraries
        working-directory: ${{ env.LIB_DIR }}
        run: ./support_libs_download.ps1    # EDIT: the repo's download script

      # The installer packs the folder BuildDir names in the .iss
      # (...\bin\<configuration>\...), so build that configuration.
      - name: Build
        run: |
          $iss = @(Get-ChildItem deploy/installer/*.iss)    # EDIT if the .iss is elsewhere
          if ($iss.Count -ne 1) { throw "expected one .iss in deploy/installer, found $($iss.Count)" }
          $text = Get-Content -Raw $iss[0].FullName
          $config = if ($text -match '#define\s+BuildDir\s+"[^"]*\\bin\\(\w+)\\') { $Matches[1] } else { "Release" }
          dotnet build $env:CSPROJ -c $config
          if ($LASTEXITCODE -ne 0) { throw "dotnet build failed" }
          "ISS=$($iss[0].FullName)" | Add-Content $env:GITHUB_ENV

      - name: Build the installer
        run: |
          $iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
          if (-not (Test-Path $iscc)) { $iscc = (Get-Command iscc -ErrorAction Stop).Source }
          $out = Join-Path $env:RUNNER_TEMP "installer"
          & $iscc "/O$out" $env:ISS
          if ($LASTEXITCODE -ne 0) { throw "ISCC failed" }
          $exe = @(Get-ChildItem $out -Filter *.exe)
          if ($exe.Count -ne 1) { throw "expected one installer, found $($exe.Count)" }
          Rename-Item $exe[0].FullName "$env:EXTENSION-$env:LABEL-setup.exe"
          $files = @(Get-ChildItem $out -File)
          $files | ForEach-Object {
            "{0}  {1}" -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower(), $_.Name
          } | Tee-Object -FilePath (Join-Path $out "SHA256SUMS.txt")

      - name: Upload the installer
        uses: actions/upload-artifact@v7
        with:
          name: ${{ env.EXTENSION }}-${{ env.LABEL }}-setup
          path: ${{ runner.temp }}/installer
          if-no-files-found: error

      # LANDIS-II v8 from the Foundation's installer. It puts its commands
      # folder on PATH for new sessions only, so later steps name it in full.
      - name: Install LANDIS-II
        run: |
          $msi = Join-Path $env:RUNNER_TEMP "landis-ii.msi"
          Invoke-WebRequest $env:CORE_MSI -OutFile $msi
          "LANDIS-II installer sha256: $((Get-FileHash $msi -Algorithm SHA256).Hash.ToLower())"
          $p = Start-Process msiexec.exe -ArgumentList "/i", "`"$msi`"", "/qn", "/norestart" -Wait -PassThru
          if ($p.ExitCode -notin 0, 3010) { throw "the LANDIS-II installer exited with $($p.ExitCode)" }
          $console = Join-Path $env:ProgramFiles "LANDIS-II-v8\commands\landis-ii-8.cmd"
          if (-not (Test-Path $console)) { throw "no $console after the install" }
          "LANDIS_CMD=$console" | Add-Content $env:GITHUB_ENV

      - name: Install the other extensions the cases use
        if: env.OTHER_INSTALLERS != ''
        run: |
          foreach ($url in @($env:OTHER_INSTALLERS -split "\s+" | Where-Object { $_ })) {
            $f = Join-Path $env:RUNNER_TEMP ([IO.Path]::GetFileName(([uri]$url).LocalPath))
            Invoke-WebRequest $url -OutFile $f
            $p = Start-Process $f -ArgumentList "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART" -Wait -PassThru
            if ($p.ExitCode -ne 0) { throw "$url exited with $($p.ExitCode)" }
          }

      - name: Install this build
        run: |
          $setup = Join-Path $env:RUNNER_TEMP "installer\$env:EXTENSION-$env:LABEL-setup.exe"
          $p = Start-Process $setup -ArgumentList "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART" -Wait -PassThru
          if ($p.ExitCode -ne 0) { throw "the installer exited with $($p.ExitCode)" }

      - name: Run the cases with the installed console
        run: |
          $runner = Join-Path $env:CASES_DIR "run-cases.ps1"
          if (-not (Test-Path $runner)) { "::notice::no $runner yet, so no cases to run"; exit 0 }
          & $runner -Console $env:LANDIS_CMD -Out (Join-Path $env:RUNNER_TEMP "out\windows")

      - name: Upload the outputs
        if: always()
        uses: actions/upload-artifact@v7
        with:
          name: ${{ env.EXTENSION }}-cases-windows
          path: ${{ runner.temp }}/out
          if-no-files-found: warn
```

## Dependabot

```yaml
# .github/dependabot.yml
version: 2
updates:
  - package-ecosystem: github-actions
    directory: /
    schedule:
      interval: weekly
```

## (b) The portability scan

Save the lines between the two marker lines as
`.github/scripts/portability-scan.sh`. It checks items (a) and (d) of the
minimum standard: HintPaths, install-folder outputs, committed DLLs, the
download script, NuGet feeds, the installer's build and DLLs, version fields,
`"\\"` paths and CRLF in shell scripts. It needs bash, git and POSIX tools, so
it also runs in Git Bash on Windows. With `--base REF`, a finding that is not
also at REF is new: `--github` prints it as an error, and the exit status is 1.
Every other finding is a warning, and the exit status is 0.

```bash
# >>> portability-scan.sh
#!/usr/bin/env bash
# Portability scan for a LANDIS-II extension or library repo: the build and
# release defects that stop it building anywhere but its author's machine.
#
# Usage: portability-scan.sh [--base REF] [--github] [--max N] [DIR]
#   DIR       a path in the repo to scan; the default is the current directory.
#   --base    also scan REF. A finding whose kind, path and message also occur at
#             REF is "existing"; the rest are "new". Exit 1 if any are new.
#   --github  print GitHub annotations: ::error for new findings, ::warning for
#             existing ones (and for every finding without --base).
#   --max N   print N lines at most, then "... and K more".
#
# Prints "<path>:<line>: <kind>: <message>" per finding, sorted; with --base and
# no --github, each line starts "new: " or "existing: ". Exit 2 on a usage error
# or an unknown REF.
#
# Reads git-tracked files only, not deploy/past-releases/, and strips CRs and
# byte-order marks before matching. Needs only bash 3.2+, git and POSIX tools, so
# it runs on Linux, macOS and Git Bash on Windows.
set -u
export LC_ALL=C

usage() {
  echo "usage: portability-scan.sh [--base REF] [--github] [--max N] [DIR]" >&2
  exit 2
}

base='' github='' max='' dir=. tmp=''
while [ $# -gt 0 ]; do
  case $1 in
    --base) [ $# -ge 2 ] || usage; base=$2; shift 2 ;;
    --github) github=1; shift ;;
    --max)
      [ $# -ge 2 ] || usage
      case $2 in '' | *[!0-9]*) usage ;; esac
      max=$2; shift 2 ;;
    -*) usage ;;
    *) dir=$1; shift ;;
  esac
done
REPO=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) ||
  { echo "not in a git repository: $dir" >&2; exit 2; }

CR=$(printf '\r')
TAB=$(printf '\t')
BOM=$(printf '\357\273\277')
NL='
'
## A drive letter (not the "s:/" of "https://"), or an install folder.
RE_DRIVE='(^|[^[:alnum:]])[A-Za-z]:[\/]'
RE_MACHINE="$RE_DRIVE|[Pp]rogram ?[Ff]iles"
RE_HINT_ABS="$RE_MACHINE|"'%[A-Za-z_][A-Za-z0-9_]*%|\$\([Uu][Ss][Ee][Rr][Pp][Rr][Oo][Ff][Ii][Ll][Ee]\)'
RE_PROP='<(AssemblyName|Version|AssemblyVersion|FileVersion|OutputPath)>([^<]*)</'
RE_HINT='<HintPath>([^<]*)</HintPath>'
RE_PKG='<PackageReference[^>]*Include="[Ll]andis\.'
RE_TARGET='<Target([[:space:]>]|$)'
RE_TASK='<(Exec|Copy)([[:space:]/>]|$)'
RE_EVENT='<(PostBuildEvent|PreBuildEvent)>'
RE_TASK_END='/>|</(Exec|Copy|PostBuildEvent|PreBuildEvent)>'
RE_DLL_LIT="[\"'][^\"']*\\.dll[\"']"
RE_CATCH='(^|[^[:alnum:]_])catch([^[:alnum:]_]|$)'
RE_STOP='(^|[^[:alnum:]_])(exit[[:space:]]+([1-9]|\$)|throw([^[:alnum:]_]|$))'
RE_FEED='<add[^>]*landis-ii-v[0-9]+'
RE_BUILDDIR='^[[:space:]]*#define[[:space:]]+BuildDir([[:space:]]|$)'
RE_SOURCE='^[[:space:]]*[Ss]ource:'
RE_DEBUG='[\/][Dd]ebug([\/"]|$)'
RE_SHIP_ALL='\{#BuildDir\}[\/]\*(\.dll)?[[:space:]]*;'
RE_APPVER='^[[:space:]]*#define[[:space:]]+AppVersion[[:space:]]+"([^"]*)"'
RE_TXT_ASM='^[[:space:]]*Assembly[[:space:]]+"?([^"[:space:]]+)'
RE_TXT_VER='^[[:space:]]*Version[[:space:]]+"?([^"[:space:]]+)'
RE_ZERO='^(.+)\.0+$'
RE_CONCAT='\+[[:space:]]*"\\\\"|"\\\\"[[:space:]]*\+'

# text FILE: FILE without CRs or a leading byte-order mark
text() {
  tr -d '\r' <"$1" | sed "1s/^$BOM//"
}

# emit PATH LINE KIND MESSAGE: one finding, tab-separated
emit() {
  printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "${4//$TAB/ }"
}

# trim VAR STRING: STRING without leading or trailing white space, into VAR
trim() {
  local s=$2
  s=${s#"${s%%[![:space:]]*}"}
  s=${s%"${s##*[![:space:]]}"}
  printf -v "$1" '%s' "$s"
}

# resolve DIR PATH: PATH (/-separated) taken from DIR, normalised, into RESOLVED.
# Fails if it climbs out of the repo.
resolve() {
  local out=$1 rest=$2/ part
  while [ -n "$rest" ]; do
    part=${rest%%/*}
    rest=${rest#*/}
    case $part in
      '' | .) ;;
      ..)
        [ -n "$out" ] || return 1
        case $out in */*) out=${out%/*} ;; *) out='' ;; esac
        ;;
      *) out=${out:+$out/}$part ;;
    esac
  done
  RESOLVED=$out
}

# machine CSPROJ LINE WHAT TEXT VALUE: build-writes-install-dir if VALUE has a
# machine path
machine() {
  local t
  [[ $5 =~ $RE_MACHINE ]] || return 0
  trim t "$4"
  emit "$1" "$2" build-writes-install-dir "$3 uses a machine path: $t"
}

# hint CSPROJ LINE DIR HINTPATH: the two HintPath kinds
hint() {
  local p=${4//\\//} rd rn i=0
  ## other MSBuild properties ($(SolutionDir) ...) cannot be resolved here
  case $p in *\$\(*) [[ $p =~ $RE_HINT_ABS ]] || return 0 ;; esac
  if [[ $p == /* ]] || [[ $p =~ $RE_HINT_ABS ]] || ! resolve "$3" "$p"; then
    emit "$1" "$2" hintpath-absolute "HintPath $4 is outside the repo"
    return
  fi
  case $RESOLVED in */*) rd=${RESOLVED%/*} ;; *) rd='' ;; esac
  rn=${RESOLVED##*/}
  while [ "$i" -lt "${#dl[@]}" ]; do
    if [ "${dl_dir[i]}" = "$rd" ]; then
      case ${dl_names[i]} in
        *"$NL$rn$NL"*) ;;
        *) emit "$1" "$2" hintpath-not-downloaded "HintPath $4: ${dl[i]} does not download $rn" ;;
      esac
    fi
    i=$((i + 1))
  done
}

# vadd LABEL VALUE: add "LABEL VALUE" to part, and count VALUE, without
# trailing .0 components, among the distinct versions seen
vadd() {
  local s=$2
  case $s in '' | *\$\(* | *\**) return ;; esac
  part="$part, $1 $s"
  while [[ $s =~ $RE_ZERO ]]; do s=${BASH_REMATCH[1]}; done
  case $seen in
    *"$NL$s$NL"*) ;;
    *) seen=$seen$s$NL distinct=$((distinct + 1)) ;;
  esac
}

# scan ROOT [checkout]: the findings, one tab-separated line each, for the files
# git lists (from GIT_INDEX_FILE, when set) with their contents under ROOT. With
# "checkout" (--base only), first check the files the scan reads out of that index
# into ROOT, which must be the mktemp tree.
scan() {
  local root=$1 checkout=${2:-} f d b n line t k a al v vl hp asm got ver av fv pkg pg target task
  local feed='' ship=''
  local src=$NL body names lit
  csproj=() ps1=() cs=() sh=() dll=() iss=() txt=() nuget=()
  dl=() dl_dir=() dl_names=() dn_name=() dn_file=() dn_line=()
  cp_file=() cp_asm=() cp_ver=() cp_av=() cp_fv=() iss_file=() iss_ver=() iss_body=()

  while IFS= read -r -d '' f; do
    case $f in
      deploy/past-releases/*) ;;
      *.[Cc][Ss][Pp][Rr][Oo][Jj]) csproj+=("$f") ;;
      *.[Pp][Ss]1) ps1+=("$f") ;;
      *.[Cc][Ss]) cs+=("$f") ;;
      *.[Ss][Hh]) sh+=("$f") ;;
      deploy/*.[Dd][Ll][Ll]) ;;
      *.[Dd][Ll][Ll]) dll+=("$f") ;;
      deploy/installer/*.[Ii][Ss][Ss]) iss+=("$f") ;;
      deploy/installer/*.[Tt][Xx][Tt]) txt+=("$f") ;;
      [Nn][Uu][Gg][Ee][Tt].[Cc][Oo][Nn][Ff][Ii][Gg] | */[Nn][Uu][Gg][Ee][Tt].[Cc][Oo][Nn][Ff][Ii][Gg]) nuget+=("$f") ;;
    esac
  done < <(git -C "$REPO" ls-files -z)

  if [ -n "$checkout" ]; then
    { [ -n "$tmp" ] && [ "$root" = "$tmp/tree" ]; } || return 2
    set -- ${csproj[@]+"${csproj[@]}"} ${ps1[@]+"${ps1[@]}"} ${cs[@]+"${cs[@]}"} \
      ${iss[@]+"${iss[@]}"} ${txt[@]+"${txt[@]}"} ${nuget[@]+"${nuget[@]}"}
    [ $# -eq 0 ] || printf '%s\0' "$@" |
      git -C "$REPO" checkout-index -f -z --stdin --prefix="$tmp/tree/" || return 2
  fi

  ## NuGet feed
  for f in ${nuget[@]+"${nuget[@]}"}; do
    [ -f "$root/$f" ] || continue
    body=$(text "$root/$f" | tr '\n' ' ')
    grep -qiE "$RE_FEED" <<<"$body" && feed=1
  done

  ## download scripts: a tracked .ps1 that calls Invoke-WebRequest
  for f in ${ps1[@]+"${ps1[@]}"}; do
    [ -f "$root/$f" ] || continue
    body=$(text "$root/$f" | sed -E 's/^[[:space:]]*#.*//')
    grep -qi 'Invoke-WebRequest' <<<"$body" || continue
    k=${#dl[@]}
    dl[k]=$f
    case $f in */*) dl_dir[k]=${f%/*} ;; *) dl_dir[k]='' ;; esac
    names=$NL
    while IFS= read -r line; do
      n=${line%%:*} lit=${line#*:}
      lit=${lit#?} lit=${lit%?}
      lit=${lit##*[\\/]}
      case $lit in '' | *[\*\$]*) continue ;; esac
      names=$names$lit$NL
      dn_name+=("$lit") dn_file+=("$f") dn_line+=("$n")
    done < <(grep -noiE "$RE_DLL_LIT" <<<"$body")
    dl_names[k]=$names
    n=$(grep -niE "$RE_CATCH" <<<"$body" | head -n 1)
    n=${n%%:*}
    if [ -n "$n" ] && ! grep -qiE "$RE_STOP" <<<"$body"; then
      emit "$f" "$n" download-script-swallows-errors \
        "catches errors but never exits non-zero or rethrows, so a failed download exits 0"
    fi
  done

  ## project files
  for f in ${csproj[@]+"${csproj[@]}"}; do
    [ -f "$root/$f" ] || continue
    case $f in */*) d=${f%/*} ;; *) d='' ;; esac
    b=${f##*/}
    asm=${b%.*} got='' ver='' av='' fv='' pkg='' pg='' target='' task='' n=0
    while IFS= read -r line || [ -n "$line" ]; do
      n=$((n + 1))
      case $line in *'<PropertyGroup'*) pg=1 ;; esac
      if [ -n "$pg" ] && [[ $line =~ $RE_PROP ]]; then
        k=${BASH_REMATCH[1]}
        trim v "${BASH_REMATCH[2]}"
        case $k in
          AssemblyName) [ -n "$got" ] || asm=$v got=1 ;;
          Version) [ -n "$ver" ] || ver=$v ;;
          AssemblyVersion) [ -n "$av" ] || av=$v ;;
          FileVersion) [ -n "$fv" ] || fv=$v ;;
          OutputPath) machine "$f" "$n" OutputPath "$line" "$v" ;;
        esac
      fi
      case $line in *'</PropertyGroup>'*) pg='' ;; esac
      if [[ $line =~ $RE_HINT ]]; then
        trim hp "${BASH_REMATCH[1]}"
        hint "$f" "$n" "$d" "$hp"
      fi
      [ -z "$pkg" ] && [[ $line =~ $RE_PKG ]] && pkg=$n
      [[ $line =~ $RE_TARGET ]] && target=1
      if [ -z "$task" ]; then
        if [ -n "$target" ] && [[ $line =~ $RE_TASK ]]; then
          task=${BASH_REMATCH[1]}
        elif [[ $line =~ $RE_EVENT ]]; then
          task=${BASH_REMATCH[1]}
        fi
      fi
      if [ -n "$task" ]; then
        machine "$f" "$n" "$task" "$line" "$line"
        [[ $line =~ $RE_TASK_END ]] && task=''
      fi
      case $line in *'</Target>'*) target='' ;; esac
    done < <(text "$root/$f")
    k=${#cp_file[@]}
    cp_file[k]=$f cp_asm[k]=$asm cp_ver[k]=$ver cp_av[k]=$av cp_fv[k]=$fv
    if [ -n "$pkg" ] && [ -z "$feed" ]; then
      emit "$f" "$pkg" nuget-feed-missing \
        "references a Landis.* package, but no tracked NuGet.Config lists a LANDIS-II feed"
    fi
  done

  ## installer scripts (their ExtDir, AppDir and LandisPlugInDir defines are fine)
  for f in ${iss[@]+"${iss[@]}"}; do
    [ -f "$root/$f" ] || continue
    body=$(text "$root/$f")
    k=${#iss_file[@]}
    iss_file[k]=$f iss_ver[k]='' iss_body[k]=$body n=0
    while IFS= read -r line; do
      n=$((n + 1))
      if [[ $line =~ $RE_APPVER ]]; then
        [ -n "${iss_ver[k]}" ] || iss_ver[k]=${BASH_REMATCH[1]}
      fi
      if [[ $line =~ $RE_SOURCE ]]; then
        src=$src$line$NL
        [[ $line =~ $RE_SHIP_ALL ]] && ship=1
      elif ! [[ $line =~ $RE_BUILDDIR ]]; then
        continue
      fi
      if [[ $line =~ $RE_DEBUG ]]; then
        trim t "$line"
        emit "$f" "$n" installer-debug-build "installer packs a Debug build: $t"
      fi
    done <<<"$body"
  done

  ## downloaded DLLs that no installer ships
  if [ ${#iss[@]} -gt 0 ] && [ -z "$ship" ]; then
    k=0
    while [ "$k" -lt "${#dn_name[@]}" ]; do
      grep -qiF -- "${dn_name[k]}" <<<"$src" ||
        emit "${dn_file[k]}" "${dn_line[k]}" installer-missing-dll \
          "${dn_name[k]} is downloaded but in no installer Source: line (fine if the LANDIS-II core installer ships it)"
      k=$((k + 1))
    done
  fi

  ## registration .txt: its Version, the installer's and the registered project's
  for f in ${txt[@]+"${txt[@]}"}; do
    [ -f "$root/$f" ] || continue
    a='' al='' v='' vl='' n=0
    while IFS= read -r line || [ -n "$line" ]; do
      n=$((n + 1))
      if [ -z "$a" ] && [[ $line =~ $RE_TXT_ASM ]]; then a=${BASH_REMATCH[1]} al=$n; fi
      if [ -z "$v" ] && [[ $line =~ $RE_TXT_VER ]]; then v=${BASH_REMATCH[1]} vl=$n; fi
    done < <(text "$root/$f")
    [ -n "$a" ] || continue
    seen=$NL distinct=0 t=''
    k=0
    while [ "$k" -lt "${#cp_file[@]}" ]; do
      if [ "${cp_asm[k]}" = "$a" ]; then
        part=''
        vadd Version "${cp_ver[k]}"
        vadd AssemblyVersion "${cp_av[k]}"
        vadd FileVersion "${cp_fv[k]}"
        [ -z "$part" ] || t="$t; ${cp_file[k]##*/} ${part#, }"
      fi
      k=$((k + 1))
    done
    ## the installers that name this .txt; failing that, those that name the assembly
    for b in "${f##*/}" "$a"; do
      k=0 got=''
      while [ "$k" -lt "${#iss_file[@]}" ]; do
        case ${iss_body[k]} in
          *"$b"*)
            got=1 part=''
            vadd AppVersion "${iss_ver[k]}"
            [ -z "$part" ] || t="$t; ${iss_file[k]##*/} ${part#, }"
            ;;
        esac
        k=$((k + 1))
      done
      [ -z "$got" ] || break
    done
    part=''
    vadd Version "$v"
    [ -z "$part" ] || t="$t; ${f##*/} ${part#, }"
    [ "$distinct" -le 1 ] || emit "$f" "${vl:-$al}" version-mismatch "versions differ: ${t#; }"
  done

  ## paths built with "\\" in C#
  if [ ${#cs[@]} -gt 0 ]; then
    while IFS= read -r f; do
      body=$(text "$root/$f")
      while IFS= read -r line; do
        trim t "${line#*:}"
        emit "$f" "${line%%:*}" path-concat 'path built with "\\"; use Path.Combine: '"$t"
      done < <(grep -nE "$RE_CONCAT" <<<"$body")
    done < <(printf '%s\0' "${cs[@]}" | (cd "$root" && xargs -0 grep -lE -- "$RE_CONCAT" 2>/dev/null))
  fi

  ## shell scripts with CRs, as committed (a Windows checkout may add them)
  for f in ${sh[@]+"${sh[@]}"}; do
    n=$(git -C "$REPO" cat-file blob ":$f" 2>/dev/null | grep -an -- "$CR" | head -n 1)
    n=${n%%:*}
    [ -z "$n" ] || emit "$f" "$n" shell-crlf "CRLF line endings; bash on Linux fails on them"
  done

  for f in ${dll[@]+"${dll[@]}"}; do
    emit "$f" 1 committed-dll "DLL is committed; download or restore it at build time instead"
  done
  return 0
}

# sorted DIR [checkout]: scan DIR and sort the findings by path, then line
sorted() {
  scan "$1" "${2:-}" | sort -t "$TAB" -k1,1 -k2,2n -k3,3 -k4 -u
}

# gh_escape VAR STRING [prop]: STRING escaped for a GitHub workflow command
gh_escape() {
  local s=${2//\%/%25}
  s=${s//$CR/%0D}
  s=${s//$NL/%0A}
  if [ -n "${3:-}" ]; then
    s=${s//:/%3A}
    s=${s//,/%2C}
  fi
  printf -v "$1" '%s' "$s"
}

keys=''
if [ -n "$base" ]; then
  git -C "$REPO" rev-parse --verify --quiet "$base^{commit}" >/dev/null ||
    { echo "base ref $base not found; fetch it first" >&2; exit 2; }
  tmp=$(mktemp -d) || exit 2
  trap 'rm -rf -- "$tmp"' EXIT
  trap 'exit 130' INT; trap 'exit 143' TERM
  ## Windows: git.exe needs a path it can read
  if command -v cygpath >/dev/null 2>&1; then tmp=$(cygpath -m "$tmp"); fi
  mkdir "$tmp/tree" || exit 2
  ## REF's files go into a throwaway index and tree: never the user's checkout
  GIT_INDEX_FILE="$tmp/index" git -C "$REPO" read-tree "$base" || exit 2
  (
    set -o pipefail
    export GIT_INDEX_FILE="$tmp/index"
    sorted "$tmp/tree" checkout
  ) >"$tmp/base" || exit 2
  keys=$NL
  while IFS="$TAB" read -r p l k m; do
    [ -n "$p" ] && keys=$keys$p$TAB$k$TAB$m$NL
  done <"$tmp/base"
fi

out=() new=0
while IFS="$TAB" read -r p l k m; do
  [ -n "$p" ] || continue
  level=warning tag=existing
  if [ -n "$base" ]; then
    case $keys in *"$NL$p$TAB$k$TAB$m$NL"*) ;; *) level=error tag=new new=1 ;; esac
  fi
  if [ -n "$github" ]; then
    gh_escape ep "$p" prop
    gh_escape em "$k: $m"
    out+=("::$level file=$ep,line=$l::$em")
  elif [ -n "$base" ]; then
    out+=("$tag: $p:$l: $k: $m")
  else
    out+=("$p:$l: $k: $m")
  fi
done <<<"$(sorted "$REPO")"

for i in ${out[@]+"${!out[@]}"}; do
  if [ -n "$max" ] && [ "$i" -ge "$max" ]; then
    echo "... and $((${#out[@]} - max)) more"
    break
  fi
  printf '%s\n' "${out[i]}"
done
[ "$new" -eq 0 ] || exit 1
exit 0
# <<< portability-scan.sh
```
