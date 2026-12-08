# A tool that runs R code on simulated data first, then on the real data

The restricted counterpart of RunR for data the model must not see. The
model calls the tool with `stage = "sim"` until the code works on the
simulated data (it sees the output, errors and a preview); then with
`stage = "real"` and the same code, which runs on the real data. The
real result goes to the user (in the tool card the host builds); the
model gets only `ok`, the result type, the columns when they equal the
simulated run's, or a failure class from
[`staged_r_error_class()`](https://kaipingyang.github.io/codeagent/reference/staged_r_error_class.md).

## Usage

``` r
staged_r_tool(
  run_sim,
  run_real,
  allow = staged_r_allow(),
  max_real_failures = 3L,
  name = "staged_r",
  description = "",
  on_run = NULL
)
```

## Arguments

- run_sim, run_real:

  `function(code)` run by the host: evaluate `code` on simulated / real
  data, wherever the data lives. Each returns (or promises) a list: `ok`
  (logical), `type` (`"table"` or `"figure"`), `columns` (character),
  `rows` (integer), `preview` (character: what the model may see of a
  simulated result, e.g. the first rows printed), `output` (printed
  output, simulated only), `error` (message), `extra` (the tool result's
  `extra`, e.g. the card for the user).

- allow:

  Allowed functions, see
  [`staged_r_allow()`](https://kaipingyang.github.io/codeagent/reference/staged_r_allow.md).

- max_real_failures:

  Integer. Failed real runs allowed per tool.

- name:

  Character(1). Tool name.

- description:

  Character(1). Extra text for the tool description (which data there
  is, what to return).

- on_run:

  Optional `function(stage, code, result)` called after each run (audit,
  activity log). Its return value is ignored.

## Value

An
[`ellmer::ToolDef`](https://ellmer.tidyverse.org/reference/ToolDef.html).

## Details

Code is checked with
[`staged_r_check()`](https://kaipingyang.github.io/codeagent/reference/staged_r_check.md)
before either stage. A real run is refused unless the same code (by
parsed form) succeeded on the simulated data in this tool's lifetime
(one tool per session), and after `max_real_failures` failed real runs
the tool refuses further real runs.
