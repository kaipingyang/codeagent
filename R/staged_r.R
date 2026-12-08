# ---------------------------------------------------------------------------
# staged_r: R code run first on simulated data, then on the real data
# ---------------------------------------------------------------------------
# A restricted alternative to RunR for hosts whose data the model must not
# see. The model writes code and runs it on simulated data (stage "sim"),
# seeing everything; then the same code -- checked by hash -- runs on the real
# data (stage "real"): the result goes to the user only, the model gets
# success or a fixed failure class. Where the code runs is the host's choice
# (`run_sim`, `run_real`); codeagent checks the code, keeps the stages apart
# and decides what reaches the model.

#' Default function allow list for [staged_r_tool()]
#'
#' Base computing, string and date functions, plus every export of the given
#' packages that are installed. File, connection, process, environment,
#' evaluation and option functions are never allowed (see
#' [staged_r_check()]), whatever is listed here.
#'
#' @param packages Character. Packages whose exports are allowed.
#' @param extra Character. More function names to allow.
#' @return A character vector of allowed function names (`name` or
#'   `pkg::name`).
#' @export
staged_r_allow <- function(packages = c("dplyr", "tidyr", "stringr", "lubridate", "forcats", "purrr", "tibble", "ggplot2"),
                           extra = character()) {
  base <- c(
    "(", "{", "[", "[[", "$", "<-", "=", "if", "else", "for", "while", "repeat", "break", "next", "function", "return",
    "~", "%>%", "|>", "+", "-", "*", "/", "^", "%%", "%/%", "%in%", "==", "!=", "<", ">", "<=", ">=", "&", "|", "!", "&&", "||", ":",
    "c", "list", "vector", "logical", "integer", "numeric", "double", "character", "factor", "levels", "droplevels",
    "nlevels", "as.factor", "as.integer", "as.numeric", "as.double", "as.character", "as.logical", "as.Date",
    "is.na", "is.null", "is.numeric", "is.character", "is.factor", "is.finite", "is.element", "anyNA", "complete.cases",
    "length", "nrow", "ncol", "dim", "names", "colnames", "rownames", "setNames", "unname", "seq", "seq_len",
    "seq_along", "rev", "sort", "order", "rank", "unique", "duplicated", "table", "tabulate", "cut", "findInterval",
    "sum", "mean", "median", "min", "max", "range", "var", "sd", "quantile", "prod", "cumsum", "cumprod", "cummax",
    "cummin", "abs", "sqrt", "exp", "log", "log10", "log2", "round", "signif", "floor", "ceiling", "trunc", "pmin",
    "pmax", "any", "all", "which", "which.max", "which.min", "ifelse", "switch", "match", "nchar", "toupper",
    "tolower", "substr", "substring", "paste", "paste0", "sprintf", "format", "formatC", "trimws", "strsplit",
    "grepl", "sub", "gsub", "regmatches", "regexpr", "gregexpr", "startsWith", "endsWith", "sprintf", "rep",
    "head", "tail", "merge", "rbind", "cbind", "data.frame", "as.data.frame", "subset", "transform", "with",
    "aggregate", "split", "unsplit", "lapply", "sapply", "vapply", "mapply", "Map", "Reduce", "Filter", "tapply",
    "apply", "difftime", "Sys.Date", "weekdays", "months", "julian", "ISOdate", "nlevels", "stopifnot",
    "stop", "warning", "identity", "invisible", "print", "summary", "is.data.frame", "inherits", "attr", "structure",
    "unlist", "array", "matrix", "t", "crossprod", "outer", "diff", "scale", "cor", "xtabs", "prop.table",
    "proportions", "round", "Negate", "isTRUE", "isFALSE", "nzchar", "rowSums", "colSums", "rowMeans", "colMeans")
  exports <- unlist(lapply(packages, function(p)
    if (requireNamespace(p, quietly = TRUE)) c(getNamespaceExports(p), paste0(p, "::", getNamespaceExports(p)))))
  unique(c(base, exports, extra))
}

