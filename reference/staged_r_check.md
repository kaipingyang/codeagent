# Check R code for [`staged_r_tool()`](https://kaipingyang.github.io/codeagent/reference/staged_r_tool.md)

Parses `code` and checks every function it calls (and every name it
refers to) against `allow` and the fixed deny list: no file, connection,
process, evaluation, environment, option or package function, no `:::`,
no `<<-`, and no function named by a string in a higher-order call.
Functions the code itself defines may be called. Never evaluates the
code.

## Usage

``` r
staged_r_check(code, allow = staged_r_allow())
```

## Arguments

- code:

  Character(1). R code.

- allow:

  Character. Allowed function names, see
  [`staged_r_allow()`](https://kaipingyang.github.io/codeagent/reference/staged_r_allow.md).

## Value

`NULL` when the code passes, else a character vector of reasons.
