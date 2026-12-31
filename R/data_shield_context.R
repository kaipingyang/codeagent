# Context rules for identifier-shaped values (Data Shield strategy).
#
# value_match only knows the values of the registered datasets, and shape
# rules (shield_regex()) cannot tell a subject ID from a study ID when both
# are written the same way ("AB-12345-678"). What tells them apart is the
# text around the value: a subject column name next to it, or the same shape
# repeated as rows of a pasted listing. These rules look at that context.

.DATA_SHIELD_CONTEXT_COLUMNS <- c("USUBJID", "SUBJID", "SUBJECT ID", "PATIENT ID",
                                  "SCRNUM", "RANDNUM")

# Letter/digit segments joined by "-" or "_", at least three of them;
# possessive quantifiers keep the scan linear.
.DATA_SHIELD_CONTEXT_CANDIDATE <-
  "(?<![A-Za-z0-9_-])[A-Za-z0-9]++(?:[-_][A-Za-z0-9]++){2,}+(?![A-Za-z0-9_-])"

#' Flag identifier-shaped values by their context
#'
#' @description
#' A Data Shield strategy for subject-level values the shield cannot look up:
#' identifiers of a study that is not loaded, written in a shape that other
#' values (study IDs) share. A *candidate* is a run of letter/digit segments
#' joined by `-` or `_`: at least 3 segments, at least 2 of them all digits,
#' at least 8 characters (variable names such as `ADSL_TRTGRP1_2` have one). Dates, TFL-style keys (`t_ae_...`) and the
#' `known_ids` never count. A candidate is flagged when
#'
#' * `"columns"`: a subject column name (`columns`) is within `window`
#'   characters of it (`output_window` in tool results and replies, where a
#'   subject value sits right by its column, as in `"USUBJID": "..."`), or
#' * `"repeats"`: candidates of the same shape (letters as `A`, digits as `9`)
#'   occur at least `min_repeats` times in the text, as in a pasted listing.
#'
#' The strategy applies to every edge that scans text. In the user's input
#' (with [shield_prompt()] `"ask"` and a question card) a flagged message is
#' held for the user to confirm (`on_prompt`); in tool results and replies the
#' flagged values are replaced (`on_output`). Audit records give the rule and
#' the count, never a value. Values of the registered datasets are handled by
#' value_match first, so the loaded study's identifiers are still blocked.
#'
#' @param columns Subject column names that make a nearby candidate a subject
#'   value. Matched case-insensitively; a space in a name also matches `_` or
#'   nothing.
#' @param window,output_window Characters between a column name and a
#'   candidate for `"columns"`, in the user's input and in tool results /
#'   replies.
#' @param min_repeats Same-shape candidates that make `"repeats"` fire.
#' @param known_ids Values that are never candidates (for example the study IDs
#'   the host works with).
#' @param prompt_rules,output_rules Rules used in the user's input and in
#'   tool results / replies. Tool results often list many codes of one shape
#'   (study IDs in a mapping table), so `"repeats"` is off there by default.
#' @param on_prompt `"ask"` (default; the input gate's question card, where it
#'   can ask), `"redact"`, or `"block"`.
#' @param on_output `"redact"` (default) or `"block"`.
#' @param replacement Marker for a replaced value.
#' @return A Data Shield scanner strategy specification.
#' @examples
#' shield_context(known_ids = "STUDY-0001-001")
#' @export
shield_context <- function(columns = .DATA_SHIELD_CONTEXT_COLUMNS, window = 200L,
                           output_window = 30L,
                           min_repeats = 3L, known_ids = NULL,
                           prompt_rules = c("columns", "repeats"),
                           output_rules = "columns",
                           on_prompt = c("ask", "redact", "block"),
                           on_output = c("redact", "block"),
                           replacement = "[REDACTED]") {
  if (!is.character(columns) || !length(columns) || any(!nzchar(columns)))
    stop("`columns` must be a non-empty character vector.", call. = FALSE)
  rules <- c("columns", "repeats")
  if (!is.character(prompt_rules) || !all(prompt_rules %in% rules) ||
      !is.character(output_rules) || !all(output_rules %in% rules))
    stop("Rules must be among \"columns\" and \"repeats\".", call. = FALSE)
  stopifnot(is.numeric(window), length(window) == 1L, window >= 0,
            is.numeric(output_window), length(output_window) == 1L, output_window >= 0,
            is.numeric(min_repeats), length(min_repeats) == 1L, min_repeats >= 2)
  if (!is.null(known_ids) && !is.character(known_ids))
    stop("`known_ids` must be a character vector.", call. = FALSE)
  cfg <- list(columns = columns, window = as.integer(window),
              output_window = as.integer(output_window),
              min_repeats = as.integer(min_repeats),
              known_ids = unique(toupper(known_ids %||% character())),
              prompt_rules = prompt_rules, output_rules = output_rules,
              on_prompt = match.arg(on_prompt), on_output = match.arg(on_output),
              replacement = replacement)
  cfg$column_regex <- .data_shield_context_column_regex(columns)
  fn <- .data_shield_context_scanner(cfg)
  .new_shield_strategy("scanner", name = "context", fn = fn, context_rule = cfg)
}

