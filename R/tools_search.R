#' @title Search Tools
#' @description Glob, Grep, LS -- file/content search.
#' @name tools_search
#' @keywords internal
NULL

# A glob may contain wildcards, but its lexical path components must stay below
# the separately canonicalized base directory. Matched symlinks are checked
# again after expansion by glob_tool().
.glob_pattern_is_confined <- function(pattern) {
  if (!is.character(pattern) || length(pattern) != 1L || is.na(pattern) ||
      !nzchar(pattern))
    return(FALSE)
  normalized <- gsub("\\", "/", path.expand(pattern), fixed = TRUE)
  if (grepl("^(?:[A-Za-z]:/|//|/|~(?:/|$))", normalized, perl = TRUE))
    return(FALSE)
  parts <- strsplit(normalized, "/", fixed = TRUE)[[1L]]
  !any(parts %in% "..")
}

#' Create the Glob tool
#'
#' @param cwd Character. Fixed base directory for relative paths.
#' @return An `ellmer::tool()` object.
#' @export
glob_tool <- function(cwd = getwd()) {
  cwd <- .canonical_security_path(cwd, cwd, allow_missing = FALSE)
  ellmer::tool(
    name = "Glob",
    fun = function(pattern, path = NULL, `_intent` = NULL) {
      base <- tryCatch(
        .canonical_security_path(path %||% ".", cwd, allow_missing = FALSE),
        error = function(e) NULL
      )
      if (is.null(base)) return("[Error] Directory not found or unsafe.")
      if (!.glob_pattern_is_confined(pattern))
        return("[Error] Glob pattern must stay within its base directory.")
      tryCatch({
        # Use portable ** implementation when the pattern contains **.
        # Sys.glob() handles simple patterns (no **) reliably on all platforms.
        files <- if (grepl("**", pattern, fixed = TRUE)) {
          .glob_with_starstar(base, pattern)
        } else {
          Sys.glob(file.path(base, pattern))
        }
        if (length(files) == 0L) return("No files matched.")
        files <- vapply(files, .canonical_security_path, character(1L),
                        root = base, allow_missing = FALSE)
        if (any(!vapply(files, .path_is_within, logical(1L), root = base)))
          return("[Error] Glob match escaped its base directory.")
        files <- unique(files)
        result <- paste(files, collapse = "\n")
        result <- truncate_tool_result(result, "Glob")
        n <- length(files)
        .artifact_tool_result(
          result,
          kind     = "text",
          icon     = "search",
          title    = htmltools::HTML(sprintf(
            "Glob <code>%s</code> (%d file%s)",
            htmltools::htmlEscape(pattern), n,
            if (n == 1L) "" else "s")),
          markdown = paste0("```\n", result, "\n```"),
          payload  = list(text = result)
        )
      }, error = function(e) {
        paste0("[Error] ", conditionMessage(e))
      })
    },
    description = paste0(
      "Find files matching a glob pattern (e.g. '**/*.R', 'tests/*.test.R'). ",
      "Returns matching file paths sorted by modification time."
    ),
    arguments = list(
      pattern = ellmer::type_string(
        "Glob pattern to match files against.", required = TRUE),
      path    = ellmer::type_string(
        "Base directory to search in. Defaults to working directory.",
        required = FALSE),
      `_intent` = ellmer::type_string(
        "Brief description of what files are being searched for.", required = FALSE)
    ),
    annotations = ellmer::tool_annotations(
      title          = "Glob",
      read_only_hint = TRUE
    )
  )
}

# ---------------------------------------------------------------------------
# File walking for Grep / Glob without ripgrep
# ---------------------------------------------------------------------------

# Directory names (glob patterns) that Grep and recursive Glob skip at any depth
# below the search root. Without this, a project with an renv library or a big
# data folder is walked file by file: on a network file system that took minutes.
.SEARCH_EXCLUSIONS_DEFAULT <- c(
  ".git", ".hg", ".svn", ".Rproj.user", "*.Rcheck", "renv", "packrat",
  "node_modules", ".venv", "venv", "__pycache__", ".pytest_cache",
  ".mypy_cache", ".ruff_cache", ".sass-cache", ".ipynb_checkpoints"
)

