#' @title Settings System
#' @description Configuration loading for codeagent.
#'   Priority (highest to lowest): environment variables >
#'   trusted user settings > non-sensitive project settings > CLAUDE.md.
#'
#'   Only the user-level `env` block is applied via `Sys.setenv()`. Repository
#'   settings cannot change credentials, endpoints, permissions, hooks, sandbox
#'   policy, or the registered tool set.
#' @name settings
#' @keywords internal
NULL

# ---------------------------------------------------------------------------
# Defaults  (mirrors Claude Code settings.json top-level keys)
# ---------------------------------------------------------------------------

.CODEAGENT_DEFAULTS <- list(
  # Core model / backend
  model             = NULL,       # no default; set CODEAGENT_MODEL or model in settings.json
  provider          = NULL,      # ellmer chat_* factory: "openai_compatible",
                                  # "anthropic", "ollama", "databricks", "deepseek",
                                  # "google_gemini", "groq", "openai",
                                  # "vllm", "lmstudio", ...
                                  # NULL -> auto-detect from base_url
  base_url          = NULL,      # non-NULL -> OpenAI-compatible endpoint
  api_key_env       = NULL,      # env var name for the API key (auto-detect)
  small_fast_model  = NULL,      # set by CODEAGENT_FAST_MODEL; NULL -> .HAIKU_MODEL
  tier_models       = list(),    # named list: main/heavy/fast -> real endpoint
  fallback_model    = NULL,      # character vector, not merged across files

  # Context / turns
  max_turns         = 100L,
  model_limit       = 200000L,
  max_output_tokens = 8192L,
  max_budget_usd    = NULL,      # hard dollar-cost cap (= Claude Code maxBudgetUsd);
                                  # NULL = no cap. See budget.R should_stop().

  # Behaviour flags (Claude Code schema)
  thinking               = FALSE,
  stream                 = TRUE,
  effort_level           = NULL,    # "low"|"medium"|"high"|"xhigh"
  include_coauthored_by  = TRUE,    # includeCoAuthoredBy
  auto_compact_enabled   = TRUE,    # autoCompactEnabled
  cleanup_period_days    = 30L,     # cleanupPeriodDays

  # UI / presentation
  theme         = "default",
  output_style  = NULL,   # outputStyle (placeholder)
  status_line   = NULL,   # statusLine  (placeholder)
  web_citations = "off",  # "off" | "shiny_aside" deterministic bridge

  # Permissions (parallel Claude Code structure)
  permission_mode     = "default",
  permissions         = list(allow = list(), deny = list(),
                              ask = list(), additionalDirectories = list(),
                              defaultMode = "default"),
  rules               = list(),   # PermissionRule objects derived from permissions

  # MCP
  enable_all_project_mcp_servers = FALSE,
  enabled_mcp_json_servers       = character(0),
  disabled_mcp_json_servers      = character(0),

  # Misc (placeholder / stored)
  hooks              = list(),
  api_key_helper     = NULL,   # apiKeyHelper (placeholder)
  env                = list(), # env block (applied; stored for reference)

  # Bash sandbox (best-effort env scrub + network deny; see sandbox.R)
  sandbox            = list(enabled = FALSE, allow_network = TRUE,
                            run_r_backend = "required"),

  # Codebase RAG retrieval (opt-in; indexing is costly). See rag.R.
  rag                = FALSE,

  # R session environment context injection (gander-inspired).
  # When TRUE, the first system-reminder includes ls() + data.frame schemas
  # from .GlobalEnv so the agent knows what objects exist without a tool call.
  inject_r_env       = FALSE,

  # File-tool set: "core" (codeagent Read/Write/Edit/... on ANY path; default),
  # "btw" (btw hash-anchored/atomic tools, restricted to cwd), or "both" (the
  # LLM picks per task). See references/plan/14-tool-reuse-and-selection.md.
  file_tools         = "core",

  # Mid-loop compaction before every model request via ellmer on_request_start.
  # midloop_compact = cheap budget-aware micro snip (ON by default, matches
  # Claude Code default-on compaction; only acts near the context limit).
  # midloop_full_compact = also run the full two-level LLM compact mid-loop when
  # a snip isn't enough (OFF by default -- it makes a blocking model call
  # mid-stream).
  midloop_compact      = TRUE,
  midloop_full_compact = FALSE,

  # Data exploration tool (ExploreData). TRUE = always register (default);
  # FALSE = opt-out (batch/non-interactive contexts).
  explore_data       = TRUE,

  # Shiny app: auto-restore the most recent session on startup (mirrors
  # `codeagent chat --continue`). FALSE = fresh session each open (default,
  # clean slate); TRUE = resume the last conversation. Past sessions are always
  # loadable from the Sessions panel regardless.
  auto_continue      = FALSE
)

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------

