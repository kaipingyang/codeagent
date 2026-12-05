#' @title Skill System
#' @description Progressive skill loading for codeagent.
#'   Uses btw as the discovery and loading backend.
#'   Skill format: `<name>/SKILL.md` directories (btw-compatible).
#'
#'   Discovery order (later overrides earlier):
#'   1. codeagent built-ins (inst/skills/)
#'   2. Other attached R packages with inst/skills/
#'   3. btw built-in skills
#'   4. btw user dirs (~/.config/btw/skills/, ~/.btw/skills/)
#'   5. .btw/skills/, .agents/skills/ (btw project dirs)
#'   6. ~/.codeagent/skills/ (codeagent user dir)
#'   7. .claude/skills/     (Claude Code compat)
#'   8. .codex/skills/      (Codex compat)
#'   9. .codeagent/skills/  (codeagent project dir)
#'
#'   User-global custom skills: ~/.codeagent/skills/ (or btw's ~/.btw/skills/).
#'   Project-local custom skills: .codeagent/skills/ (or .claude/skills/, .btw/skills/).
#'
#' @name skills
#' @keywords internal
NULL

# All project-local skill subdirs codeagent scans (relative to cwd).
# btw scans .btw/skills and .agents/skills only under getwd();
# we also scan them under the provided cwd for test/multi-project support.
.CODEAGENT_SKILL_SUBDIRS <- c(
  ".btw/skills",       # btw native (ensure works when cwd != getwd())
  ".agents/skills",    # btw agents dir
  ".claude/skills",    # Claude Code compat
  ".codex/skills",     # Codex compat
  ".codeagent/skills"  # codeagent's own (last: wins a same-named skill)
)

# User-level codeagent skills (~/.codeagent/skills), next to
# ~/.codeagent/CLAUDE.md and ~/.codeagent/rules/.
.codeagent_user_skill_dir <- function() file.path(path.expand("~"), ".codeagent", "skills")

# Resolve package-provided skills without requiring the package to be attached.
# btw discovers attached packages; codeagent also opts into selected Imports whose
# skills are useful even though codeagent calls them with qualified `pkg::fun()`.
.package_skill_path <- function(package) {
  system.file("skills", package = package)
}

.package_skill_dirs <- function(packages = "shiny") {
  dirs <- vapply(packages, function(package) {
    tryCatch(.package_skill_path(package), error = function(e) "")
  }, character(1L), USE.NAMES = FALSE)
  unique(dirs[nzchar(dirs) & dir.exists(dirs)])
}

# Build the full list of skill directories to scan, merging explicit package,
# btw, codeagent, user, and project paths.
.skill_dirs <- function(cwd = getwd()) {
  dirs <- character(0)

  # 1. codeagent built-ins
  pkg_skills <- system.file("skills", package = "codeagent")
  if (nzchar(pkg_skills) && dir.exists(pkg_skills))
    dirs <- c(dirs, pkg_skills)

  # 2. Skills shipped by Imports that are not attached (currently Shiny).
  dirs <- c(dirs, .package_skill_dirs("shiny"))

  # 3+4+5+6. btw built-ins + attached packages + user dirs + project dirs
  if (requireNamespace("btw", quietly = TRUE)) {
    tryCatch({
      dirs <- c(dirs, utils::getFromNamespace("btw_skills_directories", "btw")())
    }, error = function(e) NULL)
  }

  # 6. ~/.codeagent/skills/ (codeagent's user dir; btw does not know it)
  ud <- .codeagent_user_skill_dir()
  if (dir.exists(ud) && !ud %in% dirs) dirs <- c(dirs, ud)

  # 7-9. .claude/skills/, .codex/skills/, .codeagent/skills/ (not covered by btw)
  for (sub in .CODEAGENT_SKILL_SUBDIRS) {
    d <- file.path(cwd, sub)
    if (dir.exists(d) && !d %in% dirs)
      dirs <- c(dirs, d)
  }

  unique(dirs)
}

# ---------------------------------------------------------------------------
# Skill discovery -- list all skills (Level 1: metadata only)
# ---------------------------------------------------------------------------

