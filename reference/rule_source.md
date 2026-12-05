# Choose rule files from one source

An entry for `codeagent_client(rule_files = list(...))`: the rule files
of one place, all or some of them – the rules counterpart of
[`skill_source()`](https://kaipingyang.github.io/codeagent/reference/skill_source.md).
Rule files have the same format as Claude Code's `.claude/rules/*.md`:
an optional YAML frontmatter (not sent to the model) and the rule text.

## Usage

``` r
rule_source(path, select = TRUE, namespace = NULL)
```

## Arguments

- path:

  Character(1). A rules directory (every `.md` inside, recursively), a
  project root (its `.claude/rules` and `.codeagent/rules`), or a single
  `.md` file. Relative paths resolve against `cwd`.

- select:

  `TRUE` (default) for every rule there; a character vector of rule
  names (the file path below the directory without `.md`, e.g. `"C1"` or
  `"safety/C1"`); or a `function(meta, name)` returning `TRUE` to load
  the rule, where `meta` is the rule's frontmatter as a list (empty when
  it has none) – e.g.
  `function(meta, name) identical(meta$status, "confirmed")`. An unknown
  name is an error listing the available ones.

- namespace:

  `NULL` (default) or a short label used in the source comment of each
  rule in the prompt (`<!-- source: <namespace>/C1.md -->`; without it
  the directory's name).

## Value

An object of class `codeagent_rule_source`.

## Examples

``` r
rule_source("agent/rules")
#> <rule_source> agent/rules [all]
rule_source("agent/rules", select = function(meta, name) isTRUE(meta$active))
#> <rule_source> agent/rules [selected by a function]
```