#' Load codeagent settings
#'
#' Merges configuration from all sources in priority order. The trusted
#' user-level `env` block is applied before the environment-variable layer;
#' security-sensitive project settings are ignored.
#'
#' @param cwd Character. Working directory (used to locate `.codeagent/settings.json`
#'   and `CLAUDE.md`). Defaults to `getwd()`.
#' @param setting_sources Which filesystem sources to load, as in the Claude
#'   Agent SDK's `setting_sources`: `"user"` -- `~/.codeagent/settings.json`
#'   (including its `env` block) and the user-level `~/.claude/CLAUDE.md` /
#'   `~/.codeagent/CLAUDE.md`; `"project"` -- `<cwd>/.codeagent/settings.json`
#'   and the `CLAUDE.md` / `AGENTS.md` / `btw.md` / `llms.txt` files from `cwd`
#'   upwards. Default both. A host app that ships its own instructions in `cwd`
#'   uses `"project"`, so the runtime user's personal `settings.json` and
#'   `CLAUDE.md` files never reach the app (also when the model is switched).
#'   Not covered: `CODEAGENT_*` variables in `~/.Renviron`, auto-memory and
#'   user-level skill directories, which follow `CODEAGENT_HOME` and the btw
#'   skill paths.
#' @param claude_md_root `NULL` (default) or a directory: project-level
#'   instruction files are looked for from `cwd` up to this directory and not
#'   above it. A host app whose workspace sits inside another project (e.g. a
#'   per-user workspace under the app's own repository) passes `cwd`, so only
#'   the workspace's own `CLAUDE.md` is loaded, not the repository's
#'   developer instructions. Must be `cwd` or one of its parents.
#' @param rule_files `NULL` (default): rule files discovered in
#'   `.claude/rules/` and `.codeagent/rules/` at each level; `FALSE`: none; or
#'   the host's own rule files (see [rule_source()] and the `rule_files`
#'   argument of [codeagent_client()]).
#' @return A named list of settings.
#' @export
load_settings <- function(cwd = getwd(), setting_sources = c("user", "project"),
                          claude_md_root = NULL, rule_files = NULL) {
  setting_sources <- .check_setting_sources(setting_sources)
  use_user    <- "user" %in% setting_sources
  use_project <- "project" %in% setting_sources
  settings <- .CODEAGENT_DEFAULTS

  read_json <- function(path) {
    if (!file.exists(path)) return(list())
    tryCatch(
      jsonlite::fromJSON(path, simplifyVector = TRUE),
      error = function(e) {
        warning("Failed to parse ", path, ": ", conditionMessage(e),
                call. = FALSE)
        list()
      }
    )
  }
  sanitize_project <- function(x) {
    if (!length(x)) return(list())
    keys <- names(x)
    if (is.null(keys) || anyNA(keys) || any(!nzchar(keys)) ||
        anyDuplicated(keys)) {
      warning(
        "Ignoring project settings with duplicate, empty, or invalid keys.",
        call. = FALSE
      )
      return(list())
    }
    allowed <- c(
      "max_turns", "model_limit", "max_output_tokens", "max_budget_usd",
      "thinking", "stream", "effort_level", "effortLevel",
      "include_coauthored_by", "auto_compact_enabled",
      "cleanup_period_days", "theme", "output_style", "outputStyle",
      "status_line", "statusLine", "web_citations", "auto_continue",
      "midloop_compact", "midloop_full_compact"
    )
    blocked <- unique(keys[!keys %in% allowed])
    if (length(blocked)) {
      warning(
        "Ignoring project settings outside the safe allowlist: ",
        paste(blocked, collapse = ", "),
        ". Configure security, credentials, endpoints, tools, and execution ",
        "behavior at user scope or pass them explicitly.",
        call. = FALSE
      )
    }
    x[keys %in% allowed]
  }

  # User configuration is trusted. Repository-controlled project settings may
  # tune presentation/context behavior, but cannot change credentials, network
  # destinations, authorization, executable hooks, or the registered tool set.
  user_json    <- file.path(.get_codeagent_dir(), "settings.json")
  project_json <- file.path(cwd, ".codeagent", "settings.json")
  if (use_user) settings <- .merge_settings(settings, read_json(user_json))
  if (use_project)
    settings <- .merge_settings(
      settings, sanitize_project(read_json(project_json)))

  # Only the trusted user-level env block reaches the process environment.
  if (is.list(settings$env) && length(settings$env) > 0L) {
    forbidden_env <- c(
      "R_ENVIRON", "R_ENVIRON_USER", "R_PROFILE", "R_PROFILE_USER",
      "R_USER", "HOME", "R_LIBS", "R_LIBS_USER", "R_LIBS_SITE"
    )
    unsafe <- intersect(names(settings$env), forbidden_env)
    if (length(unsafe)) {
      warning(
        "Ignoring settings `env` entries that can alter R startup: ",
        paste(unsafe, collapse = ", "), call. = FALSE
      )
      settings$env[unsafe] <- NULL
    }
    tryCatch(
      do.call(Sys.setenv, lapply(settings$env, as.character)),
      error = function(e)
        warning("Could not apply settings.json env block: ", conditionMessage(e),
                call. = FALSE)
    )
  }

  # Layer 1: Environment variables (highest priority)
  env_model <- Sys.getenv("CODEAGENT_MODEL", "")
  if (nzchar(env_model)) settings$model <- env_model

  env_perm <- Sys.getenv("CODEAGENT_PERMISSION_MODE", "")
  if (nzchar(env_perm)) settings$permission_mode <- env_perm

  env_turns <- Sys.getenv("CODEAGENT_MAX_TURNS", "")
  if (nzchar(env_turns)) settings$max_turns <- as.integer(env_turns)

  env_limit <- Sys.getenv("CODEAGENT_MODEL_LIMIT", "")
  if (nzchar(env_limit)) {
    settings$model_limit <- as.integer(env_limit)
  } else {
    # Resolve the context window dynamically from the model (Claude Code:
    # getContextWindowForModel). For unrecognised models the table lookup
    # returns .MODEL_CONTEXT_WINDOW_DEFAULT (200K). If you use a model with
    # a smaller window, set CODEAGENT_MODEL_LIMIT or model_limit in settings.
    # WARNING: on unrecognised models the table returns 200K, which may
    # significantly overestimate available context. Set CODEAGENT_MODEL_LIMIT
    # to the actual window size for your model.
    settings$model_limit <- .model_context_window(settings$model %||% "")
  }

  env_budget_usd <- Sys.getenv("CODEAGENT_MAX_BUDGET_USD", "")
  if (nzchar(env_budget_usd)) {
    v <- suppressWarnings(as.numeric(env_budget_usd))
    if (!is.na(v) && v > 0) settings$max_budget_usd <- v
    else if (!is.na(v) && v == 0)
      warning("[codeagent] CODEAGENT_MAX_BUDGET_USD=0 is ignored (use NULL/unset for no cap).",
              call. = FALSE)
  }

  env_base_url <- Sys.getenv("CODEAGENT_BASE_URL", "")
  if (nzchar(env_base_url)) settings$base_url <- env_base_url

  # Fast model for compaction/classification (CODEAGENT_FAST_MODEL)
  env_small <- Sys.getenv("CODEAGENT_FAST_MODEL", "")
  if (nzchar(env_small)) settings$small_fast_model <- env_small

  # Tier -> real-endpoint map (built from env vars, used by /model sonnet etc.)
  settings$tier_models <- .build_tier_models()

  # Derive PermissionRule list from permissions.allow / .deny / .ask
  settings$rules <- .permissions_to_rules(settings$permissions)

  # Built-in fallback: read ALL CODEAGENT_* vars from ~/.Renviron.
  # --vanilla Rscript skips .Renviron; we parse it ourselves so users can
  # configure everything in ~/.Renviron without touching settings.json.
  # Only import vars that are not already set (env block takes priority).
  renviron <- path.expand("~/.Renviron")
  if (file.exists(renviron)) {
    lines <- tryCatch(readLines(renviron, warn = FALSE), error = function(e) character(0))
    for (ln in lines) {
      ln <- trimws(ln)
      if (!nzchar(ln) || startsWith(ln, "#")) next
      eq <- regexpr("=", ln, fixed = TRUE)
      if (eq <= 0L) next
      var <- trimws(substr(ln, 1L, eq - 1L))
      val <- trimws(substr(ln, eq + 1L, nchar(ln)))
      val <- gsub('^["\']|["\']$', "", val)   # strip surrounding quotes
      # Only import CODEAGENT_* vars not already in the environment.
      if (startsWith(var, "CODEAGENT_") && !nzchar(Sys.getenv(var, "")))
        do.call(Sys.setenv, stats::setNames(list(val), var))
    }
  }

  # Normalize the documented camelCase alias once so every runtime path,
  # including delegated worker reconstruction, observes the same value.
  settings$effort_level <- settings$effort_level %||% settings$effortLevel

  # apiKeyHelper: run the declared command to obtain the API key when the
  # env var is not already set (mirrors Claude Code's apiKeyHelper behaviour).
  if (!nzchar(Sys.getenv("CODEAGENT_API_KEY", ""))) {
    helper_cmd <- settings$apiKeyHelper %||% settings$api_key_helper %||% NULL
    if (!is.null(helper_cmd) && nzchar(helper_cmd)) {
      key <- tryCatch(
        trimws(system(helper_cmd, intern = TRUE, ignore.stderr = TRUE)),
        error = function(e) character(0))
      if (length(key) && nzchar(key[[1L]]))
        Sys.setenv(CODEAGENT_API_KEY = key[[1L]])
    }
  }

  # CLAUDE.md (loaded as context, not merged as settings)
  settings$claude_md <- .load_claude_md(cwd, user = use_user, project = use_project,
                                        root = claude_md_root, rule_files = rule_files)
  settings$claude_md_root <- claude_md_root
  settings$rule_files <- rule_files

  settings
}