# Directories skipped by Grep and recursive Glob.
# `options(codeagent.search_exclusions =)` replaces the list; include
# "DEFAULT" in it to keep the built-in names and add your own, e.g.
# c("DEFAULT", "test", "data"). Entries are directory-name glob patterns
# matched at any depth below the search root (never the root itself).
.search_exclusions <- function() {
  opt <- getOption("codeagent.search_exclusions")
  if (is.null(opt)) return(.SEARCH_EXCLUSIONS_DEFAULT)
  opt <- as.character(opt)
  if ("DEFAULT" %in% opt) {
    i <- match("DEFAULT", opt)
    opt <- c(opt[seq_len(i - 1L)], .SEARCH_EXCLUSIONS_DEFAULT, opt[-seq_len(i)])
  }
  unique(opt[nzchar(opt)])
}

# Which backend Grep uses: ripgrep, system grep (in parallel batches), or base R.
# options(codeagent.grep_backend = "rg" | "grep" | "r") forces one (tests).
.grep_backend <- function() {
  forced <- getOption("codeagent.grep_backend")
  if (!is.null(forced)) return(match.arg(forced, c("rg", "grep", "r")))
  if (nzchar(Sys.which("rg"))) return("rg")
  if (nzchar(Sys.which("grep")) && nzchar(Sys.which("find"))) return("grep")
  "r"
}

# Does this grep accept -P (Perl regex, closest to ripgrep's syntax)? Cached.
.grep_perl_ok <- local({
  ok <- NULL
  function() {
    if (is.null(ok)) {
      res <- tryCatch(
        processx::run("grep", c("-P", "-q", "x", "--", "/dev/null"),
                      error_on_status = FALSE, stdout = "|", stderr = "|"),
        error = function(e) list(status = 2L))
      ok <<- res$status %in% c(0L, 1L)
    }
    ok
  }
})

# Files under `base`, skipping excluded directories and, like ripgrep and
# list.files(), hidden files and directories below `base` (unless
# options(codeagent.search_hidden = TRUE)). `glob` (no "/") filters by file
# name; a glob with "/" filters by path relative to `base`. Uses `find` with
# -prune when available, else a pruning walk in R. A file `base` is returned
# as is.
.search_files <- function(base, glob = NULL, exclusions = .search_exclusions()) {
  if (!dir.exists(base)) return(if (file.exists(base)) base else character(0))
  if (!isTRUE(getOption("codeagent.search_hidden", FALSE)))
    exclusions <- unique(c(exclusions, ".*"))
  name_glob <- !is.null(glob) && !grepl("/", glob, fixed = TRUE)
  files <- NULL
  if (nzchar(Sys.which("find")) &&
      !identical(getOption("codeagent.grep_backend"), "r")) {
    prune <- if (length(exclusions))
      c("(", "-type", "d", "(",
        as.vector(rbind("-o", "-name", exclusions))[-1L],
        ")", "-prune", ")", "-o")
    args <- c(base, "-mindepth", "1", prune, "-type", "f",
              if (".*" %in% exclusions) c("!", "-name", ".*"),
              if (name_glob) c("-name", glob), "-print")
    files <- tryCatch({
      out <- processx::run("find", args, error_on_status = FALSE,
                           stdout = "|", stderr = "|")$stdout
      f <- strsplit(out, "\n", fixed = TRUE)[[1L]]
      f[nzchar(f)]
    }, error = function(e) NULL)
  }
  if (is.null(files)) {
    files <- .walk_files_r(base, exclusions)
    if (".*" %in% exclusions) files <- files[!startsWith(basename(files), ".")]
    if (name_glob) files <- files[grepl(utils::glob2rx(glob), basename(files))]
  }
  if (!is.null(glob) && !name_glob) {
    rel <- substring(files, nchar(base) + 2L)
    files <- files[grepl(utils::glob2rx(glob), rel)]
  }
  sort(files)
}