# Never allowed: files, connections, processes, evaluation, environments,
# options, packages, the session -- whatever an allow list says.
.STAGED_R_DENY <- c(
  "system", "system2", "shell", "Sys.setenv", "Sys.getenv", "Sys.setlocale", "Sys.sleep", "Sys.chmod",
  "file", "url", "gzfile", "bzfile", "xzfile", "unz", "pipe", "fifo", "socketConnection", "open", "close",
  "readLines", "writeLines", "readRDS", "saveRDS", "load", "save", "read.csv", "write.csv", "read.table",
  "write.table", "scan", "sink", "cat", "dput", "dget", "dump", "source", "sys.source", "file.exists",
  "list.files", "dir", "file.remove", "unlink", "file.copy", "file.rename", "dir.create", "download.file",
  "eval", "evalq", "parse", "deparse", "str2lang", "str2expression", "expression", "quote", "bquote", "substitute",
  "body", "body<-", "formals", "formals<-", "environment", "environment<-", "as.environment", "new.env",
  "globalenv", "emptyenv", "parent.frame", "parent.env", "sys.call", "sys.function", "sys.frames", "match.fun",
  "get", "get0", "mget", "exists", "assign", "rm", "attach", "detach", "library", "require", "requireNamespace",
  "loadNamespace", "getNamespace", "asNamespace", "options", "getOption", "Recall", "on.exit", "reg.finalizer",
  "Rprof", "trace", "untrace", "browser", "invokeRestart", "lockBinding", "unlockBinding", "makeActiveBinding",
  "setTimeLimit", "gc", "q", "quit", "Sys.time", "proc.time", "date", "Encoding", "rawToChar", "charToRaw",
  "serialize", "unserialize", "do.call", "Vectorize", "local", "with_env", "rlang::eval_tidy", "rlang::exec",
  "purrr::exec", "purrr::invoke", "<<-", "->>", ":::", "@", "slot", "setRefClass", "R6Class", "<-.environment")

# The function argument of higher-order functions: a string there names a
# function and would bypass the allow list (sapply(x, "system")).
.STAGED_R_HIGHER <- c("lapply", "sapply", "vapply", "mapply", "Map", "Reduce", "Filter", "tapply", "apply",
                      "aggregate", "outer", "map", "map_chr", "map_dbl", "map_int", "map_lgl", "map_dfr",
                      "map_dfc", "map2", "pmap", "imap", "walk", "across", "summarise_all", "mutate_all",
                      "mutate_at", "summarise_at", "mutate_if", "summarise_if", "group_map", "modify")

#' Check R code for [staged_r_tool()]
#'
#' Parses `code` and checks every function it calls (and every name it
#' refers to) against `allow` and the fixed deny list: no file, connection,
#' process, evaluation, environment, option or package function, no `:::`, no
#' `<<-`, and no function named by a string in a higher-order call. Functions
#' the code itself defines may be called. Never evaluates the code.
#'
#' @param code Character(1). R code.
#' @param allow Character. Allowed function names, see [staged_r_allow()].
#' @return `NULL` when the code passes, else a character vector of reasons.
#' @export
staged_r_check <- function(code, allow = staged_r_allow()) {
  ex <- tryCatch(parse(text = code, keep.source = FALSE), error = function(e) e)
  if (inherits(ex, "error")) return(paste("The code does not parse:", conditionMessage(ex)))
  if (!length(ex)) return("The code is empty.")
  own <- character()           # functions the code defines: f <- function(...)
  find_own <- function(e) {
    if (!is.call(e)) return(invisible())
    if (identical(e[[1L]], as.name("<-")) || identical(e[[1L]], as.name("=")))
      if (is.name(e[[2L]]) && is.call(e[[3L]]) && identical(e[[3L]][[1L]], as.name("function")))
        own <<- c(own, as.character(e[[2L]]))
    args <- as.list(e)[-1L]
    for (i in seq_along(args)) if (!identical(args[[i]], quote(expr = ))) find_own(args[[i]])
  }
  for (e in ex) find_own(e)
  bad <- character()
  head_name <- function(h) {
    if (is.name(h)) return(as.character(h))
    if (is.call(h) && (identical(h[[1L]], as.name("::")) || identical(h[[1L]], as.name(":::"))))
      return(paste0(as.character(h[[2L]]), as.character(h[[1L]]), as.character(h[[3L]])))
    NA_character_
  }
  walk <- function(e) {
    if (is.name(e)) {
      nm <- as.character(e)
      if (nm %in% .STAGED_R_DENY) bad <<- c(bad, sprintf("`%s` is not allowed", nm))
      return(invisible())
    }
    if (!is.call(e)) return(invisible())
    h <- head_name(e[[1L]])
    if (is.na(h)) {
      bad <<- c(bad, "a function computed by an expression may not be called")
    } else if (grepl(":::", h, fixed = TRUE)) {
      bad <<- c(bad, sprintf("`%s` (:::) is not allowed", h))
    } else if (h %in% .STAGED_R_DENY || sub("^.*::", "", h) %in% .STAGED_R_DENY) {
      bad <<- c(bad, sprintf("`%s` is not allowed", h))
    } else if (!h %in% c(allow, own)) {
      bad <<- c(bad, sprintf("`%s` is not on the allow list", h))
    }
    if (!is.na(h) && sub("^.*::", "", h) %in% .STAGED_R_HIGHER) {
      strs <- Filter(function(a) is.character(a) && length(a) == 1L, as.list(e)[-1L])
      if (any(vapply(strs, function(a) exists(a, mode = "function"), logical(1L))))
        bad <<- c(bad, sprintf("`%s` with a function named by a string is not allowed", h))
    }
    args <- as.list(e)[-1L]
    for (i in seq_along(args)) if (!identical(args[[i]], quote(expr = ))) walk(args[[i]])
  }
  for (e in ex) walk(e)
  bad <- unique(bad)
  if (length(bad)) bad else NULL
}