# ---------------------------------------------------------------------------
# Tier model map
# ---------------------------------------------------------------------------

# Build named list of tier -> real endpoint from env vars.
# Keys: "main" (everyday model), "heavy" (most capable), "fast" (cheap/quick).
# Set via CODEAGENT_MODEL / CODEAGENT_HEAVY_MODEL / CODEAGENT_FAST_MODEL.
# CODEAGENT_MODEL doubles as both the default model and the "main" tier alias.
.build_tier_models <- function() {
  tiers <- list()
  main  <- Sys.getenv("CODEAGENT_MODEL",       "")
  heavy <- Sys.getenv("CODEAGENT_HEAVY_MODEL",  "")
  fast  <- Sys.getenv("CODEAGENT_FAST_MODEL",   "")
  if (nzchar(main))  tiers[["main"]]  <- main
  if (nzchar(heavy)) tiers[["heavy"]] <- heavy
  if (nzchar(fast))  tiers[["fast"]]  <- fast
  tiers
}

# ---------------------------------------------------------------------------
# CLAUDE.md loading
# ---------------------------------------------------------------------------

# Expand `@path/to/file` import lines inside a CLAUDE.md-style file's body
# (Claude Code convention: a line consisting ONLY of `@` + a path inlines that
# file's content at that point). Only a line matching `^@(.+)$` in full is
# treated as an import -- prose mentioning "@" mid-sentence, or an email
# address, never matches because the regex is anchored at both ends against
# the trimmed line. `seen` (normalized paths already loaded) is threaded
# through and returned so imports share cycle/dedup protection with the
# caller's outer candidate-file loop: an import that resolves to an
# already-loaded file (a prior top-level candidate, or an ancestor in the
# import chain) is skipped rather than re-included or looped forever.
# `max_depth` bounds a chain of distinct files (not caught by `seen`): once
# `depth` reaches it, an otherwise-valid import line is reported as skipped
# rather than followed, so the guard applies to the NEXT hop, not the current
# file's own content (which is always fully included once its import line was
# accepted at the caller's depth).
.expand_claude_md_imports <- function(text, base_dir, seen,
                                      depth = 0L, max_depth = 5L) {
  lines <- strsplit(text, "\n", fixed = TRUE)[[1]]
  if (!length(lines)) return(list(text = text, seen = seen))
  out <- character(length(lines))
  for (i in seq_along(lines)) {
    ln <- lines[[i]]
    m <- regmatches(trimws(ln), regexec("^@(.+)$", trimws(ln)))[[1]]
    if (length(m) != 2L) { out[[i]] <- ln; next }
    ref <- trimws(m[[2]])
    if (depth >= max_depth) {
      out[[i]] <- sprintf("<!-- @import skipped (max depth %d reached): %s -->",
                          max_depth, ref)
      next
    }
    ref_path <-
      if (startsWith(ref, "~")) path.expand(ref)
      else if (grepl("^(?:/|[A-Za-z]:[\\\\/])", ref)) ref
      else file.path(base_dir, ref)
    norm <- tryCatch(normalizePath(ref_path, winslash = "/", mustWork = FALSE),
                     error = function(e) ref_path)
    if (norm %in% seen) {
      out[[i]] <- sprintf("<!-- @import skipped (already loaded / cycle): %s -->", ref)
      next
    }
    if (!file.exists(norm) || dir.exists(norm)) {
      out[[i]] <- sprintf("<!-- @import not found: %s -->", ref)
      next
    }
    seen <- c(seen, norm)
    sub_lines <- tryCatch(readLines(norm, warn = FALSE), error = function(e) NULL)
    if (is.null(sub_lines) || !length(sub_lines)) {
      out[[i]] <- sprintf("<!-- @import empty/unreadable: %s -->", ref)
      next
    }
    expanded <- .expand_claude_md_imports(
      paste(sub_lines, collapse = "\n"), dirname(norm), seen,
      depth = depth + 1L, max_depth = max_depth)
    seen <- expanded$seen
    out[[i]] <- sprintf("<!-- @import: %s -->\n%s", norm, expanded$text)
  }
  list(text = paste(out, collapse = "\n"), seen = seen)
}

