#!/usr/bin/env bash
# shellcheck disable=SC2317,SC2329  # check_command, and what it calls, run from walk_commands by name
# PreToolUse(Bash): keep credential files out of the transcript and out of git.
#
# 1. Reading. A Read() deny rule in Claude Code settings stops the Read tool, the
#    shell commands Claude Code recognises as file readers (cat, jq, base64, awk,
#    grep and others) and redirections. It does not stop a program that opens the file
#    itself, such as an R or Python process, a reader it does not recognise, such as
#    xxd, or a copy to an unprotected path; any of those can put a key in the
#    transcript. This guard applies the same rules to every Bash command that names a
#    protected path. Commands that only list, check or set permissions pass, as does a
#    copy into the protected folder or to another machine.
#
#    The rules are read from the project's .claude/settings.json and
#    settings.local.json and the user's ~/.claude/settings.json, so each project keeps
#    one list, which Claude Code also enforces on its own tools. Rule syntax follows
#    Claude Code: //absolute, ~/home, /relative-to-the-settings-source, and bare or
#    ./ patterns relative to the cwd (a bare name matches at any depth; a ! pattern
#    carves out of those).
#
# 2. Committing. A git add or git commit whose files hold a private key or a
#    service-account key is denied. Always on: no project wants either in git, and a
#    file name or .gitignore rule does not stop a renamed copy or `git add -f`. A
#    `git commit <paths>` that bypasses the index is not covered; a pre-commit hook
#    is (the project-config-layout skill ships one). Only the session's repository,
#    the one that holds the project's policy file (a session opened in a package or
#    module inside the project reads that file, when you own it), and their
#    submodules are scanned: an index read runs a repository's core.fsmonitor
#    command, and `ls-files -m` its clean filters, and this runs before the user
#    sees the command. A folder that is itself a git directory, which a clone can
#    write, is not taken for a repository (_policy.sh), and every git call here turns
#    fsmonitor off. The folder a git command works in follows cd, pushd and popd
#    before it, and git's -C, --work-tree and --git-dir; a bash -c script, an eval,
#    a watch, a flock -c, the system() or shell() of an Rscript -e or python -c, and
#    a $( ) are walked as commands, an ssh command is not (walk_commands,
#    git_dir_of).
#
# A tripwire against accidental exposure, not a boundary: a command that reaches the
# file without naming it (a variable, a script file, a copy made earlier) passes. For
# OS-level enforcement, enable Claude Code's sandbox.
set -uo pipefail
. "$(dirname "$0")/_policy.sh"

payload="$(cat)"
hook_once "$payload" "$(basename "$0")" || exit 0
cmd="$(printf '%s' "$payload" | jq -r '.tool_input.command // empty' 2>/dev/null)"
[ -z "$cmd" ] && exit 0
cwd="$(printf '%s' "$payload" | jq -r '.cwd // empty' 2>/dev/null)"
[ -z "$cwd" ] && cwd="${CLAUDE_PROJECT_DIR:-$PWD}"
HOME="${HOME:-}"

## ------------------------------------------------------------- committing --
## PEM and PGP private keys, ssh.com keys ([K] keeps this line from matching itself),
## Google service-account keys, and PuTTY keys (^ cannot match this line)
KEY_RE='-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY( BLOCK)?-----|---- BEGIN SSH2 ENCRYPTED PRIVATE [K]EY ----|"type"[[:space:]]*:[[:space:]]*"service_account"|^PuTTY-User-Key-File-[0-9]+:'
MAX=1048576 # keys are small; read at most this much of each file

# has_key: stdin holds a key. Not a pipeline: grep -q exits at the first match, the
# writer dies of SIGPIPE, and pipefail would report a key early in a large file as none.
# Where SIGPIPE is ignored (CI runners), head reports a write error instead: discard it.
has_key() { grep -Eq -e "$KEY_RE" < <(head -c "$MAX" 2>/dev/null); }

# the project's git directory, and the git directory of a repository a call names;
# rev-parse reads no index, so it runs no fsmonitor. A folder that is itself a git
# directory counts only when git reports it bare, as a bare repo the session opened
# in is: it has no working tree, so no filter or fsmonitor of its runs.
git_dir() {
  local d
  d="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || {
    [ "$(git --git-dir="$1" rev-parse --is-bare-repository 2>/dev/null)" = true ] &&
      d="$(git --git-dir="$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  } || return 1
  readlink -f "$d" 2>/dev/null || printf '%s' "$d"
}
proj_git="$(git_dir "$(repo_root)")" || proj_git=""
G=(git -c core.fsmonitor=false)