# Base-R walk that never descends into an excluded directory.
.walk_files_r <- function(base, exclusions = .search_exclusions()) {
  rx <- if (length(exclusions))
    paste0("(", paste(utils::glob2rx(exclusions), collapse = ")|("), ")")
  out <- character(0)
  queue <- base
  while (length(queue)) {
    d <- queue[[1L]]
    queue <- queue[-1L]
    entries <- list.files(d, full.names = TRUE, all.files = TRUE, no.. = TRUE)
    if (!length(entries)) next
    is_dir <- dir.exists(entries)
    keep_dir <- is_dir
    if (!is.null(rx)) keep_dir <- keep_dir & !grepl(rx, basename(entries))
    out <- c(out, entries[!is_dir])
    queue <- c(queue, entries[keep_dir])
  }
  out
}

# Run grep over `files` in batches, several processes at a time (on a network
# file system the time is per-file latency, which parallel batches hide).
# Returns output lines in file order, or a list(error=) on a regex error.
.grep_files <- function(files, pattern, output_mode, ignore_case, line_numbers,
                        batch = 64L,
                        jobs = getOption("codeagent.search_jobs", 8L)) {
  if (!length(files)) return(character(0))
  flags <- c(
    "-H", "-I", "-s", "--color=never",
    if (.grep_perl_ok()) "-P" else "-E",
    if (isTRUE(ignore_case)) "-i",
    switch(output_mode,
      files_with_matches = "-l",
      count              = "-c",
      if (isTRUE(line_numbers)) "-n")
  )
  chunks <- split(files, ceiling(seq_along(files) / batch))
  results <- vector("list", length(chunks))
  running <- list()
  next_i <- 1L
  collect <- function(k) {
    p <- running[[k]]$proc
    p$wait()
    out <- p$read_all_output()
    status <- p$get_exit_status()
    err <- if (identical(status, 2L) && !nzchar(out)) p$read_all_error() else ""
    results[[running[[k]]$i]] <<- list(out = out, err = err)
  }
  while (next_i <= length(chunks) || length(running)) {
    while (length(running) < max(1L, as.integer(jobs)) && next_i <= length(chunks)) {
      running[[length(running) + 1L]] <- list(
        i = next_i,
        proc = processx::process$new(
          "grep", c(flags, "-e", pattern, "--", chunks[[next_i]]),
          stdout = "|", stderr = "|"))
      next_i <- next_i + 1L
    }
    collect(1L)
    running <- running[-1L]
  }
  errs <- unique(unlist(lapply(results, `[[`, "err")))
  errs <- errs[nzchar(errs)]
  lines <- unlist(lapply(results, function(r) strsplit(r$out, "\n", fixed = TRUE)[[1L]]))
  lines <- lines[nzchar(lines)]
  if (!length(lines) && length(errs))
    return(list(error = trimws(strsplit(errs[[1L]], "\n", fixed = TRUE)[[1L]][[1L]])))
  if (identical(output_mode, "count")) lines <- lines[!grepl(":0$", lines)]
  lines
}

# ---------------------------------------------------------------------------
# Grep tool
# ---------------------------------------------------------------------------