#' Load and merge CLAUDE.md from all levels
#'
#' Mirrors Claude Code's multi-level memory: collect CLAUDE.md from the user
#' home (`~/.claude/CLAUDE.md`, `~/.codeagent/CLAUDE.md`) plus every level from
#' the working directory up to the filesystem root (max 5 hops), then merge them
#' in priority order (user first, then outer-to-inner project dirs) with section
#' headers showing each source.  More-specific (deeper) files appear later so
#' they visually override.  Duplicate paths are de-duplicated. Each file's body
#' is also scanned for whole-line `@path/to/file` imports (see
#' `.expand_claude_md_imports()` before being merged in.
#'
#' @param cwd Character. Starting directory.
#' @param user Logical. Include the user-level files under `~`.
#' @param project Logical. Include the files from `cwd` upwards.
#' @return Character(1) with merged contents, or NULL if none found.
#' @keywords internal
.load_claude_md <- function(cwd, user = TRUE, project = TRUE, root = NULL, rule_files = NULL) {
  root <- .check_claude_md_root(root, cwd)
  candidates <- character(0)
  # codeagent_client(rule_files =): the host's rule files replace discovery
  # (.claude/rules / .codeagent/rules at every level); FALSE: none
  host_rules <- !is.null(rule_files)
  rule_dirs <- function(dir) if (host_rules) character(0) else .instruction_rule_files(dir)
  explicit <- if (host_rules) .resolve_rule_files(rule_files, cwd) else list()
  labels <- stats::setNames(vapply(explicit, `[[`, "", "label"),
                            vapply(explicit, function(x) normalizePath(x$path, mustWork = FALSE), ""))

  # User-level memory (lowest priority; appears first), then user rules.
  home <- path.expand("~")
  if (isTRUE(user))
    candidates <- c(candidates,
                    file.path(home, ".claude",    "CLAUDE.md"),
                    file.path(home, ".codeagent", "CLAUDE.md"),
                    rule_dirs(home))

  # Project-level: walk up from cwd to root, collect deepest-last so that
  # more-specific dirs override.  Build outer->inner by reversing the walk.
  # Check all conventional agent-instruction file names (Claude Code / btw /
  # Agents.md / llms.txt) so codeagent works regardless of which convention
  # the project uses. Mirrors side's context_files list.
  # Each level also contributes `.claude/CLAUDE.md` and its rules directories
  # (`.claude/rules/**/*.md`, `.codeagent/rules/**/*.md`), as in Claude Code.
  agent_filenames <- c("CLAUDE.md", file.path(".claude", "CLAUDE.md"),
                       "btw.md", "AGENTS.md", "llms.txt")
  levels <- list()
  path <- cwd
  for (i in seq_len(if (isTRUE(project)) 5L else 0L)) {
    levels[[length(levels) + 1L]] <- c(file.path(path, agent_filenames),
                                       rule_dirs(path))
    if (!is.null(root) && identical(.norm_dir(path), root)) break
    parent <- dirname(path)
    if (parent == path) break
    path <- parent
  }
  candidates <- c(candidates, unlist(rev(levels)))   # outermost first, cwd last
  candidates <- c(candidates, vapply(explicit, `[[`, "", "path"))   # the host's rules last

  # Read existing, de-duplicated by normalized path, preserving order.
  seen   <- character(0)
  loaded <- character(0)   # paths that actually contributed content (for InstructionsLoaded)
  conditional <- character(0)  # rules scoped with `paths:` -- not loaded yet
  parts  <- character(0)
  for (cand in candidates) {
    if (!file.exists(cand) || dir.exists(cand)) next
    norm <- tryCatch(normalizePath(cand, mustWork = FALSE), error = function(e) cand)
    if (norm %in% seen) next
    seen <- c(seen, norm)
    lines <- tryCatch(readLines(cand, warn = FALSE, encoding = "UTF-8"),
                      error = function(e) NULL)
    if (is.null(lines) || !length(lines)) next
    # Rule files and btw.md may carry YAML frontmatter: btw.md's configures
    # btw (client / tools / options), a rule's `paths:` scopes it to matching
    # files. Neither belongs in the prompt; a scoped rule is not loaded yet.
    is_rule <- .is_rule_file(norm) || norm %in% names(labels)
    if (is_rule || identical(basename(norm), "btw.md")) {
      if (is_rule && .frontmatter_has_key(lines, "paths")) {
        conditional <- c(conditional, norm)
        next
      }
      lines <- .strip_frontmatter(lines)
      if (!length(lines)) next
    }
    body <- paste(lines, collapse = "\n")
    if (!nzchar(trimws(body))) next
    # @path/to/file inline imports (Claude Code convention). Threads the same
    # `seen` set used above so an import cannot re-include an already-loaded
    # candidate or loop back on an ancestor in its own chain.
    expanded <- .expand_claude_md_imports(body, dirname(norm), seen)
    body <- expanded$text
    seen <- expanded$seen
    loaded <- c(loaded, norm)
    lab <- if (norm %in% names(labels)) labels[[norm]] else .claude_md_label(norm, cwd)
    parts <- c(parts, sprintf("<!-- source: %s -->\n%s", lab, body))
  }

  if (!length(parts)) {
    if (!length(conditional)) return(NULL)
    out <- ""
    attr(out, "conditional_rules") <- conditional
    return(out)
  }
  out <- paste(parts, collapse = "\n\n")
  attr(out, "conditional_rules") <- conditional
  # Attach the list of contributing files so the caller can replay
  # InstructionsLoaded hooks once the HookRegistry exists (the load happens
  # inside load_settings(), before hooks are constructed).
  attr(out, "loaded_files") <- loaded
  out
}