# One pattern for every subject column name (built once per shield_context()).
.data_shield_context_column_regex <- function(columns) {
  alt <- paste(gsub(" ", "[ _]?", columns, fixed = TRUE), collapse = "|")
  paste0("(?<![A-Za-z0-9])(?:", alt, ")(?![A-Za-z0-9])")
}

# For each `x`, whether some value of `v` lies within `window` of it.
.data_shield_context_within <- function(x, v, window) {
  v <- sort(v)
  k <- findInterval(x, v)
  below <- ifelse(k >= 1L, x - v[pmax(k, 1L)], Inf)
  above <- ifelse(k < length(v), v[pmin(k + 1L, length(v))] - x, Inf)
  pmin(below, above) <= window
}

# Candidates in `text`: data.frame(start, end, value, shape).
.data_shield_context_candidates <- function(text, cfg) {
  m <- gregexpr(.DATA_SHIELD_CONTEXT_CANDIDATE, text, perl = TRUE)[[1L]]
  empty <- data.frame(start = integer(), end = integer(), value = character(),
                      shape = character(), stringsAsFactors = FALSE)
  if (m[1L] < 0L) return(empty)
  len <- attr(m, "match.length")
  vals <- substring(text, m, m + len - 1L)
  segs <- strsplit(vals, "[-_]")
  keep <- vapply(segs, function(s) length(s) >= 3L && sum(grepl("^[0-9]+$", s)) >= 2L, logical(1)) &
    nchar(vals) >= 8L &
    !grepl("^[0-9]{4}[-_][0-9]{1,2}[-_][0-9]{1,2}", vals) &          # ISO date / date-time
    !grepl("^[0-9]{1,2}[-_][0-9]{1,2}[-_][0-9]{2,4}$", vals) &       # day-first date
    !grepl("^[a-z][_][a-z]", vals) &                                  # t_ae_... style keys
    !grepl("REDACTED", vals, fixed = TRUE) &
    !(toupper(vals) %in% cfg$known_ids)
  if (!any(keep)) return(empty)
  data.frame(start = m[keep], end = (m + len - 1L)[keep], value = vals[keep],
             shape = gsub("[0-9]", "9", gsub("[A-Za-z]", "A", vals[keep])),
             stringsAsFactors = FALSE)
}

# Flagged candidates under `rules`: list(n, spans = data.frame(start, end, label),
# reasons). Reasons name the rule and a count, never a value.
.data_shield_context_scan <- function(text, cfg, rules, window = cfg$window) {
  none <- list(n = 0L, spans = data.frame(start = integer(), end = integer(),
                                          label = character()), reasons = character())
  if (!is.character(text) || length(text) != 1L || !nzchar(text) || !length(rules)) return(none)
  cand <- .data_shield_context_candidates(text, cfg)
  if (!nrow(cand)) return(none)
  flag <- rep(FALSE, nrow(cand)); reasons <- character()
  if ("columns" %in% rules) {
    rx <- cfg$column_regex %||% .data_shield_context_column_regex(cfg$columns)
    cm <- gregexpr(rx, text, perl = TRUE, ignore.case = TRUE)[[1L]]
    if (cm[1L] > 0L) {
      cend <- cm + attr(cm, "match.length") - 1L
      near <- .data_shield_context_within(cand$start, cend, window) |
        .data_shield_context_within(cand$end, cm, window)
      if (any(near)) {
        names_seen <- unique(toupper(regmatches(text, list(cm))[[1L]]))
        reasons <- c(reasons, sprintf("%d identifier-shaped value(s) next to %s",
                                      sum(near), paste(names_seen, collapse = ", ")))
        flag <- flag | near
      }
    }
  }
  if ("repeats" %in% rules) {
    counts <- table(cand$shape)
    many <- names(counts)[counts >= cfg$min_repeats]
    if (length(many)) {
      rep_hit <- cand$shape %in% many
      reasons <- c(reasons, sprintf("the same identifier-like format %d times",
                                    max(counts[many])))
      flag <- flag | rep_hit
    }
  }
  if (!any(flag)) return(none)
  list(n = sum(flag),
       spans = data.frame(start = cand$start[flag], end = cand$end[flag],
                          label = "context", stringsAsFactors = FALSE),
       reasons = reasons)
}

# Egress scanner (tool results, replies): replace flagged values.
.data_shield_context_scanner <- function(cfg) {
  force(cfg)
  function(text, context) {
    hit <- .data_shield_context_scan(text, cfg, cfg$output_rules, cfg$output_window)
    if (!hit$n)
      return(list(sanitized = text, valid = TRUE, score = 0,
                  spans = hit$spans, action = "pass"))
    sanitized <- if (identical(cfg$on_output, "block"))
      sprintf("[data_shield] output blocked: %s.", paste(hit$reasons, collapse = "; "))
    else .data_shield_redact_spans(text, hit$spans, cfg$replacement)
    list(sanitized = sanitized, valid = FALSE, score = min(1, hit$n / 5),
         spans = hit$spans, action = cfg$on_output)
  }
}