#' Create the Grep tool
#'
#' Uses `rg` (ripgrep) if available, falls back to base R `grep`.
#'
#' @param cwd Character. Fixed base directory for relative paths.
#' @return An `ellmer::tool()` object.
#' @export
grep_tool <- function(cwd = getwd()) {
  cwd <- .canonical_security_path(cwd, cwd, allow_missing = FALSE)
  ellmer::tool(
    name = "Grep",
    fun = function(pattern, path = NULL, glob = NULL,
                   output_mode = "content", `-i` = FALSE, `-n` = TRUE,
                   head_limit = 250L, offset = 0L, multiline = FALSE,
                   `_intent` = NULL) {
      base <- tryCatch(
        .canonical_security_path(path %||% ".", cwd, allow_missing = FALSE),
        error = function(e) NULL
      )
      if (is.null(base)) return("[Error] File or directory not found or unsafe.")
      limit <- as.integer(head_limit)
      off   <- as.integer(offset)

      # ripgrep when installed; else system grep over a pruned file list, in
      # parallel batches; else base R. All three skip .search_exclusions().
      backend <- .grep_backend()
      if (identical(backend, "rg")) {
        rg_path <- Sys.which("rg")
        # Choose rg flag based on output_mode
        mode_flag <- switch(output_mode,
          files_with_matches = "--files-with-matches",
          count              = "--count",
          NULL  # content mode: no extra flag
        )
        # Build argument list as a character vector to avoid shell injection.
        # Use processx::run() with argument array (not system2) so shell
        # metacharacters in pattern/glob are never interpreted. Add "--" to
        # prevent the pattern from being parsed as an rg flag. Add "--no-config"
        # so a project-level .ripgreprc cannot alter rg's behaviour.
        excl <- .search_exclusions()
        args <- c(
          mode_flag,
          if (isTRUE(`-i`)) "--ignore-case",
          if (identical(output_mode, "content") && isTRUE(`-n`)) "--line-number",
          if (isTRUE(multiline)) c("--multiline", "--multiline-dotall"),
          if (!is.null(glob)) c("--glob", glob),
          if (length(excl)) as.vector(rbind("--glob", paste0("!", excl, "/"))),
          "--color=never",
          "--no-config",
          "--",
          pattern, base
        )
        args <- args[!vapply(args, is.null, logical(1))]
        out <- tryCatch({
          stdout <- processx::run(
            rg_path, args, stdout = "|", stderr = "|",
            error_on_status = FALSE)$stdout
          lines <- strsplit(stdout %||% "", "\n", fixed = TRUE)[[1L]]
          lines[nzchar(lines)]
        }, error = function(e) character(0))
      } else if (identical(backend, "grep") && !isTRUE(multiline)) {
        out <- .grep_files(.search_files(base, glob), pattern, output_mode,
                           ignore_case = `-i`, line_numbers = `-n`)
        if (is.list(out)) return(paste0("[Error] grep: ", out$error))
      } else {
        # Fallback: pruned file list + base grep
        files <- .search_files(base, glob)
        out <- character(0)
        for (f in files) {
          lines <- tryCatch(readLines(f, warn = FALSE),
                            error = function(e) character(0))
          hits  <- grep(pattern, lines, value = FALSE,
                        ignore.case = isTRUE(`-i`))
          if (length(hits)) {
            out <- c(out, switch(output_mode,
              files_with_matches = f,
              count              = paste0(f, ":", length(hits)),
              # content (default): filepath:linenum:content or filepath:content
              paste0(if (isTRUE(`-n`)) paste0(f, ":", hits, ":") else paste0(f, ":"),
                     lines[hits])
            ))
          }
        }
        # Deduplicate for files_with_matches fallback
        if (identical(output_mode, "files_with_matches"))
          out <- unique(out)
      }

      # Apply offset + limit
      if (off > 0L) out <- if (length(out) > off) out[(off + 1L):length(out)] else character(0)
      if (length(out) > limit) out <- out[seq_len(limit)]
      if (length(out) == 0L) return("No matches found.")
      result <- paste(out, collapse = "\n")
      result <- truncate_tool_result(result, "Grep")
      n_hits <- length(out)
      .artifact_tool_result(
        result,
        kind     = "text",
        icon     = "search",
        title    = htmltools::HTML(sprintf(
          "Grep <code>%s</code> (%d match%s)",
          htmltools::htmlEscape(pattern), n_hits,
          if (n_hits == 1L) "" else "es")),
        markdown = paste0("```\n", result, "\n```"),
        payload  = list(text = result)
      )
    },
    description = paste0(
      "Search file contents using a regex pattern (ripgrep if available). ",
      "Returns matching lines with file paths and line numbers."
    ),
    arguments = list(
      pattern     = ellmer::type_string(
        "Regular expression pattern to search for.", required = TRUE),
      path        = ellmer::type_string(
        "File or directory to search in.", required = FALSE),
      glob        = ellmer::type_string(
        "Glob pattern to filter files (e.g. '*.R').", required = FALSE),
      output_mode = ellmer::type_enum(
        values = c("content", "files_with_matches", "count"),
        description = "Output format.", required = FALSE),
      `-i`        = ellmer::type_boolean(
        "Case-insensitive search.", required = FALSE),
      `-n`        = ellmer::type_boolean(
        "Show line numbers (default TRUE).", required = FALSE),
      head_limit  = ellmer::type_number(
        "Max lines to return (default 250).", required = FALSE),
      offset      = ellmer::type_number(
        "Skip first N results.", required = FALSE),
      multiline   = ellmer::type_boolean(
        "Enable multiline matching.", required = FALSE),
      `_intent` = ellmer::type_string(
        "Brief description of what is being searched for.", required = FALSE)
    ),
    annotations = ellmer::tool_annotations(
      title          = "Grep",
      read_only_hint = TRUE
    )
  )
}