# ---------------------------------------------------------------------------
# Settings helpers
# ---------------------------------------------------------------------------

# Deep-merge two lists (right takes precedence)
.merge_settings <- function(base, overrides) {
  for (key in names(overrides)) {
    val <- overrides[[key]]
    if (is.list(val) && is.list(base[[key]])) {
      base[[key]] <- .merge_settings(base[[key]], val)
    } else {
      base[[key]] <- val
    }
  }
  base
}

#' Save user settings to ~/.codeagent/settings.json
#'
#' @param settings Named list of settings to save.
#' @return Invisible NULL.
#' @export
save_user_settings <- function(settings) {
  dir <- .get_codeagent_dir()
  dir.create(dir, showWarnings = FALSE, recursive = TRUE)
  path <- file.path(dir, "settings.json")
  # Read existing, merge, write back
  existing <- if (file.exists(path)) {
    tryCatch(jsonlite::fromJSON(path, simplifyVector = FALSE), error = function(e) list())
  } else list()
  merged <- .merge_settings(existing, settings)
  writeLines(jsonlite::toJSON(merged, auto_unbox = TRUE, pretty = TRUE), path)
  invisible(NULL)
}

#' Create a codeagent settings.json file
#'
#' Copies the package template to `~/.codeagent/settings.json` (user scope)
#' or `.codeagent/settings.json` (project scope).  The template uses placeholder
#' values -- edit it to add real endpoint names and tier mappings.  Store your
#' API key in `.Renviron` as `CODEAGENT_API_KEY`, never in settings.json.
#'
#' @param scope Character. `"user"` (default) writes to `~/.codeagent/`;
#'   `"project"` writes to `.codeagent/` in the current directory.
#' @param open Logical. Open the file after creation when running in RStudio/
#'   Positron (requires rstudioapi).
#' @return Invisible character. Path to created file.
#' @export
use_codeagent_settings <- function(scope = c("user", "project"),
                                   open  = interactive()) {
  scope <- match.arg(scope)
  template <- system.file("templates", "settings.json", package = "codeagent")
  if (!nzchar(template) || !file.exists(template))
    cli::cli_abort("settings.json template not found in the codeagent package.")

  dest_dir <- if (identical(scope, "user")) {
    .get_codeagent_dir()
  } else {
    file.path(getwd(), ".codeagent")
  }
  dir.create(dest_dir, showWarnings = FALSE, recursive = TRUE)
  dest <- file.path(dest_dir, "settings.json")

  if (file.exists(dest))
    cli::cli_abort(c(
      "{.path {dest}} already exists.",
      "i" = "Edit it directly, or delete it first to regenerate from the template."
    ))

  file.copy(template, dest)
  message("Created: ", dest)
  message("Next steps:")
  message("  1. Edit '", dest, "' -- replace placeholder endpoint names with real ones.")
  message("  2. Add CODEAGENT_API_KEY=<your-token> to your ~/.Renviron (never in settings.json).")
  message("  3. Restart R so the env block takes effect, then run: codeagent info")

  if (open && requireNamespace("rstudioapi", quietly = TRUE) &&
      rstudioapi::hasFun("navigateToFile"))
    rstudioapi::navigateToFile(dest)

  invisible(dest)
}

