# Default function allow list for [`staged_r_tool()`](https://kaipingyang.github.io/codeagent/reference/staged_r_tool.md)

Base computing, string and date functions, plus every export of the
given packages that are installed. File, connection, process,
environment, evaluation and option functions are never allowed (see
[`staged_r_check()`](https://kaipingyang.github.io/codeagent/reference/staged_r_check.md)),
whatever is listed here.

## Usage

``` r
staged_r_allow(
  packages = c("dplyr", "tidyr", "stringr", "lubridate", "forcats", "purrr", "tibble",
    "ggplot2"),
  extra = character()
)
```

## Arguments

- packages:

  Character. Packages whose exports are allowed.

- extra:

  Character. More function names to allow.

## Value

A character vector of allowed function names (`name` or `pkg::name`).