# In-memory cache: key = cwd, value = list(sig, metas)
.skill_cache <- new.env(parent = emptyenv())

# mtime signature across all SKILL.md files
.skill_dirs_mtime_sig <- function(dirs) {
  sigs <- vapply(dirs, function(d) {
    if (!dir.exists(d)) return(0)
    files <- list.files(d, pattern = "^SKILL\\.md$",
                        recursive = TRUE, full.names = TRUE)
    if (length(files) == 0L) return(0)
    # Fold in the file count so add/remove is always detected (not only mtime
    # changes), then the mtimes themselves.
    length(files) + sum(as.numeric(file.mtime(files)))
  }, numeric(1))
  sum(sigs)
}

# ---------------------------------------------------------------------------
# Disk cache -- survives process restarts. The full btw skill scan is ~20s
# cold, so a fresh Shiny app / R session would otherwise re-pay it on every
# launch (slash typeahead, skill tool, chat all call list_skills_meta). The
# on-disk copy is keyed by cwd + the mtime signature, so it self-invalidates
# whenever any SKILL.md changes or a skill is added/removed. All disk I/O is
# best-effort (tryCatch): a missing/corrupt/unwritable cache never breaks skill
# listing -- it just falls back to a full scan.
# ---------------------------------------------------------------------------
.skill_cache_dir <- function() {
  file.path(.get_codeagent_dir(), "cache", "skills")
}

.skill_cache_file <- function(cache_key) {
  file.path(.skill_cache_dir(), paste0(cache_key, ".rds"))
}

# Return cached metas if the on-disk signature matches, else NULL.
.skill_cache_read <- function(cache_key, sig) {
  f <- .skill_cache_file(cache_key)
  if (!file.exists(f)) return(NULL)
  obj <- tryCatch(readRDS(f), error = function(e) NULL)
  if (is.null(obj) || !isTRUE(obj$sig == sig) || !is.list(obj$metas)) return(NULL)
  obj$metas
}

# Persist metas atomically (write temp + rename) so a crash/concurrent launch
# never leaves a half-written cache.
.skill_cache_write <- function(cache_key, sig, metas) {
  tryCatch({
    dir <- .skill_cache_dir()
    if (!dir.exists(dir))
      dir.create(dir, recursive = TRUE, showWarnings = FALSE)
    tmp <- tempfile(tmpdir = dir, fileext = ".rds")
    saveRDS(list(sig = sig, metas = metas), tmp)
    file.rename(tmp, .skill_cache_file(cache_key))
  }, error = function(e) NULL)
  invisible(NULL)
}

#' List skill metadata from all skill directories
#'
#' Scans all configured directories for `<name>/SKILL.md` files.
#' btw is used as the primary backend when available; codeagent-specific
#' paths (.claude/, .codex/) are merged in.
#' Results are cached per cwd; invalidated when any SKILL.md mtime changes.
#'
#' @param cwd Character. Project working directory.
#' @param skills Which skills to use: `NULL` (default) every skill discovered
#'   as above; `FALSE` none; or a character vector whose entries are skill
#'   directories (every `<name>/SKILL.md` inside; relative paths are resolved
#'   against `cwd`) and/or names of discovered skills. See the `skills`
#'   argument of [codeagent_client()].
#' @return Named list of `SkillMeta` objects (keyed by skill name).
#' @export
list_skills_meta <- function(cwd = getwd(), skills = NULL) {
  if (is.null(skills)) return(.discover_skills(cwd))
  .select_skills(skills, cwd)
}