# ---------------------------------------------------------------------------
# Settings completeness check (called at REPL startup)
# ---------------------------------------------------------------------------

#' Check settings completeness and emit cli diagnostics
#'
#' Verifies that the critical settings (backend URL and API key) are present
#' after all sources have been merged and `apiKeyHelper` has been run.
#' Emits `cli_alert_warning` + actionable hints for each gap. Intended to run
#' once at `codeagent_console()` startup so users see the problem immediately
#' rather than getting an opaque HTTP 401 on their first message.
#'
#' @param settings List from [load_settings()].
#' @return Invisibly, a character vector of issue descriptions (empty = clean).
#' @keywords internal
.check_settings_completeness <- function(settings) {
  issues <- character(0)

  # 1. API key -- only warn when no key is available AND not using a provider
  # that authenticates via a different mechanism (e.g. Azure/Databricks AAD).
  api_key  <- Sys.getenv("CODEAGENT_API_KEY", "")
  base_url <- settings$base_url %||% Sys.getenv("CODEAGENT_BASE_URL", "")
  # Skip API-key warning for providers that use workload identity / AAD tokens
  # (their auth flows do not use CODEAGENT_API_KEY at all).
  needs_key <- !nzchar(api_key) && !nzchar(Sys.getenv("ANTHROPIC_API_KEY", ""))
  if (needs_key && nzchar(base_url)) {
    # OpenAI-compatible endpoint configured -- key is expected
    issues <- c(issues, "api_key")
    cli::cli_alert_warning(
      "CODEAGENT_API_KEY is not set -- requests will fail with HTTP 401.")
    cli::cli_bullets(c(
      "i" = "Add to {.file ~/.Renviron}: {.code CODEAGENT_API_KEY=<token>}",
      "i" = paste0("Or set {.code apiKeyHelper} in ",
                   "{.file ~/.codeagent/settings.json} to a shell command that ",
                   "prints the key, e.g. {.code \"cat ~/.secret/api_key\"}")
    ))
  } else if (needs_key && !nzchar(base_url)) {
    # No base_url AND no key AND no Anthropic key -- complete blank slate
    issues <- c(issues, "api_key")
    cli::cli_alert_warning(
      "CODEAGENT_API_KEY is not set -- requests will fail with HTTP 401.")
    cli::cli_bullets(c(
      "i" = "Add to {.file ~/.Renviron}: {.code CODEAGENT_API_KEY=<token>}",
      "i" = paste0("Or set {.code apiKeyHelper} in ",
                   "{.file ~/.codeagent/settings.json} to a shell command that ",
                   "prints the key, e.g. {.code \"cat ~/.secret/api_key\"}")
    ))
  }

  # 2. Base URL -- only warn when no base_url AND no Anthropic key (i.e. not
  # using direct Anthropic API).  Do NOT mention ANTHROPIC_API_KEY when the
  # user is clearly on an OpenAI-compatible gateway (provider=openai_compatible).
  provider <- settings$provider %||% ""
  anthropic_direct <- identical(provider, "anthropic") ||
                      (!nzchar(provider) && !nzchar(base_url))
  if (!nzchar(base_url) && !nzchar(Sys.getenv("ANTHROPIC_API_KEY", "")) &&
      !nzchar(api_key)) {
    issues <- c(issues, "base_url")
    cli::cli_alert_warning(
      "CODEAGENT_BASE_URL is not set.")
    cli::cli_bullets(c(
      "i" = paste0("For Databricks/OpenAI-compatible gateways: set ",
                   "{.code CODEAGENT_BASE_URL} in {.file ~/.Renviron} or ",
                   "the {.code env} block of {.file ~/.codeagent/settings.json}"),
      if (anthropic_direct)
        c("i" = "For direct Anthropic API: set {.code ANTHROPIC_API_KEY} instead")
      else
        NULL
    ))
  }

  # 3. Model
  if (!nzchar(settings$model %||% "")) {
    issues <- c(issues, "model")
    cli::cli_alert_warning("No model is configured.")
    cli::cli_bullets(c(
      "i" = paste0("Set {.code CODEAGENT_MODEL} or add ",
                   "{.code \"model\": \"your-model\"} to settings.json")
    ))
  }

  if (length(issues)) cat("\n")
  invisible(issues)
}

