# Choose skills from one source

An entry for `codeagent_client(skills = list(...))` (and
[`list_skills_meta()`](https://kaipingyang.github.io/codeagent/reference/list_skills_meta.md)):
take all or some skills from one place, optionally under a namespace so
that same-named skills from different projects can be used side by side.

## Usage

``` r
skill_source(path, select = TRUE, namespace = NULL)
```

## Arguments

- path:

  Character(1). A project root (its `.claude/skills`, `.codex/skills`
  and `.codeagent/skills` are used), a skills directory (every
  `<name>/SKILL.md` inside), or a single skill directory (contains
  `SKILL.md`). Relative paths resolve against `cwd`.

- select:

  `TRUE` (default) for every skill found there, or a character vector of
  skill names. A name that is not there is an error listing the
  available ones. No wildcards: each skill is named explicitly.

- namespace:

  `NULL` (default) or a short label. With a label the skills are offered
  as `"<namespace>:<name>"` – the form Claude Code uses for plugin
  skills – in `use_skill`, `/` commands and the prompt's skill list.

## Value

An object of class `codeagent_skill_source`.

## Examples

``` r
skill_source("/path/to/ERP", select = c("parameter-guidance", "config-module"))
#> <skill_source> /path/to/ERP [parameter-guidance, config-module]
skill_source("/path/to/other", select = "parameter-guidance", namespace = "other")
#> <skill_source> /path/to/other [parameter-guidance] as other:*
```