#' Choose skills from one source
#'
#' An entry for `codeagent_client(skills = list(...))` (and
#' [list_skills_meta()]): take all or some skills from one place, optionally
#' under a namespace so that same-named skills from different projects can be
#' used side by side.
#'
#' @param path Character(1). A project root (its `.claude/skills`,
#'   `.codex/skills` and `.codeagent/skills` are used), a skills directory (every `<name>/SKILL.md`
#'   inside), or a single skill directory (contains `SKILL.md`). Relative paths
#'   resolve against `cwd`.
#' @param select `TRUE` (default) for every skill found there, or a character
#'   vector of skill names. A name that is not there is an error listing the
#'   available ones. No wildcards: each skill is named explicitly.
#' @param namespace `NULL` (default) or a short label. With a label the skills
#'   are offered as `"<namespace>:<name>"` -- the form Claude Code uses for
#'   plugin skills -- in `use_skill`, `/` commands and the prompt's skill list.
#' @return An object of class `codeagent_skill_source`.
#' @examples
#' skill_source("/path/to/ERP", select = c("parameter-guidance", "config-module"))
#' skill_source("/path/to/other", select = "parameter-guidance", namespace = "other")
#' @export
skill_source <- function(path, select = TRUE, namespace = NULL) {
  if (!is.character(path) || length(path) != 1L || is.na(path) || !nzchar(path))
    stop("`path` must be a single directory path.", call. = FALSE)
  if (!isTRUE(select) &&
      (!is.character(select) || !length(select) || anyNA(select) || any(!nzchar(select))))
    stop("`select` must be TRUE or a character vector of skill names.", call. = FALSE)
  if (is.character(select) && any(grepl("[*?]", select)))
    stop("`select` takes exact skill names; wildcards are not supported.", call. = FALSE)
  if (!is.null(namespace) &&
      (!is.character(namespace) || length(namespace) != 1L ||
       !grepl("^[A-Za-z0-9][A-Za-z0-9_.-]*$", namespace)))
    stop("`namespace` must be NULL or a short label of letters, digits, '.', '_' or '-'.",
         call. = FALSE)
  structure(list(path = path, select = select, namespace = namespace),
            class = "codeagent_skill_source")
}

#' @export
print.codeagent_skill_source <- function(x, ...) {
  cat("<skill_source> ", x$path,
      if (!isTRUE(x$select)) paste0(" [", paste(x$select, collapse = ", "), "]") else " [all]",
      if (!is.null(x$namespace)) paste0(" as ", x$namespace, ":*"), "\n", sep = "")
  invisible(x)
}

# The entries of a skills selection as a list: each a codeagent_skill_source
# or a character(1) (a skill directory or a discovered skill name).
.skills_entries <- function(skills) {
  if (inherits(skills, "codeagent_skill_source")) return(list(skills))
  if (is.character(skills)) return(as.list(skills))
  skills
}

# Skills under a directory: a single skill (contains SKILL.md), a skills
# directory, or a project root whose .claude/skills / .codex/skills / .codeagent/skills are used.
.skills_under <- function(dir) {
  if (file.exists(file.path(dir, "SKILL.md"))) {
    meta <- .parse_skill_md(file.path(dir, "SKILL.md"))
    return(if (is.null(meta)) list() else stats::setNames(list(meta), meta$name))
  }
  found <- .skills_in_dir(dir)
  if (length(found)) return(found)
  for (sub in .CODEAGENT_SKILL_SUBDIRS) {
    d <- file.path(dir, sub)
    if (dir.exists(d)) found[names(.skills_in_dir(d))] <- .skills_in_dir(d)
  }
  found
}

