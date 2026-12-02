#' @title System prompt options
#' @description How [codeagent_client()] builds its system prompt, named after
#'   the public Claude Agent SDK `system_prompt` option.
#' @name system_prompt
#' @keywords internal
NULL

#' codeagent's own system prompt, with text appended
#'
#' Pass to `codeagent_client(system_prompt =)` to keep codeagent's built-in
#' guidance (tone, task and tool instructions, safety) and add your own
#' instructions after it. Mirrors the Claude Agent SDK's preset form
#' (`{type: "preset", preset: "claude_code", append: ...}`).
#'
#' Project instructions (`CLAUDE.md`, rules) are not part of this choice: they
#' are loaded according to `setting_sources`, whichever system prompt is used.
#'
#' @param append Character or `NULL`. Text added after codeagent's prompt; a
#'   character vector is joined with blank lines.
#' @param preset Character(1). `"codeagent"` (default). `"claude_code"` is
#'   accepted as an alias, so options written for the Agent SDK work unchanged.
#' @return An object of class `codeagent_system_prompt_preset`.
#' @examples
#' system_prompt_preset(append = "Answer in Chinese.")
#' @export
system_prompt_preset <- function(append = NULL, preset = "codeagent") {
  if (!is.character(preset) || length(preset) != 1L ||
      !preset %in% c("codeagent", "claude_code"))
    stop('`preset` must be "codeagent" (or its alias "claude_code").', call. = FALSE)
  if (!is.null(append) && (!is.character(append) || anyNA(append)))
    stop("`append` must be NULL or a character vector.", call. = FALSE)
  structure(list(type = "preset", preset = "codeagent",
                 append = if (length(append)) paste(append, collapse = "\n\n")),
            class = "codeagent_system_prompt_preset")
}

#' A custom system prompt read from a file
#'
#' Pass to `codeagent_client(system_prompt =)` to replace codeagent's built-in
#' guidance with the contents of a file, like a character string does. Mirrors
#' the Agent SDK's `{type: "file", path: ...}` form. The file is read when the
#' client is created; a relative path is resolved against `cwd`.
#'
#' @param path Character(1). Path to a text or markdown file.
#' @return An object of class `codeagent_system_prompt_file`.
#' @examples
#' system_prompt_file("agent/prompt.md")
#' @export
system_prompt_file <- function(path) {
  if (!is.character(path) || length(path) != 1L || is.na(path) || !nzchar(path))
    stop("`path` must be a single file path.", call. = FALSE)
  structure(list(type = "file", path = path),
            class = "codeagent_system_prompt_file")
}

# Normalise codeagent_client(system_prompt =) to
#   list(type = "preset", append = <chr or NULL>) or list(type = "custom", text = <chr>).
# Accepts the constructors above, a character string, or an Agent-SDK-style
# list(type = "preset" | "file", ...).
.resolve_system_prompt <- function(x, cwd = getwd()) {
  if (is.null(x)) return(list(type = "preset", append = NULL))
  if (is.character(x)) {
    if (length(x) != 1L || is.na(x))
      stop("`system_prompt` must be a single string, system_prompt_preset() ",
           "or system_prompt_file().", call. = FALSE)
    return(list(type = "custom", text = x))
  }
  if (is.list(x) && !inherits(x, c("codeagent_system_prompt_preset",
                                    "codeagent_system_prompt_file"))) {
    type <- x[["type"]] %||% ""
    x <- switch(type,
      preset = system_prompt_preset(append = x[["append"]],
                                    preset = x[["preset"]] %||% "codeagent"),
      file   = system_prompt_file(x[["path"]]),
      stop('A list `system_prompt` needs type = "preset" or type = "file".',
           call. = FALSE))
  }
  if (inherits(x, "codeagent_system_prompt_preset"))
    return(list(type = "preset", append = x$append))
  if (inherits(x, "codeagent_system_prompt_file")) {
    path <- if (.is_absolute_path(x$path)) path.expand(x$path) else file.path(cwd, x$path)
    if (!file.exists(path) || dir.exists(path))
      stop("System prompt file not found: ", x$path, call. = FALSE)
    text <- paste(readLines(path, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
    if (!nzchar(trimws(text)))
      stop("System prompt file is empty: ", x$path, call. = FALSE)
    return(list(type = "custom", text = text))
  }
  stop("`system_prompt` must be NULL, a string, system_prompt_preset() or ",
       "system_prompt_file().", call. = FALSE)
}