# Normalised directory path (no trailing slash).
.norm_dir <- function(x) sub("/+$", "", normalizePath(x, winslash = "/", mustWork = FALSE))

# `claude_md_root`: NULL, or `cwd` / one of its parents (normalised).
.check_claude_md_root <- function(root, cwd) {
  if (is.null(root)) return(NULL)
  if (!is.character(root) || length(root) != 1L || is.na(root) || !nzchar(root))
    stop("`claude_md_root` must be NULL or a directory path.", call. = FALSE)
  r <- .norm_dir(root); w <- .norm_dir(cwd)
  if (!identical(r, w) && !startsWith(w, paste0(r, "/")))
    stop("`claude_md_root` must be the working directory or one of its parents.", call. = FALSE)
  r
}

# How an instruction file is named in the system prompt: relative to the
# working directory ("./CLAUDE.md", "../CLAUDE.md") or the home directory
# ("~/.claude/CLAUDE.md"), never the absolute path -- a per-user path there
# would make every user's system prompt different and defeat the provider's
# prompt cache.
# Rule files under `dir`: every `.md` in `.claude/rules/` and
# `.codeagent/rules/`, recursively, ordered by path within each directory.
.instruction_rule_files <- function(dir) {
  out <- character(0)
  for (sub in c(file.path(".claude", "rules"), file.path(".codeagent", "rules"))) {
    rd <- file.path(dir, sub)
    if (!dir.exists(rd)) next
    f <- list.files(rd, pattern = "\\.md$", recursive = TRUE, full.names = FALSE)
    if (length(f)) out <- c(out, file.path(rd, sort(f)))
  }
  out
}