# A host-chosen skill set (codeagent_client(skills =)). Directories and
# skill_source() entries are read directly; plain names are looked up among
# them first, then among the default discovery -- which is only scanned (cold:
# ~20 s with btw) when a name needs it. The same name from two different
# places is an error unless one of them has a namespace.
.select_skills <- function(skills, cwd = getwd()) {
  if (isFALSE(skills)) return(list())
  .check_skills_arg(skills)
  metas  <- list()
  origin <- character(0)   # skill name -> where it came from (for clash errors)
  add <- function(found, from) {
    for (nm in names(found)) {
      prev <- origin[nm]
      if (!is.na(prev) && !identical(prev, from) &&
          !identical(found[[nm]]$path, metas[[nm]]$path))
        stop("Skill '", nm, "' is offered by two sources: ", prev, " and ", from,
             ". Give one of them a namespace, e.g. skill_source(\"", from,
             "\", namespace = \"...\"), or select it from only one.", call. = FALSE)
      metas[[nm]] <<- found[[nm]]
      origin[nm] <<- from
    }
  }
  abs_path <- function(p) if (.is_absolute_path(p)) path.expand(p) else file.path(cwd, p)
  wanted <- character(0)
  for (e in .skills_entries(skills)) {
    if (inherits(e, "codeagent_skill_source")) {
      d <- abs_path(e$path)
      if (!dir.exists(d))
        stop("Skill source not found: ", e$path, call. = FALSE)
      found <- .skills_under(d)
      if (!isTRUE(e$select)) {
        unknown <- setdiff(e$select, names(found))
        if (length(unknown))
          stop("Unknown skill", if (length(unknown) > 1L) "s", " in ", e$path, ": ",
               paste0("'", unknown, "'", collapse = ", "), ". Available there: ",
               if (length(found)) paste(sort(names(found)), collapse = ", ") else "(none)",
               call. = FALSE)
        found <- found[e$select]
      }
      if (!is.null(e$namespace)) {
        for (nm in names(found)) found[[nm]]$name <- paste0(e$namespace, ":", nm)
        names(found) <- paste0(e$namespace, ":", names(found))
      }
      add(found, e$path)
    } else if (dir.exists(abs_path(e))) {
      add(.skills_under(abs_path(e)), e)
    } else {
      wanted <- c(wanted, e)
    }
  }
  if (length(wanted)) {
    missing <- setdiff(wanted, names(metas))
    if (length(missing)) {
      pool <- .discover_skills(cwd)
      unknown <- setdiff(missing, names(pool))
      if (length(unknown))
        stop("Unknown skill", if (length(unknown) > 1L) "s", ": ",
             paste0("'", unknown, "'", collapse = ", "),
             ". Not a directory and not a discovered skill. Available: ",
             paste(sort(names(pool)), collapse = ", "), call. = FALSE)
      add(pool[missing], "discovered skills")
    }
  }
  metas
}

.check_skills_arg <- function(skills) {
  if (is.null(skills) || isFALSE(skills)) return(invisible(TRUE))
  bad <- "`skills` must be NULL, FALSE, or a character vector of skill directories and/or skill names, or a list of skill_source() entries and such strings."
  if (inherits(skills, "codeagent_skill_source")) return(invisible(TRUE))
  if (is.character(skills)) {
    if (!length(skills) || anyNA(skills) || any(!nzchar(skills))) stop(bad, call. = FALSE)
    return(invisible(TRUE))
  }
  if (!is.list(skills) || !length(skills)) stop(bad, call. = FALSE)
  ok <- vapply(skills, function(e)
    inherits(e, "codeagent_skill_source") ||
      (is.character(e) && length(e) == 1L && !is.na(e) && nzchar(e)), logical(1))
  if (!all(ok)) stop(bad, call. = FALSE)
  invisible(TRUE)
}

.is_absolute_path <- function(x) grepl("^(/|~|[A-Za-z]:[/\\\\]|\\\\\\\\)", x)

# Directory entries of a skills selection as absolute paths (names unchanged),
# so later lookups do not depend on which cwd they are given.
.absolute_skill_dirs <- function(skills, cwd = getwd()) {
  if (isFALSE(skills)) return(skills)
  absolute <- function(p) {
    full <- if (.is_absolute_path(p)) p else file.path(cwd, p)
    if (dir.exists(full)) normalizePath(full, mustWork = FALSE) else p
  }
  if (is.character(skills)) return(vapply(skills, absolute, character(1), USE.NAMES = FALSE))
  lapply(.skills_entries(skills), function(e) {
    if (inherits(e, "codeagent_skill_source")) { e$path <- absolute(e$path); e } else absolute(e)
  })
}

# Every `<name>/SKILL.md` directly under `dir`, keyed by skill name.
.skills_in_dir <- function(dir) {
  metas <- list()
  for (subdir in list.dirs(dir, full.names = TRUE, recursive = FALSE)) {
    skill_md <- file.path(subdir, "SKILL.md")
    if (!file.exists(skill_md)) next
    meta <- .parse_skill_md(skill_md)
    if (!is.null(meta)) metas[[meta$name]] <- meta
  }
  metas
}