# The same code, however it is laid out: a hash of its parsed form.
.staged_r_hash <- function(code) {
  ex <- parse(text = code, keep.source = FALSE)
  txt <- paste(vapply(ex, function(e) paste(deparse(e, width.cutoff = 500L), collapse = "\n"), ""), collapse = "\n")
  rlang::hash(txt)
}

#' Failure class of a real-data run
#'
#' The only thing the model learns about a failure on the real data: one of
#' `"timeout"`, `"too_large"`, `"missing_column"`, `"empty_result"`,
#' `"type_error"`, `"other"`. The message itself is never passed on: it may
#' carry values.
#'
#' @param error Character(1). The error message, or a class a host already set.
#' @return Character(1).
#' @export
staged_r_error_class <- function(error) {
  e <- as.character(error %||% "")[1L]
  if (e %in% c("timeout", "too_large", "missing_column", "empty_result", "type_error", "other")) return(e)
  if (grepl("elapsed time limit|time limit|timeout", e, ignore.case = TRUE)) return("timeout")
  if (grepl("too large|cannot allocate|too many rows", e, ignore.case = TRUE)) return("too_large")
  if (grepl("object '.*' not found|Column `.*` (doesn't|does not) exist|undefined columns|not found in", e)) return("missing_column")
  if (grepl("0 rows|no rows|empty", e, ignore.case = TRUE)) return("empty_result")
  if (grepl("non-numeric|invalid 'type'|cannot coerce|must be (a )?(numeric|character|logical)|incompatible|argument is not", e,
            ignore.case = TRUE)) return("type_error")
  "other"
}