.is_rule_file <- function(path) {
  grepl("/\\.(claude|codeagent)/rules/", gsub("\\\\", "/", path))
}

# Does a file's leading YAML frontmatter set `key`?
.frontmatter_has_key <- function(lines, key) {
  if (length(lines) < 2L || !identical(trimws(lines[1L]), "---")) return(FALSE)
  end_idx <- which(trimws(lines[-1L]) == "---")[1L] + 1L
  if (is.na(end_idx)) return(FALSE)
  any(grepl(paste0("^", key, "\\s*:"), lines[2L:(end_idx - 1L)]))
}

.claude_md_label <- function(path, cwd) {
  p <- .norm_dir(path); w <- .norm_dir(cwd); h <- .norm_dir(path.expand("~"))
  if (startsWith(p, paste0(w, "/"))) return(paste0("./", substring(p, nchar(w) + 2L)))
  d <- dirname(p); up <- 0L; a <- w
  while (up < 10L && !identical(a, d) && dirname(a) != a) { a <- dirname(a); up <- up + 1L }
  if (identical(a, d)) return(paste0(strrep("../", up), basename(p)))
  if (startsWith(p, paste0(h, "/"))) return(paste0("~/", substring(p, nchar(h) + 2L)))
  p
}

# Validate a `setting_sources` value (Claude Agent SDK naming). codeagent has
# user and project scopes; there is no separate local scope.
.check_setting_sources <- function(x) {
  if (!is.character(x) || anyNA(x) || !all(x %in% c("user", "project")))
    stop("`setting_sources` must be a character vector of \"user\" and/or ",
         "\"project\" (character(0) loads neither).", call. = FALSE)
  unique(x)
}

