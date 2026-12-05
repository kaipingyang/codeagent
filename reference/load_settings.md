# Load codeagent settings

Merges configuration from all sources in priority order. The trusted
user-level `env` block is applied before the environment-variable layer;
security-sensitive project settings are ignored.

## Usage

``` r
load_settings(
  cwd = getwd(),
  setting_sources = c("user", "project"),
  claude_md_root = NULL,
  rule_files = NULL
)
```

## Arguments

- cwd:

  Character. Working directory (used to locate
  `.codeagent/settings.json` and `CLAUDE.md`). Defaults to
  [`getwd()`](https://rdrr.io/r/base/getwd.html).

- setting_sources:

  Which filesystem sources to load, as in the Claude Agent SDK's
  `setting_sources`: `"user"` – `~/.codeagent/settings.json` (including
  its `env` block) and the user-level `~/.claude/CLAUDE.md` /
  `~/.codeagent/CLAUDE.md`; `"project"` –
  `<cwd>/.codeagent/settings.json` and the `CLAUDE.md` / `AGENTS.md` /
  `btw.md` / `llms.txt` files from `cwd` upwards. Default both. A host
  app that ships its own instructions in `cwd` uses `"project"`, so the
  runtime user's personal `settings.json` and `CLAUDE.md` files never
  reach the app (also when the model is switched). Not covered:
  `CODEAGENT_*` variables in `~/.Renviron`, auto-memory and user-level
  skill directories, which follow `CODEAGENT_HOME` and the btw skill
  paths.

- claude_md_root:

  `NULL` (default) or a directory: project-level instruction files are
  looked for from `cwd` up to this directory and not above it. A host
  app whose workspace sits inside another project (e.g. a per-user
  workspace under the app's own repository) passes `cwd`, so only the
  workspace's own `CLAUDE.md` is loaded, not the repository's developer
  instructions. Must be `cwd` or one of its parents.

- rule_files:

  `NULL` (default): rule files discovered in `.claude/rules/` and
  `.codeagent/rules/` at each level; `FALSE`: none; or the host's own
  rule files (see
  [`rule_source()`](https://kaipingyang.github.io/codeagent/reference/rule_source.md)
  and the `rule_files` argument of
  [`codeagent_client()`](https://kaipingyang.github.io/codeagent/reference/codeagent_client.md)).

## Value

A named list of settings.