#' A tool that runs R code on simulated data first, then on the real data
#'
#' The restricted counterpart of RunR for data the model must not see. The
#' model calls the tool with `stage = "sim"` until the code works on the
#' simulated data (it sees the output, errors and a preview); then with
#' `stage = "real"` and the same code, which runs on the real data. The real
#' result goes to the user (in the tool card the host builds); the model gets
#' only `ok`, the result type, the columns when they equal the simulated
#' run's, or a failure class from [staged_r_error_class()].
#'
#' Code is checked with [staged_r_check()] before either stage. A real run is
#' refused unless the same code (by parsed form) succeeded on the simulated
#' data in this tool's lifetime (one tool per session), and after
#' `max_real_failures` failed real runs the tool refuses further real runs.
#'
#' @param run_sim,run_real `function(code)` run by the host: evaluate `code`
#'   on simulated / real data, wherever the data lives. Each returns (or
#'   promises) a list: `ok` (logical), `type` (`"table"` or `"figure"`),
#'   `columns` (character), `rows` (integer), `preview` (character: what the
#'   model may see of a simulated result, e.g. the first rows printed),
#'   `output` (printed output, simulated only), `error` (message), `extra`
#'   (the tool result's `extra`, e.g. the card for the user).
#' @param allow Allowed functions, see [staged_r_allow()].
#' @param max_real_failures Integer. Failed real runs allowed per tool.
#' @param name Character(1). Tool name.
#' @param description Character(1). Extra text for the tool description
#'   (which data there is, what to return).
#' @param on_run Optional `function(stage, code, result)` called after each run
#'   (audit, activity log). Its return value is ignored.
#' @return An `ellmer::ToolDef`.
#' @export
staged_r_tool <- function(run_sim, run_real, allow = staged_r_allow(), max_real_failures = 3L,
                          name = "staged_r", description = "", on_run = NULL) {
  stopifnot(is.function(run_sim), is.function(run_real))
  state <- new.env(parent = emptyenv())
  state$ok_sim <- list()      # hash -> columns of the successful simulated run
  state$real_failures <- 0L
  as_promise <- function(x) if (promises::is.promise(x)) x else promises::promise_resolve(x)
  clip <- function(x, n = 4000L) { x <- paste(as.character(x %||% ""), collapse = "\n"); if (nchar(x) > n) paste0(substr(x, 1L, n), "\n...") else x }
  result <- function(value, extra = NULL, error = NULL)
    ellmer::ContentToolResult(value = value, error = error, extra = extra %||% list())
  fn <- function(code, stage = "sim", `_intent` = "") {
    stage <- as.character(stage %||% "sim")[1L]
    if (!stage %in% c("sim", "real")) return(result(list(error = "stage must be \"sim\" or \"real\".")))
    why <- staged_r_check(code, allow)
    if (length(why)) return(result(list(stage = stage, ok = FALSE, error = paste(c("The code was not run:", why), collapse = "\n- "))))
    h <- .staged_r_hash(code)
    if (identical(stage, "real")) {
      if (is.null(state$ok_sim[[h]]))
        return(result(list(stage = "real", ok = FALSE,
          error = "Run exactly this code with stage = \"sim\" first; only code that succeeded on the simulated data runs on the real data.")))
      if (state$real_failures >= max_real_failures)
        return(result(list(stage = "real", ok = FALSE,
          error = sprintf("%d real-data runs failed in this conversation: no more real runs. Tell the user and offer the existing tools.", max_real_failures))))
    }
    run <- if (identical(stage, "sim")) run_sim else run_real
    p <- tryCatch(as_promise(run(code)), error = function(e) promises::promise_resolve(list(ok = FALSE, error = conditionMessage(e))))
    promises::then(p, function(r) {
      r <- r %||% list(ok = FALSE, error = "no result")
      if (is.function(on_run)) tryCatch(on_run(stage, code, r), error = function(e) NULL)
      if (identical(stage, "sim")) {
        if (isTRUE(r$ok)) state$ok_sim[[h]] <- as.character(r$columns %||% character())
        val <- list(stage = "sim", data = "SIMULATED", ok = isTRUE(r$ok), type = r$type, columns = r$columns, rows = r$rows,
                    preview = clip(r$preview), output = clip(r$output, 2000L),
                    error = if (!isTRUE(r$ok)) clip(r$error, 2000L),
                    next_step = if (isTRUE(r$ok)) "If this is what the user asked for, run the same code with stage = \"real\"."
                                else "Fix the code and run it again with stage = \"sim\".")
        return(result(val[!vapply(val, is.null, logical(1L))], extra = r$extra))
      }
      if (!isTRUE(r$ok)) state$real_failures <- state$real_failures + 1L
      sim_cols <- state$ok_sim[[h]]
      val <- list(stage = "real", ok = isTRUE(r$ok), type = if (isTRUE(r$ok)) r$type,
                  columns = if (isTRUE(r$ok) && identical(as.character(r$columns), sim_cols)) sim_cols,
                  error_class = if (!isTRUE(r$ok)) staged_r_error_class(r$error),
                  note = if (isTRUE(r$ok)) "The user sees the result. You do not: never state or guess its values or size."
                         else paste("It ran on the simulated data but failed on the real data; common causes are missing values",
                                    "or an empty subset. You get no details: make the code robust and try again, at most",
                                    max_real_failures - state$real_failures, "more time(s)."))
      result(val[!vapply(val, is.null, logical(1L))], extra = if (isTRUE(r$ok)) r$extra)
    })
  }
  ellmer::tool(fn, name = name,
    description = paste(
      "Run R code on SIMULATED data first (stage = \"sim\": you see the output, errors and the first rows), then the",
      "same code on the REAL data (stage = \"real\": the user sees the result, you only learn whether it worked).",
      "Use it only for what the other tools cannot do. The datasets are objects (ADSL, ADAE, ...); the last",
      "expression must be a data frame (a table) or a ggplot (a figure). No files, packages, environments or eval.",
      description),
    arguments = list(
      code = ellmer::type_string("R code; the same code for both stages."),
      stage = ellmer::type_enum(c("sim", "real"), "\"sim\" until it works, then \"real\" with the same code."),
      `_intent` = ellmer::type_string("Short phrase describing why this tool is being called.", required = FALSE)))
}