# scanned <git dir>: a repo whose files are checked: the session's, the one that
# holds the policy file (pol_git from policy_repo, looked up at the first git add or
# commit; a file above the repo is read only if it is yours), or a submodule of
# either.
pol_git="" pol_done=""
scanned() {
  local r pd
  if [ -z "$pol_done" ]; then
    pol_done=1
    pd="$(policy_repo)" && pol_git="$(git_dir "$pd")" || pol_git=""
  fi
  for r in "$proj_git" "$pol_git"; do
    [ -n "$r" ] || continue
    [ "$1" = "$r" ] || module_of "$1" "$r" && return 0
  done
  return 1
}

# git's global options before add or commit, handed to git_dir_of: -C,
# --work-tree and --git-dir move the folder; the rest are passed over.
re_opt="^ +(-[Cc]|--(git-dir|work-tree|namespace|config-env|super-prefix))( +|=)$GIT_W( .*)?\$"
re_flag="^ +(--[a-z][a-z-]*(=$GIT_W)?|-[pP])( .*)\$"

keys=""
# check_command: for each command of the line (walk_commands), each git add or
# commit in it, in the folder it works in: where the command runs (after any cd),
# moved by git's -C, --work-tree or --git-dir.
check_command() {
  local call dir c go g w f i force args dd
  while IFS= read -r call; do
    [ -z "$call" ] && continue
    c="${call#?git}"
    go=""
    while [[ $c =~ $re_opt ]] || [[ $c =~ $re_flag ]]; do
      go="$go${c%"${BASH_REMATCH[${#BASH_REMATCH[@]} - 1]}"}"
      c="${BASH_REMATCH[${#BASH_REMATCH[@]} - 1]}"
    done
    dir="$(git_dir_of "$go" "$cdir")"
    # the subcommand, after every space before it (git  add, git -C .  add)
    c="${c#"${c%%[! ]*}"}"
    g="$(git_dir "$dir")" || continue
    scanned "$g" || continue
    # git stage is git's other name for git add
    case "$c" in stage*) c="add${c#stage}" ;; esac

    case "$c" in
      add*)
        ## the files this add would stage: changed or untracked ones, plus ignored
        ## ones under -f, matched by git itself so a folder or glob resolves as it will
        force=0
        args=()
        dd=""
        while IFS= read -r w; do
          [ -n "$w" ] || continue
          if [ -n "$dd" ]; then
            args+=("$w")
            continue
          fi
          case "$w" in
            --) dd=1 ;;
            -f | --force) force=1 ;;
            --*) ;;
            -*f*) force=1 ;;
            -*) ;;
            *) args+=("$w") ;;
          esac
        done < <(words_of -u "${c#add}")
        [ "${#args[@]}" -eq 0 ] && args=(":/")
        i=0
        while IFS= read -r -d '' f; do
          i=$((i + 1))
          [ "$i" -gt 2000 ] && break
          [ -f "$dir/$f" ] && has_key <"$dir/$f" && keys="${keys}  $f
"
        done < <(
          "${G[@]}" -C "$dir" ls-files -z -m -o --exclude-standard -- "${args[@]}" 2>/dev/null
          [ "$force" -eq 1 ] && "${G[@]}" -C "$dir" ls-files -z -o -i --exclude-standard -- "${args[@]}" 2>/dev/null
        )
        ;;
      commit*)
        while IFS= read -r -d '' f; do
          ## ":0:" names the staged copy; a bare ":$f" misreads a path such as "1:notes"
          has_key < <("${G[@]}" -C "$dir" cat-file -p ":0:$f" 2>/dev/null) && keys="${keys}  $f
"
        done < <("${G[@]}" -C "$dir" diff --cached --name-only --diff-filter=ACMRT -z 2>/dev/null)
        ## -a among its options, not in a message (commit_all)
        if commit_all < <(words_of -u "${c#commit}"); then
          while IFS= read -r -d '' f; do
            [ -f "$dir/$f" ] && has_key <"$dir/$f" && keys="${keys}  $f
"
          done < <("${G[@]}" -C "$dir" ls-files -z -m 2>/dev/null)
        fi
        ;;
    esac
  done < <(git_calls "$seg")
}
walk_commands "$cmd" "$cwd" check_command

if [ -n "$keys" ]; then
  deny "BLOCKED: this would stage or commit a private key or a service-account key:

$(printf '%s' "$keys" | sort -u)
A key in git history can be read by everyone with access to the repository, its
forks and clones. Removing it later means rewriting history and still revoking the
key. Keep keys outside the repository (for example ~/.config/<project>/, folder 700,
file 600) and point to them from a gitignored file.

Unstage it with 'git restore --staged <file>' and tell the user; if it was ever
pushed, they need to revoke the key. If it is a deliberate fake key in a test
fixture, generate it when the test runs instead of committing it."
fi

## ---------------------------------------------------------------- reading --
## Read() deny rules -> anchored EREs. ABS: rules anchored at /, ~ or the settings
## source. REL: cwd-relative rules, which NEG (! patterns) carve out of.
ABS_ERE=()
ABS_RULE=()
REL_ERE=()
REL_RULE=()
NEG_ERE=()

# glob_ere <glob>: the ERE for a gitignore-style glob, unanchored
glob_ere() {
  printf '%s' "$1" | sed -E \
    -e 's/[.+(){}|^$\\]/\\&/g' \
    -e 's#/\*\*/#/%A%#g' -e 's#/\*\*$#%B%#' -e 's#^\*\*/#%A%#' -e 's#\*\*#%C%#g' \
    -e 's#\*#[^/]*#g' -e 's#\?#[^/]#g' \
    -e 's#%A%#(.*/)?#g' -e 's#%B%#(/.*)?#g' -e 's#%C%#.*#g'
}

# add_rules <settings file> <directory a /path rule anchors at>
add_rules() {
  local p neg e
  [ -f "$1" ] || return 0
  while IFS= read -r p; do
    [ -z "$p" ] && continue
    neg=0
    case "$p" in !*) neg=1 p="${p#!}" ;; esac
    p="${p%/}"
    if [ "$neg" -eq 0 ]; then
      case "$p" in
        //*) ABS_ERE+=("^$(glob_ere "${p#/}")(/.*)?$") ABS_RULE+=("Read($p)") ; continue ;;
        \~/*) ABS_ERE+=("^$(glob_ere "$HOME/${p#\~/}")(/.*)?$") ABS_RULE+=("Read($p)") ; continue ;;
        /*) ABS_ERE+=("^$(glob_ere "$2$p")(/.*)?$") ABS_RULE+=("Read($p)") ; continue ;;
      esac
    else
      ## Claude Code reads every ! pattern relative to the cwd
      case "$p" in \~/* | /*) p="${p#\~}" p="${p#/}" ;; esac
    fi
    p="${p#./}"
    ## a bare name, or one name plus /**, matches at any depth; anything else is
    ## anchored at the cwd
    case "${p%/\*\*}" in
      */*) e="^$(glob_ere "$cwd/$p")(/.*)?$" ;;
      *) e="^$(glob_ere "$cwd")/(.*/)?$(glob_ere "$p")(/.*)?$" ;;
    esac
    if [ "$neg" -eq 1 ]; then
      NEG_ERE+=("$e")
    else
      REL_ERE+=("$e") REL_RULE+=("Read($p)")
    fi
  done < <(jq -r '.permissions.deny // [] | .[] | strings
    | select(startswith("Read(") and endswith(")")) | .[5:-1]' "$1" 2>/dev/null)
}

