# ---------------------------------------------------------------------------
# Rule files chosen by the host (codeagent_client(rule_files =))
# ---------------------------------------------------------------------------
# By default rule files are discovered as in Claude Code: `.claude/rules/**/*.md`
# and `.codeagent/rules/**/*.md` at each level from `cwd` up (and `~/.claude/
# rules/` with the user setting source). A host may instead name where its
# rules are, as it names its skills with skill_source(): a rules directory, a
# project root, or single files, all or a selection. The files keep the
# default format (optional YAML frontmatter, never sent to the model; a
# `paths:` rule is file-scoped and not loaded).

#' Choose rule files from one source
#'
#' An entry for `codeagent_client(rule_files = list(...))`: the rule files of
#' one place, all or some of them -- the rules counterpart of [skill_source()].
#' Rule files have the same format as Claude Code's `.claude/rules/*.md`: an
#' optional YAML frontmatter (not sent to the model) and the rule text.
#'
#' @param path Character(1). A rules directory (every `.md` inside,
#'   recursively), a project root (its `.claude/rules` and `.codeagent/rules`),
#'   or a single `.md` file. Relative paths resolve against `cwd`.
#' @param select `TRUE` (default) for every rule there; a character vector of
#'   rule names (the file path below the directory without `.md`, e.g.
#'   `"C1"` or `"safety/C1"`); or a `function(meta, name)` returning `TRUE` to
#'   load the rule, where `meta` is the rule's frontmatter as a list (empty
#'   when it has none) -- e.g. `function(meta, name) identical(meta$status,
#'   "confirmed")`. An unknown name is an error listing the available ones.
#' @param namespace `NULL` (default) or a short label used in the source
#'   comment of each rule in the prompt (`<!-- source: <namespace>/C1.md -->`;
#'   without it the directory's name).
#' @return An object of class `codeagent_rule_source`.
#' @examples
#' rule_source("agent/rules")
#' rule_source("agent/rules", select = function(meta, name) isTRUE(meta$active))
#' @export
rule_source <- function(path, select = TRUE, namespace = NULL) {
  if (!is.character(path) || length(path) != 1L || is.na(path) || !nzchar(path))
    stop("`path` must be a single file or directory path.", call. = FALSE)
  if (!isTRUE(select) && !is.function(select) &&
      (!is.character(select) || !length(select) || anyNA(select) || any(!nzchar(select))))
    stop("`select` must be TRUE, a character vector of rule names, or a function(meta, name).", call. = FALSE)
  if (!is.null(namespace) &&
      (!is.character(namespace) || length(namespace) != 1L ||
       !grepl("^[A-Za-z0-9][A-Za-z0-9_.-]*$", namespace)))
    stop("`namespace` must be NULL or a short label of letters, digits, '.', '_' or '-'.", call. = FALSE)
  structure(list(path = path, select = select, namespace = namespace), class = "codeagent_rule_source")
}

#' @export
print.codeagent_rule_source <- function(x, ...) {
  sel <- if (isTRUE(x$select)) "all" else if (is.function(x$select)) "selected by a function" else paste(x$select, collapse = ", ")
  cat("<rule_source> ", x$path, " [", sel, "]", if (!is.null(x$namespace)) paste0(" as ", x$namespace), "\n", sep = "")
  invisible(x)
}

.check_rule_files_arg <- function(rule_files) {
  if (is.null(rule_files) || isFALSE(rule_files)) return(invisible(TRUE))
  ok <- function(e) inherits(e, "codeagent_rule_source") ||
    (is.character(e) && length(e) == 1L && !is.na(e) && nzchar(e))
  entries <- if (inherits(rule_files, "codeagent_rule_source")) list(rule_files)
             else if (is.character(rule_files)) as.list(rule_files) else rule_files
  if (!is.list(entries) || !length(entries) || !all(vapply(entries, ok, logical(1L))))
    stop("`rule_files` must be NULL, FALSE, or a character vector of rule directories / files, ",
         "or a list of rule_source() entries and such strings.", call. = FALSE)
  invisible(TRUE)
}

# A rule file's frontmatter as a list (empty when none or unreadable).
.rule_frontmatter <- function(lines) {
  if (length(lines) < 2L || !identical(trimws(lines[1L]), "---")) return(list())
  end_idx <- which(trimws(lines[-1L]) == "---")[1L] + 1L
  if (is.na(end_idx) || end_idx < 3L) return(list())
  fm <- tryCatch(yaml::yaml.load(paste(lines[2L:(end_idx - 1L)], collapse = "\n")), error = function(e) NULL)
  if (is.list(fm)) fm else list()
}

# The rule files of the host's sources, in order: list(path, label) each.
# Within a directory, files are ordered by path (as discovery does).
.resolve_rule_files <- function(rule_files, cwd = getwd()) {
  if (is.null(rule_files) || isFALSE(rule_files)) return(list())
  .check_rule_files_arg(rule_files)
  entries <- if (inherits(rule_files, "codeagent_rule_source")) list(rule_files)
             else if (is.character(rule_files)) as.list(rule_files) else rule_files
  abs_path <- function(p) if (.is_absolute_path(p)) path.expand(p) else file.path(cwd, p)
  out <- list()
  for (e in entries) {
    src <- if (inherits(e, "codeagent_rule_source")) e else rule_source(e)
    p <- abs_path(src$path)
    files <- character(0); base <- NULL
    if (file.exists(p) && !dir.exists(p)) {
      if (!grepl("\\.md$", p)) stop("Rule file must be a .md file: ", src$path, call. = FALSE)
      files <- p; base <- dirname(p)
    } else if (dir.exists(p)) {
      sub <- file.path(p, c(file.path(".claude", "rules"), file.path(".codeagent", "rules")))
      roots <- if (any(dir.exists(sub))) sub[dir.exists(sub)] else p
      for (r in roots) files <- c(files, file.path(r, sort(list.files(r, pattern = "\\.md$", recursive = TRUE))))
      base <- if (length(roots) == 1L) roots else p
    } else {
      stop("Rule source not found: ", src$path, call. = FALSE)
    }
    rel <- function(f) {
      b <- normalizePath(base, mustWork = FALSE); n <- normalizePath(f, mustWork = FALSE)
      if (startsWith(n, paste0(b, "/"))) substring(n, nchar(b) + 2L) else basename(f)
    }
    names_ <- sub("\\.md$", "", vapply(files, rel, ""))
    if (is.character(src$select)) {
      unknown <- setdiff(src$select, names_)
      if (length(unknown))
        stop("Unknown rule", if (length(unknown) > 1L) "s", " in ", src$path, ": ",
             paste0("'", unknown, "'", collapse = ", "), ". Available there: ",
             if (length(names_)) paste(names_, collapse = ", ") else "(none)", call. = FALSE)
      keep <- names_ %in% src$select
    } else if (is.function(src$select)) {
      keep <- vapply(seq_along(files), function(i) {
        lines <- tryCatch(readLines(files[i], warn = FALSE, encoding = "UTF-8"), error = function(e) character(0))
        isTRUE(src$select(.rule_frontmatter(lines), names_[i]))
      }, logical(1L))
    } else keep <- rep(TRUE, length(files))
    label <- src$namespace %||% basename(normalizePath(base, mustWork = FALSE))
    for (i in which(keep))
      out[[length(out) + 1L]] <- list(path = files[i], label = paste0(label, "/", names_[i], ".md"))
  }
  out
}
