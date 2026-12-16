# ai_workflows

## Keep the docs in step with the plugins

A change to what a plugin contains or does -- a skill, subagent, hook, bundle or
policy key added, removed, renamed or changed in behaviour -- updates the
documentation in the same pull request:

- `README.md`: the bundle and plugin tables, and the get-started steps.
- `docs/installation.md`: requirements, what to enable for each kind of project, and
  the policy keys.
- `docs/hooks.md`: what each hook blocks or reports, and how to turn it off.
- The `project-policy` skills in r-project-core and landis-ii-dev, when a policy key
  changes.
- The cheatsheet: its labels in `cheatsheet/ai-workflows-cheatsheet.qmd`, then
  `./cheatsheet/render.sh`, and commit the regenerated PDF with the change.
- The plugin's `description` in its `plugin.json` and in
  `.claude-plugin/marketplace.json`, and its `version` (docs/maintaining.md,
  "Versions and releases").
- `docs/maintaining.md`, when a check, a CI job or the release steps change.

Before opening the pull request, search the README, `docs/` and the cheatsheet for
the old name, count or behaviour, and update every match.