# ---------------------------------------------------------------------------
# LS tool
# ---------------------------------------------------------------------------

#' Create the LS tool
#'
#' @param cwd Character. Fixed base directory for relative paths.
#' @return An `ellmer::tool()` object.
#' @export
ls_tool <- function(cwd = getwd()) {
  cwd <- .canonical_security_path(cwd, cwd, allow_missing = FALSE)
  ellmer::tool(
    name = "LS",
    fun = function(path = ".", ignore_patterns = NULL, `_intent` = NULL) {
      base <- tryCatch(
        .canonical_security_path(path, cwd, allow_missing = FALSE),
        error = function(e) NULL
      )
      if (is.null(base))
        return(paste0("[Error] Directory not found: ", path))
      if (!dir.exists(base))
        return(paste0("[Error] Directory not found: ", path))
      tryCatch({
        entries <- list.files(base, all.files = TRUE, no.. = TRUE,
                              include.dirs = TRUE)
        # Apply ignore patterns
        if (!is.null(ignore_patterns)) {
          for (pat in ignore_patterns)
            entries <- entries[!grepl(pat, entries)]
        }
        # Annotate directories
        annotated <- vapply(entries, function(e) {
          full <- file.path(base, e)
          if (dir.exists(full)) paste0(e, "/") else e
        }, character(1))
        result <- paste(annotated, collapse = "\n")
        result <- truncate_tool_result(result, "LS")
        n <- length(annotated)
        dname <- if (path == ".") "." else basename(path)
        .artifact_tool_result(
          result,
          kind     = "text",
          icon     = "folder",
          title    = htmltools::HTML(sprintf(
            "LS <code>%s</code> (%d entr%s)",
            htmltools::htmlEscape(dname), n,
            if (n == 1L) "y" else "ies")),
          markdown = paste0("```\n", result, "\n```"),
          payload  = list(text = result)
        )
      }, error = function(e) {
        paste0("[Error] ", conditionMessage(e))
      })
    },
    description = "List files and directories at a given path.",
    arguments   = list(
      path            = ellmer::type_string(
        "Directory path to list (default current directory).",
        required = FALSE),
      ignore_patterns = ellmer::type_array(
        items = ellmer::type_string(),
        description = "Regex patterns of entries to exclude.",
        required = FALSE),
      `_intent` = ellmer::type_string(
        "Brief description of why this directory is being listed.", required = FALSE)
    ),
    annotations = ellmer::tool_annotations(
      title          = "LS",
      read_only_hint = TRUE
    )
  )
}

# ---------------------------------------------------------------------------
# Helper: register all builtin tools to a chat object
# ---------------------------------------------------------------------------

#' Register all built-in tools to an ellmer Chat object
#'
#' @param chat An `ellmer::Chat` object.
#' @param mode Character. Permission mode.
#' @param rules List. Permission rules.
#' @param ask_fn Function or NULL. Called when permission is `"ask"`.
#' @param skip_file_tools Logical. Skip Read/Write/Edit/MultiEdit/Glob/Grep/LS
#'   (register only Bash) when btw file tools handle files (Path A).
#' @param sandbox List or NULL. Bash sandbox profile (see [.sandbox_profile()]);
#'   passed through to [bash_tool()].
#' @return Invisibly returns `chat`.
