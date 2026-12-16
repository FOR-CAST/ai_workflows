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
  "privateTerms": ["<this-project>", "<study-area>"]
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
| `forbiddenTerms` | asks before another client's or a reference project's name reaches any of those places |
| `privateTerms` | asks before this project's own names reach another repo: an edit or commit in a package or fork, or an issue, PR or release for another repository. Silent inside this project's own repo |

Each entry in the three name lists is an extended regular expression matched as a
whole word, without regard to case. An entry may contain spaces. Only letters
join a word, so `name2` and `name_cores` still match `name`.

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
6. **`privateTerms`** -- this project's own names, such as the study area or
   internal paths. Ask the user for both lists; never guess them.

If a name is also an ordinary word (a species, a place, a person) expect
prompts. That is the guard working, since only a person can tell the cases
apart. Narrow the pattern if the noise outweighs the protection.

## Keep it out of git

The file names real machines and other clients, so keep it local. List it in the
repo's exclude file, which is not itself committed:

1. `git -C <repo> rev-parse --git-path info/exclude` prints the file's path,
   relative to `<repo>` unless it is absolute.
2. Read the file. If it has no line `.claude/landis-ii-policy.json`, add one with
   Edit, or with Write if the file does not exist.

If the team wants a shared template, track a
`.claude/landis-ii-policy.json.example` with placeholders.

## Which file wins

The hooks search upward from the repo root and use the first policy file they
find. Above the repo root they read only a file you own, in a `.claude` folder you
own; any other is skipped, and the session start lists it. In one directory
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
