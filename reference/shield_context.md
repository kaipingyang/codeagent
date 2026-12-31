# Flag identifier-shaped values by their context

A Data Shield strategy for subject-level values the shield cannot look
up: identifiers of a study that is not loaded, written in a shape that
other values (study IDs) share. A *candidate* is a run of letter/digit
segments joined by `-` or `_`: at least 3 segments, at least 2 of them
all digits, at least 8 characters (variable names such as
`ADSL_TRTGRP1_2` have one). Dates, TFL-style keys (`t_ae_...`) and the
`known_ids` never count. A candidate is flagged when

- `"columns"`: a subject column name (`columns`) is within `window`
  characters of it (`output_window` in tool results and replies, where a
  subject value sits right by its column, as in `"USUBJID": "..."`), or

- `"repeats"`: candidates of the same shape (letters as `A`, digits as
  `9`) occur at least `min_repeats` times in the text, as in a pasted
  listing.

The strategy applies to every edge that scans text. In the user's input
(with
[`shield_prompt()`](https://kaipingyang.github.io/codeagent/reference/shield_prompt.md)
`"ask"` and a question card) a flagged message is held for the user to
confirm (`on_prompt`); in tool results and replies the flagged values
are replaced (`on_output`). Audit records give the rule and the count,
never a value. Values of the registered datasets are handled by
value_match first, so the loaded study's identifiers are still blocked.

## Usage

``` r
shield_context(
  columns = .DATA_SHIELD_CONTEXT_COLUMNS,
  window = 200L,
  output_window = 30L,
  min_repeats = 3L,
  known_ids = NULL,
  prompt_rules = c("columns", "repeats"),
  output_rules = "columns",
  on_prompt = c("ask", "redact", "block"),
  on_output = c("redact", "block"),
  replacement = "[REDACTED]"
)
```

## Arguments

- columns:

  Subject column names that make a nearby candidate a subject value.
  Matched case-insensitively; a space in a name also matches `_` or
  nothing.

- window, output_window:

  Characters between a column name and a candidate for `"columns"`, in
  the user's input and in tool results / replies.

- min_repeats:

  Same-shape candidates that make `"repeats"` fire.

- known_ids:

  Values that are never candidates (for example the study IDs the host
  works with).

- prompt_rules, output_rules:

  Rules used in the user's input and in tool results / replies. Tool
  results often list many codes of one shape (study IDs in a mapping
  table), so `"repeats"` is off there by default.

- on_prompt:

  `"ask"` (default; the input gate's question card, where it can ask),
  `"redact"`, or `"block"`.

- on_output:

  `"redact"` (default) or `"block"`.

- replacement:

  Marker for a replaced value.

## Value

A Data Shield scanner strategy specification.

## Examples

``` r
shield_context(known_ids = "STUDY-0001-001")
#> $type
#> [1] "scanner"
#> 
#> $config
#> $config$name
#> [1] "context"
#> 
#> $config$fn
#> function (text, context) 
#> {
#>     hit <- .data_shield_context_scan(text, cfg, cfg$output_rules, 
#>         cfg$output_window)
#>     if (!hit$n) 
#>         return(list(sanitized = text, valid = TRUE, score = 0, 
#>             spans = hit$spans, action = "pass"))
#>     sanitized <- if (identical(cfg$on_output, "block")) 
#>         sprintf("[data_shield] output blocked: %s.", paste(hit$reasons, 
#>             collapse = "; "))
#>     else .data_shield_redact_spans(text, hit$spans, cfg$replacement)
#>     list(sanitized = sanitized, valid = FALSE, score = min(1, 
#>         hit$n/5), spans = hit$spans, action = cfg$on_output)
#> }
#> <bytecode: 0x559b4403abc8>
#> <environment: 0x559b440388f0>
#> 
#> $config$context_rule
#> $config$context_rule$columns
#> [1] "USUBJID"    "SUBJID"     "SUBJECT ID" "PATIENT ID" "SCRNUM"    
#> [6] "RANDNUM"   
#> 
#> $config$context_rule$window
#> [1] 200
#> 
#> $config$context_rule$output_window
#> [1] 30
#> 
#> $config$context_rule$min_repeats
#> [1] 3
#> 
#> $config$context_rule$known_ids
#> [1] "STUDY-0001-001"
#> 
#> $config$context_rule$prompt_rules
#> [1] "columns" "repeats"
#> 
#> $config$context_rule$output_rules
#> [1] "columns"
#> 
#> $config$context_rule$on_prompt
#> [1] "ask"
#> 
#> $config$context_rule$on_output
#> [1] "redact"
#> 
#> $config$context_rule$replacement
#> [1] "[REDACTED]"
#> 
#> $config$context_rule$column_regex
#> [1] "(?<![A-Za-z0-9])(?:USUBJID|SUBJID|SUBJECT[ _]?ID|PATIENT[ _]?ID|SCRNUM|RANDNUM)(?![A-Za-z0-9])"
#> 
#> 
#> 
#> attr(,"class")
#> [1] "shield_strategy"
```
