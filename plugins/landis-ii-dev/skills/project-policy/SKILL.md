---
name: project-policy
description: Creates or updates .claude/landis-ii-policy.json, the per-repo policy file that configures this plugin's optional guard hooks -- publish approval, control-node hosts, heavy commands, and names that must not leak into commits or other repos. Use when setting up a LANDIS-II repo, or when a guard is firing wrongly or not firing at all.
argument-hint: "[optional: repo path]"
disable-model-invocation: true
allowed-tools: Read, Write, Edit, Bash(git -C:*), Bash(jq:*), Bash(cat:*), Bash(ls:*), Bash(hostname:*), Grep, Glob
---

# Project policy file

The guard hooks in this plugin are optional. They need `bash` and `jq`. They are
tested on Linux and macOS; on Windows they are written to run under Git Bash but
have not been tested there. The hooks ship the *mechanism*; each repo declares its
own *policy* in a file. With no policy file the guards have no opinion, and only
the universally safe ones stay active.

## Write it to `<repo>/.claude/landis-ii-policy.json`

```json
{
  "publishRequiresApproval": true,
  "controllerHosts": ["<control-node>"],
  "heavyCommands": ["dotnet +build", "dotnet +test", "landis-ii-[0-9]+"],
  "hostPatterns": ["<control-node>", "<compute-node>"],
  "forbiddenTerms": ["<driving-project>", "<other-client>"],
  "privateTerms": ["<this-project>", "<study-area>"],
  "ownRepos": ["<owner>/<this-project-library>"]
}
```

Every key is optional. Use placeholders only in what you tell the user; the real
values come from the user.

| Key | Effect when set |
| --- | --- |
| `publishRequiresApproval: true` | forces a permission prompt for `git push`, `gh` writes (pr, issue, release, repo changes, `workflow run`), `gh api` writes including the implicit POST of `-f`/`-F`/`--input` without a method, `gh extension install`, and MCP tools whose names say they write or run code |
| `controllerHosts` | denies heavy commands when `hostname -s` equals one of these, unless the command is an `ssh` dispatch or runs under `systemd-run --user` with `MemoryMax=` (a scope or a unit) |
| `heavyCommands` | regular expressions that replace the built-in list of what counts as heavy on a controller; the default list covers .NET builds and tests, `Landis.Console`, `landis-ii-N` runs, apptainer and singularity, docker runs, renders and large data reads |
| `hostPatterns` | asks before a machine name reaches a commit message, a PR or issue body, release notes, the staged diff, or a tracked file |
| `forbiddenTerms` | asks before another project's or client's name reaches any of those places |
| `privateTerms` | asks before this project's own names reach a repo that is not its own: an edit or commit in a shared library or a fork, or an issue, PR or release for another repository. Silent in the project's own repos: its repo, every worktree of it, every clone that pushes to it, and those in `ownRepos` |
| `ownRepos` | the project's own repos besides this one, as `owner/name`, or a bare name for that name under any owner: `privateTerms` are silent there too |

Each entry in the three name lists is an extended regular expression matched as a
whole word, without regard to case. An entry may contain spaces. Only letters join a
word, so `name2` and `name_cores` still match `name`. The guard reads only what a
command publishes: a message, the name of a tag it makes, a commit's `--trailer`
and `--author` (and an author set by `git -c user.name=` or `GIT_AUTHOR_NAME=`),
this machine's name where a message says `$(hostname)`, `$(uname -n)`,
`$(uname -a)` or `$HOSTNAME` (the short name for `$(hostname -s)` and
`${HOSTNAME%%.*}`), and the text of a
`--body-file`, `-F`, `$(cat <file>...)` (or `head`, `tail`, also after
`cd <dir> &&`), gist file or release asset it is read from, or of the `<` file or
pipe that feeds a message read from stdin; the fields of a `gh api` call that
writes; the path of each file a commit adds or renames, and the name of each file a
gist or release publishes; and the text a commit records, as each file stands when
the command starts. Other paths on the
command line (a `cd` or `-C` folder, a pathspec) are not published. A commit in a
folder the guard cannot work out asks whatever its message, with any of the three
lists set.

## How to fill it in

1. **`publishRequiresApproval`** -- default to `true`. Turning it off is the
   user's decision, not an inference.
2. **`controllerHosts`** -- the machine that hosts the user's interactive session
   and schedules work. Get it from `hostname -s` there. Ask if unsure: a wrong
   value either blocks legitimate work or fails to protect the machine.
3. **`heavyCommands`** -- leave it out unless the default list is wrong for the
   repo. Setting it replaces the defaults, so list everything that should count.
4. **`hostPatterns`** -- every machine the user works on, controller included.
5. **`forbiddenTerms`** -- names that must never be published: other clients,
   and the names of the projects that drive this work (for example the project
   that funds or consumes an extension). Put those project names here, not in
   `privateTerms`, because `privateTerms` stay silent inside the repo they
   belong to, so a project name there would pass a commit message in this repo.
6. **`privateTerms`** -- this project's own names: the project, its study area,
   its client and team, internal paths. Ask the user for both lists; never guess
   them.
7. **`ownRepos`** -- other repos that belong to this project alone, where its own
   names may appear, as `owner/name`; list a fork's upstream too when it also
   belongs to the project. A bare name matches that name under any owner, so a
   fork's name would also match the upstream repo it came from. Leave
   out the shared repos of the LANDIS-II Foundation and other projects. A repo
   inside this one's folder reads this policy, and counts as its own only when
   listed here. This repo counts by every URL its `origin` pushes to (or the one
   it fetches from, when it has no push URL), so a mirror it pushes to needs no
   entry; a repo it only fetches from, with pushes going to a fork, does not count.
   A repo listed here is matched the same way.
   Ask the user; never guess.

If a name is also an ordinary word (a species, a place, a person) expect
prompts. That is the guard working, since only a person can tell the cases
apart. Narrow the pattern if the noise outweighs the protection.

## Keep it out of git

The file names real machines and other projects and clients, so keep it local. List it in the
repo's exclude file, which is not itself committed:

1. `git -C <repo> rev-parse --git-path info/exclude` prints the file's path,
   relative to `<repo>` unless it is absolute.
2. Read the file. If it has no line `.claude/landis-ii-policy.json`, add one with
   Edit, or with Write if the file does not exist.

If the team wants a shared template, track a
`.claude/landis-ii-policy.json.example` with placeholders.

## Which file wins

The hooks search upward from the repo root and use the first policy file they
find. A linked worktree without one reads what its main checkout reads first (its
file, or one above it), since a file kept out of git exists only in the checkout it
was written in; a submodule of a linked worktree reads what that worktree reads.
For the same reason a separate clone needs its own copy, unless a file in a folder
above the clone covers it. Outside the repo -- the main checkout's file, or one
above it or above the repo root -- they read only a file you
own, in a `.claude` folder you own; any other is skipped, and the session start
lists it. In one directory
`.claude/r-project-policy.json` is read before
`.claude/landis-ii-policy.json`, so an R policy file in the same directory (or
in a parent directory when the repo has none of its own) is the one that loads.
That explains "my LANDIS-II policy is ignored".

## Verifying it works

```sh
jq empty .claude/landis-ii-policy.json   # valid JSON
```

Then start a new session: the `SessionStart` hook prints the policy it loaded and
the node's role. If a guard fires when it should not, the fix is almost always a
policy value, not a code change.