# Default discovery: every configured skill directory (cached per cwd).
.discover_skills <- function(cwd = getwd()) {
  dirs      <- .skill_dirs(cwd)
  cache_key <- .sanitize_path(.canonicalize_path(cwd))
  sig       <- .skill_dirs_mtime_sig(dirs)

  # 1. In-memory cache (per process).
  cached <- .skill_cache[[cache_key]]
  if (!is.null(cached) && isTRUE(cached$sig == sig))
    return(cached$metas)

  # 2. Disk cache (survives process restarts -- avoids the ~20s btw scan on a
  # fresh Shiny app / R session when nothing changed).
  disk <- .skill_cache_read(cache_key, sig)
  if (!is.null(disk)) {
    .skill_cache[[cache_key]] <- list(sig = sig, metas = disk)
    return(disk)
  }

  metas <- list()

  # Primary: btw backend covers -- btw built-ins, attached packages (incl.
  # codeagent when installed), btw user dirs, btw project dirs.
  btw_covered <- character(0)
  if (requireNamespace("btw", quietly = TRUE)) {
    tryCatch({
      btw_skills <- utils::getFromNamespace("btw_skills_list", "btw")()
      btw_covered <- vapply(btw_skills, function(s) s$path, character(1))
      for (s in btw_skills) {
        # btw drops non-spec frontmatter (argument-hint now lives under
        # `metadata:`), so recover the hint by re-parsing the SKILL.md.
        hint <- s$argument_hint %||%
          tryCatch(.parse_skill_md(s$path)$argument_hint, error = function(e) NULL) %||% ""
        metas[[s$name]] <- SkillMeta(
          name          = s$name,
          description   = s$description %||% "",
          argument_hint = hint,
          auto_trigger  = TRUE,
          allowed_tools = s$allowed_tools %||% NULL,
          base_dir      = dirname(s$path),
          path          = s$path
        )
      }
    }, error = function(e) NULL)
  }

  # Supplement: explicit package and codeagent/project paths not covered by btw.
  # This is what makes imported-but-unattached packages such as Shiny visible.
  extra_dirs <- c(
    .package_skill_dirs("shiny"),
    system.file("skills", package = "codeagent"),
    .codeagent_user_skill_dir(),
    vapply(.CODEAGENT_SKILL_SUBDIRS, function(s) file.path(cwd, s), character(1))
  )
  extra_dirs <- unique(extra_dirs[nzchar(extra_dirs) & dir.exists(extra_dirs)])

  for (d in extra_dirs) {
    subdirs <- list.dirs(d, full.names = TRUE, recursive = FALSE)
    for (subdir in subdirs) {
      skill_md <- file.path(subdir, "SKILL.md")
      if (!file.exists(skill_md)) next
      if (skill_md %in% btw_covered) next  # already loaded by btw -- skip
      meta <- .parse_skill_md(skill_md)
      if (!is.null(meta)) metas[[meta$name]] <- meta
    }
  }

  .skill_cache[[cache_key]] <- list(sig = sig, metas = metas)
  .skill_cache_write(cache_key, sig, metas)
  metas
}

# ---------------------------------------------------------------------------
# Skill loading -- full content on demand (Level 2)
# ---------------------------------------------------------------------------

