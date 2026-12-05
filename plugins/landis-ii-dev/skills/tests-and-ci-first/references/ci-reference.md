# CI reference for a LANDIS-II extension or library

What the CI PR adds to the repo, and nothing else. Each block below starts
with the path it goes to. Change the lines marked `EDIT`; leave the rest.

| File | What it does |
| --- | --- |
| `.github/workflows/ci.yml` | Builds on Linux and runs the cases in the LANDIS-II image; scans for portability problems; builds, installs and runs the Windows installer. A comma-decimal locale run is there, off until the core reads such a locale. |
| `.github/dependabot.yml` | Keeps the action versions current. |
| `.github/scripts/portability-scan.sh` | The scan the workflow runs ([portability-scan.md](portability-scan.md)). |

The workflow runs the cases with `run-cases.ps1`, which the baseline-case PR
adds ([cases.md](cases.md)). Until that PR is merged, the case steps print a
notice and pass, so the CI PR can be merged first. They fail if the repo has
a `run-cases.ps1` that is not in `CASES_DIR`.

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
        description: "Pull request numbers to merge, in order, separated by spaces (e.g. 101 102). Empty: the base branch alone."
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
  # EDIT: the folder holding run-cases.ps1 and the cases: cases/ inside the
  # repo's existing testing folder (testing, testings, tests or another name);
  # testing/cases only if the repo has none.
  CASES_DIR: testing/cases
  LANDIS_IMAGE: ghcr.io/landis-ii-foundation/landis-ii-v8-uclv2-release:latest
  CORE_MSI: https://github.com/LANDIS-II-Foundation/Core-Model-v8/raw/master/deploy/installer/en-us/LANDIS-II-8.0-setup64.msi
  # EDIT: the installers of the other extensions the cases use (a succession
  # extension, output extensions), as URLs separated by spaces, %20 for a space.
  OTHER_INSTALLERS: ""
  # EDIT: "true" runs the cases again under a comma-decimal locale. Off by
  # default: in the v8 release image under de_DE (observed 2026-12-05) the
  # console warns, and the core stops reading the species file ("0.5 is not
  # between 0 and 1.0") before any extension runs. Turn it on once the core
  # reads such a locale.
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

      # EDIT: the maintainer's own test files, if the repo has any (a test
      # project, a script); CI runs them too. Replace the echo with their
      # command, e.g. dotnet test tests/MyTests.csproj
      - name: The maintainer's tests
        run: echo "::notice::no maintainer tests set up; edit this step in ci.yml"

      # Each case runs with the image's console, with this build copied over the
      # image's copy of the extension. An extension the image does not ship
      # must also be registered in the container first:
      # dotnet "$LANDIS_EXT_TOOL" add "<its registration .txt>".
      - name: Run the cases in the LANDIS-II image
        run: |
          if [ ! -f "$CASES_DIR/run-cases.ps1" ]; then
            elsewhere=$(git ls-files '*run-cases.ps1' | paste -sd ' ' -)
            if [ -n "$elsewhere" ]; then
              echo "::error::run-cases.ps1 is at $elsewhere, not in CASES_DIR ($CASES_DIR)"
              exit 1
            fi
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
    runs-on: windows-latest               # has Inno Setup 6; setup-dotnet adds .NET 8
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
          if (-not (Test-Path $runner)) {
            $elsewhere = @(git ls-files '*run-cases.ps1')
            if ($elsewhere.Count -gt 0) { "::error::run-cases.ps1 is at $($elsewhere -join ', '), not in CASES_DIR ($env:CASES_DIR)"; exit 1 }
            "::notice::no $runner yet, so no cases to run"; exit 0
          }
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

[portability-scan.md](portability-scan.md) holds the scan, saved as
`.github/scripts/portability-scan.sh`. It checks items (a) and (d) of the
minimum standard.
