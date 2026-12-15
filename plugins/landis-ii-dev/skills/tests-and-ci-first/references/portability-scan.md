# The portability scan

The CI PR adds this as `.github/scripts/portability-scan.sh`, and the
workflow's portability job runs it ([ci-reference.md](ci-reference.md)). Save
the lines between the two marker lines.

It checks items (a) and (d) of the minimum standard: HintPaths, install-folder
outputs, committed DLLs, the download script, NuGet feeds, the installer's
build and DLLs, version fields, `"\\"` paths and CRLF in shell scripts. It
needs bash, git and POSIX tools, so it also runs in Git Bash on Windows. With
`--base REF`, a finding that is not also at REF is new: `--github` prints it
as an error, and the exit status is 1. Every other finding is a warning, and
the exit status is 0.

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
# no --github, each line starts "new: " or "existing: ". Exit 2 on a usage error,
# an unknown REF, or when git cannot list the repo's files.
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
RE_STOP='(^|[^[:alnum:]_])(exit[[:space:]]+(-?[1-9]|\$)|throw([^[:alnum:]_]|$))'
RE_FEED='<add[^>]*landis-ii-v[0-9]+'
RE_BUILDDIR='^[[:space:]]*#define[[:space:]]+BuildDir([[:space:]]|$)'
RE_SOURCE='^[[:space:]]*[Ss]ource:'
RE_GLOB='[*?].*\.[Dd][Ll][Ll]$'
RE_DEBUG='[\/][Dd]ebug([\/"]|$)'
RE_SHIP_ALL='\{#BuildDir\}[\/]\*(\.dll)?[[:space:]]*;'
RE_APPVER='^[[:space:]]*#define[[:space:]]+AppVersion[[:space:]]+"([^"]*)"'
RE_TXT_ASM='^[[:space:]]*Assembly[[:space:]]+"?([^"[:space:]]+)'
RE_TXT_VER='^[[:space:]]*Version[[:space:]]+"?([^"[:space:]]+)'
RE_ZERO='^(.+)\.0+$'
## "+" next to a string that starts or ends with a backslash ("\\x", @"x\") or
## the char '\\'; not "\n" and the like
Q="'"
# shellcheck disable=SC1003 # Q puts the quotes of '\\' into the pattern
RE_CONCAT='\+[[:space:]]*("\\\\|@"\\|'$Q'\\\\'$Q')|(\\\\"|@"[^"]*\\"|'$Q'\\\\'$Q')[[:space:]]*\+'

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

# globbed NAME: NAME matches a wildcard Source: file name, ignoring case
globbed() {
  local g r=1
  shopt -s nocasematch
  for g in ${globs[@]+"${globs[@]}"}; do
    # shellcheck disable=SC2254 # the installer's wildcard, as a pattern
    case $1 in $g) r=0; break ;; esac
  done
  shopt -u nocasematch
  return $r
}

# scan ROOT [checkout]: the findings, one tab-separated line each, for the files
# git lists (from GIT_INDEX_FILE, when set) with their contents under ROOT. With
# "checkout" (--base only), first check the files the scan reads out of that index
# into ROOT, which must be the mktemp tree.
scan() {
  local root=$1 checkout=${2:-} f d b n line t k a al v vl hp asm got ver av fv pkg pg target task
  local feed='' ship='' listed=''
  local src=$NL body names lit
  csproj=() ps1=() cs=() sh=() dll=() iss=() txt=() nuget=()
  dl=() dl_dir=() dl_names=() dn_name=() dn_file=() dn_line=()
  cp_file=() cp_asm=() cp_ver=() cp_av=() cp_fv=() iss_file=() iss_ver=() iss_body=()
  globs=()

  ## the empty name after the list says git listed it all
  while IFS= read -r -d '' f; do
    case $f in
      '') listed=1 ;;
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
  done < <(git -C "$REPO" ls-files -z && printf '\0')
  [ -n "$listed" ] || return 2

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
    body=$(text "$root/$f" | sed -E 's/(^|[[:space:]])#.*//')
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
        ## a wildcard file name (Landis.Library.*.dll)
        t=${line#*:} t=${t%%;*}
        trim t "$t"
        t=${t#\"} t=${t%\"} t=${t##*[\\/]}
        [[ $t =~ $RE_GLOB ]] && globs+=("$t")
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
      grep -qiF -- "${dn_name[k]}" <<<"$src" || globbed "${dn_name[k]}" ||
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

found=$(set -o pipefail; sorted "$REPO") || exit 2
out=() new=0 ep='' em='' # ep, em: set by gh_escape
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
done <<<"$found"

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