#' Load a skill's full prompt
#'
#' Reads `SKILL.md` body and substitutes `$ARGUMENTS` / `$ARG1` etc.
#' Uses btw's `find_skill()` when available, falls back to direct file read.
#'
#' @param name Character. Skill name.
#' @param args Character. Arguments passed after the skill name.
#' @param cwd Character. Project working directory.
#' @param skills The skill set, as in [list_skills_meta()].
#' @return Character(1). The fully resolved prompt string.
#' @export
load_skill_prompt <- function(name, args = "", cwd = getwd(), skills = NULL) {
  metas <- list_skills_meta(cwd, skills)
  meta  <- metas[[name]]
  if (is.null(meta))
    stop("Skill not found: '", name, "'. Available: ",
         paste(names(metas), collapse = ", "), call. = FALSE)

  # Use btw's find_skill if available (handles resources listing too). Not
  # for a host-chosen set: btw looks the name up in its own directories and
  # could return a different skill of the same name.
  if (is.null(skills) && requireNamespace("btw", quietly = TRUE)) {
    skill_info <- tryCatch(utils::getFromNamespace("find_skill", "btw")(name), error = function(e) NULL)
    if (!is.null(skill_info) && skill_info$validation$valid) {
      fm   <- tryCatch(
        frontmatter::read_front_matter(skill_info$path),
        error = function(e) list(body = NULL)
      )
      body <- fm$body %||% ""
      return(.substitute_args(body, args))
    }
  }

  # Fallback: direct file read
  lines <- readLines(meta$path, warn = FALSE)
  body  <- .strip_frontmatter(lines)
  .substitute_args(paste(body, collapse = "\n"), args)
}

# ---------------------------------------------------------------------------
# Skill tool -- LLM semantic auto-trigger
# ---------------------------------------------------------------------------

#' Create the skill tool for LLM auto-triggering
#'
#' Registers an ellmer tool that allows the LLM to semantically match user
#' intent to skills and load them automatically -- even without explicit
#' `/name` syntax from the user.
#'
#' @param cwd Character. Project working directory.
#' @param skills The skill set, as in [list_skills_meta()].
#' @return An `ellmer::tool()` object, or `NULL` if no skills exist.
#' @keywords internal
.make_skill_tool <- function(cwd = getwd(), skills = NULL) {
  metas       <- list_skills_meta(cwd, skills)
  auto_skills <- Filter(function(m) isTRUE(m$auto_trigger), metas)
  if (length(auto_skills) == 0L) return(NULL)

  skill_list <- paste(vapply(auto_skills, function(m) {
    hint <- if (nzchar(m$argument_hint %||% ""))
      sprintf(" [args: %s]", m$argument_hint) else ""
    sprintf("- %s: %s%s", m$name, m$description, hint)
  }, character(1)), collapse = "\n")

  ellmer::tool(
    name = "use_skill",
    fun = function(name, args = "", `_intent` = NULL) {
      result <- tryCatch(
        load_skill_prompt(name, args, cwd, skills),
        error = function(e) paste0("[Skill error] ", conditionMessage(e))
      )
      intent_val <- `_intent`
      .artifact_tool_result(
        result,
        kind = "text",
        title = htmltools::HTML(sprintf(
          "Skill: <code>/%s</code>%s",
          htmltools::htmlEscape(name),
          if (!is.null(intent_val) && nzchar(intent_val))
            sprintf(" <em style='color:#888;font-size:0.85em;'>%s</em>",
                    htmltools::htmlEscape(intent_val))
          else ""
        )),
        payload = list(text = result, skill = name),
        markdown = sprintf("**Skill `/%s` loaded**\n\n%s",
                           name, substr(result, 1L, 200L))
      )
    },
    description = paste0(
      "Load specialized skill instructions. ",
      "Call this tool when the user's request SEMANTICALLY matches a skill -- ",
      "even if they did not use /name syntax. ",
      "Match by intent, not just keywords.\n\n",
      "Available skills:\n", skill_list, "\n\n",
      "After loading, follow the skill's instructions exactly."
    ),
    arguments = c(
      list(
        name = ellmer::type_enum(
          values      = names(auto_skills),
          description = "Skill name to load.",
          required    = TRUE
        ),
        args = ellmer::type_string(
          description = "Arguments to pass (e.g. task description for /plan).",
          required    = FALSE
        )
      ),
      `_intent` = list(ellmer::type_string(
        description = "Brief description of why this skill was selected.",
        required    = FALSE
      ))
    ),
    annotations = ellmer::tool_annotations(
      title          = "Load Skill",
      read_only_hint = TRUE
    )
  )
}