proj="${CLAUDE_PROJECT_DIR:-$cwd}"
add_rules "$proj/.claude/settings.json" "$proj"
add_rules "$proj/.claude/settings.local.json" "$proj"
add_rules "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" "$HOME/.claude"
[ $((${#ABS_ERE[@]} + ${#REL_ERE[@]})) -eq 0 ] && exit 0
NEG_ALL=""
for e in ${NEG_ERE[@]+"${NEG_ERE[@]}"}; do NEG_ALL="${NEG_ALL:+$NEG_ALL|}($e)"; done

# protected <paths, one per line>: "path<TAB>rule" for each path a rule protects.
# One grep per rule, not per path: a long heredoc has hundreds of words.
protected() {
  local i
  for ((i = 0; i < ${#ABS_ERE[@]}; i++)); do
    printf '%s\n' "$1" | grep -E "${ABS_ERE[$i]}" | awk -v r="${ABS_RULE[$i]}" '{ print $0 "\t" r }'
  done
  for ((i = 0; i < ${#REL_ERE[@]}; i++)); do
    printf '%s\n' "$1" | grep -E "${REL_ERE[$i]}" |
      { if [ -n "$NEG_ALL" ]; then grep -Ev "$NEG_ALL"; else cat; fi; } |
      awk -v r="${REL_RULE[$i]}" '{ print $0 "\t" r }'
  done
}

# paths <text>: each word of text as an absolute path, one per line
paths() {
  printf '%s' "$1" | sed -e "s#\${HOME}#$HOME#g" -e "s#\$HOME#$HOME#g" |
    tr "\"'()=,@<>{}\`[:space:]" '\n' |
    awk -v home="$HOME" -v cwd="$cwd" '
      $0 == "" || /^-/ { next }
      { w = $0
        if (w == "~") w = home; else if (substr(w, 1, 2) == "~/") w = home substr(w, 2)
        if (substr(w, 1, 1) != "/") w = cwd "/" w
        while (gsub(/\/\.\//, "/", w)) {}
        gsub(/\/+/, "/", w); sub(/\/\.$/, "", w)
        if (length(w) > 1) sub(/\/$/, "", w)
        print w }'
}

hit=""      # the protected path the segment being checked names
hit_rule="" # and the rule that protects it

# check <command text>: 1 (with hit set) when a segment reads a protected path
check() {
  local text="$1" seg words last m verb onlylast rest
  while IFS= read -r seg; do
    [ -z "${seg// /}" ] && continue
    words="$(paths "$seg")"
    m="$(protected "$words")"
    hit=""
    [ -z "$m" ] && continue
    hit="$(printf '%s\n' "$m" | head -1 | cut -f1)"
    hit_rule="$(printf '%s\n' "$m" | head -1 | cut -f2)"
    last="$(printf '%s\n' "$words" | tail -1)"
    onlylast=1
    grep -qvxF -- "$last" < <(printf '%s\n' "$m" | cut -f1) && onlylast=0

    set -f
    # shellcheck disable=SC2046 # split the segment into words on purpose
    set -- $(printf '%s' "$seg" | tr -d "\"'({")
    set +f
    while [ "$#" -gt 0 ]; do
      case "$1" in
        sudo | env | command | exec | time | nice | nohup | builtin | [A-Za-z_]*=*) shift ;;
        *) break ;;
      esac
    done
    verb="${1##*/}"
    case "$verb" in
      ls | stat | test | "[" | "[[" | file | du | tree | wc | chmod | chown | chgrp | getfacl | setfacl | \
        mkdir | rmdir | rm | touch | echo | printf | realpath | readlink | dirname | basename)
        hit="" ;;
      find)
        grep -Eq ' -(exec|execdir|ok|okdir) ' <<<" $* " || hit="" ;;
      git)
        grep -Eq ' --no-index ' <<<" $* " || hit="" ;;
      cp | mv | install | ln | rsync | scp)
        ## into the protected folder, or out to another machine with the same layout
        for rest; do :; done
        { [ "$onlylast" -eq 1 ] || grep -Eq '^[^/~.][^/]*:' <<<"$rest"; } && hit="" ;;
      ssh)
        ## check the command it runs remotely
        shift
        while [ "$#" -gt 0 ]; do
          case "$1" in
            -[BbcDEeFIiJLlmOoPpQRSWw]) shift; [ "$#" -gt 0 ] && shift ;;
            -*) shift ;;
            *) shift; break ;;
          esac
        done
        hit=""
        [ "$#" -gt 0 ] && ! check "$*" && return 1
        ;;
    esac
    [ -n "$hit" ] && return 1
  done < <(printf '%s\n' "$text" | awk '{ gsub(/&&|\|\||\$\(|[;|&`]/, "\n"); print }')
  return 0
}

## most commands name no protected path: one pass over all their words settles it
[ -z "$(protected "$(paths "$cmd")")" ] && exit 0
check "$cmd" && exit 0

deny "BLOCKED: this command names ${hit}, which a Read() deny rule in your Claude Code
settings protects: ${hit_rule}.

Claude Code applies that rule to the Read tool and to the shell readers it
recognises, but not to a program that opens the file itself (an R or Python
process), a reader it does not recognise (xxd), or a copy. Any of those can put the
file in the transcript, which is sent to the model provider and kept in the session
log. A copy outside the protected folder is no longer covered by the rule.

Instead:
  - check that the file exists, or its size and permissions: ls -l, stat, test -f;
  - let the program that needs it read it, without printing it (a pipeline finds a
    service-account key through the environment variable that points to it);
  - for something inside it, such as the account name, ask the user to run the
    command and tell you.

If the path appears only as text, as in a PR body, write the text to a gitignored
file and pass it with --body-file or -F."