# ---------------------------------------------------------------------------
# System prompt helper (progressive disclosure)
# ---------------------------------------------------------------------------

#' Build skill hint for system prompt
#'
#' Returns skill listing for the system prompt.
#' Uses btw's system prompt format when available; falls back to simple list.
#'
#' @param cwd Character. Project working directory.
#' @param max_tokens Integer. Approximate token budget.
#' @param skills The skill set, as in [list_skills_meta()].
#' @return Character(1). The skill hint block, or `""` if no skills found.
#' @export
build_skill_hint <- function(cwd = getwd(), max_tokens = 1000L, skills = NULL) {
  metas <- list_skills_meta(cwd, skills)
  if (length(metas) == 0L) return("")

  # Build unified XML-style listing (mirrors btw format) covering all skills
  skill_xml <- paste(vapply(metas, function(m) {
    hint <- if (nzchar(m$argument_hint %||% ""))
      sprintf('\n  <argument-hint>%s</argument-hint>', m$argument_hint) else ""
    sprintf(
      '<skill>\n  <name>%s</name>\n  <description>%s</description>%s\n</skill>',
      m$name, m$description, hint
    )
  }, character(1)), collapse = "\n")

  hint <- paste0(
    "## Skills\n\n",
    "You have access to specialized skills. ",
    "Call the `use_skill` tool when a user request semantically matches a skill -- ",
    "even without explicit /name syntax. Users may also type /name to invoke directly.\n\n",
    "<available_skills>\n", skill_xml, "\n</available_skills>"
  )

  budget_chars <- max_tokens * 4L
  if (nchar(hint) > budget_chars) hint <- substr(hint, 1L, budget_chars)
  hint
}

# ---------------------------------------------------------------------------
# Input pre-processing (detect /skillname invocations)
# ---------------------------------------------------------------------------

# Built-in local commands: handled client-side (not sent to LLM). Must match
# the REPL meta-commands in .REPL_META_CMDS so both paths behave identically.
.LOCAL_COMMANDS <- c("model", "compact", "clear", "rewind",
                     "help", "exit", "quit", "sessions", "budget",
                     "bg", "bgstatus")

#' Extract the plain-text portion from a user-input value
#'
#' shinychat delivers `input$chat_user_input` as either a character scalar
#' (attachments off) or a contents list whose first element is the typed text
#' (attachments on). Return that text as a single string, or `""` when there is
#' none (empty list, NULL, attachment-only). Never errors.
#' @keywords internal
.user_input_text <- function(x) {
  if (is.character(x) && length(x) > 0L) return(x[[1L]])
  if (is.list(x) && length(x) > 0L && is.character(x[[1L]])) return(x[[1L]])
  if (is.list(x) && !is.null(x[["text"]]) && is.character(x[["text"]]))
    return(x[["text"]])
  ""
}

#' Pre-process a chat input to detect slash commands
#'
#' Detects `/skillname [args]` patterns.
#'
#' @param input Character(1). Raw user input.
#' @param cwd Character. Working directory.
#' @return Named list:
#'   - `type = "normal"`: plain text, send to LLM.
#'   - `type = "command"`: built-in local command (not sent to LLM).
#'   - `type = "skill"`: skill invocation (load prompt, then send to LLM).
#' @keywords internal
.preprocess_input <- function(input, cwd = getwd()) {
  # Be defensive: `input` may arrive as character(0), NULL, or a non-character
  # (e.g. an empty contents list). Coerce to a single string so regmatches()
  # never indexes an empty match list -> "subscript out of bounds".
  if (length(input) == 0L || !is.character(input)) input <- ""
  trimmed  <- trimws(input[[1L]])
  # Skill names may contain "-" and a "namespace:" prefix (skill_source()).
  m        <- regexec("^/([A-Za-z0-9_][A-Za-z0-9_.:-]*)\\s*(.*)", trimmed, perl = TRUE)
  captures <- regmatches(trimmed, m)[[1L]]
  if (length(captures) < 3L)
    return(list(type = "normal", input = input))
  name <- captures[2L]
  args <- trimws(captures[3L])
  type <- if (name %in% .LOCAL_COMMANDS) "command" else "skill"
  list(type = type, name = name, args = args)
}

# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

# Parse SKILL.md frontmatter for a skill directory
.parse_skill_md <- function(path) {
  if (!file.exists(path)) return(NULL)
  lines <- tryCatch(readLines(path, n = 40L, warn = FALSE),
                    error = function(e) NULL)
  if (is.null(lines) || length(lines) < 2L) return(NULL)
  if (!identical(trimws(lines[1L]), "---")) return(NULL)

  end_idx <- which(trimws(lines[-1L]) == "---")[1L] + 1L
  if (is.na(end_idx)) return(NULL)
  fm_lines <- lines[2L:(end_idx - 1L)]

  parsed <- list()
  i <- 1L
  while (i <= length(fm_lines)) {
    ln <- fm_lines[[i]]
    # list values (allowed-tools: [A, B] or multiline)
    m_key <- regexec("^([a-zA-Z_-]+):\\s*(.*)", ln)
    caps  <- regmatches(ln, m_key)[[1L]]
    if (length(caps) == 3L) {
      key <- caps[2L]; val <- trimws(caps[3L])
      if (identical(key, "metadata") && !nzchar(val)) {
        # Nested map: consume following indented "  <key>: <value>" lines.
        meta <- list()
        while (i + 1L <= length(fm_lines) &&
               grepl("^[[:space:]]+[a-zA-Z_-]+:", fm_lines[[i + 1L]])) {
          sub <- regmatches(fm_lines[[i + 1L]],
                   regexec("^[[:space:]]+([a-zA-Z_-]+):\\s*(.*)", fm_lines[[i + 1L]]))[[1L]]
          if (length(sub) == 3L) meta[[sub[[2L]]]] <- trimws(sub[[3L]])
          i <- i + 1L
        }
        parsed[["metadata"]] <- meta
      } else if (grepl("^\\[", val)) {
        # inline list: [A, B, C]
        items <- trimws(strsplit(gsub("^\\[|\\]$", "", val), ",")[[1L]])
        parsed[[key]] <- items
      } else {
        parsed[[key]] <- val
      }
    }
    i <- i + 1L
  }

  name <- parsed[["name"]] %||% basename(dirname(path))
  if (!nzchar(name)) return(NULL)

  auto_trigger <- if (!is.null(parsed[["auto-trigger"]]))
    !identical(tolower(parsed[["auto-trigger"]]), "false") else TRUE

  # argument-hint lives under `metadata:` (btw's frontmatter validator rejects it
  # as a top-level field); still accept a legacy top-level value. Strip quotes.
  argh <- parsed[["argument-hint"]] %||%
          (parsed[["metadata"]] %||% list())[["argument-hint"]] %||% ""
  argh <- sub('^"(.*)"$', "\\1", sub("^'(.*)'$", "\\1", argh))

  SkillMeta(
    name          = name,
    description   = parsed[["description"]] %||% "",
    argument_hint = argh,
    auto_trigger  = auto_trigger,
    allowed_tools = parsed[["allowed-tools"]] %||% NULL,
    base_dir      = dirname(path),
    path          = path
  )
}

# Remove YAML frontmatter from lines
.strip_frontmatter <- function(lines) {
  if (length(lines) < 2L || !identical(trimws(lines[1L]), "---")) return(lines)
  end_idx <- which(trimws(lines[-1L]) == "---")[1L] + 1L
  if (is.na(end_idx)) return(lines)
  if (end_idx >= length(lines)) return(character(0))
  lines[(end_idx + 1L):length(lines)]
}

# Substitute $ARGUMENTS / $ARG1 / $ARG2 in skill body
.substitute_args <- function(body, args = "") {
  body <- gsub("$ARGUMENTS", args, body, fixed = TRUE)
  tokens <- strsplit(trimws(args), "\\s+")[[1L]]
  for (i in seq_along(tokens))
    body <- gsub(paste0("$ARG", i), tokens[i], body, fixed = TRUE)
  body
}
