#' @title Official shinychat slash-command typeahead (standalone driver)
#' @description Drives shinychat's **official** slash-command typeahead palette
#'   (dev feature #239: the native `/`-triggered command menu) WITHOUT using
#'   `shinychat::chat_server()`.
#'
#'   codeagent owns its own streaming (`server_chat()` + `stream_task`), so it
#'   cannot adopt `chat_server()` (whose input observer would double-stream every
#'   message alongside codeagent's harness -- see
#'   `lessons/2026-07-03-shiny-async-interaction.md`). shinychat has no public
#'   standalone `register_slash_command()` yet (upstream TODO), so we speak its
#'   client protocol directly:
#'
#'   * **Register**: send `{type: "update_slash_commands", commands: [...]}` via
#'     the `shinyChatMessage` custom message (same envelope shinychat's
#'     `send_chat_action()` uses). Each command is `{name, description, echo}`.
#'   * **Select**: the client sends `input$<id>_slash_command = {command, userText}`.
#'     We reconstruct `/command args` and submit it through the normal input via
#'     `update_chat_user_input(submit = TRUE)`, so all routing stays in the one
#'     place (`server_chat` -> `.preprocess_input`): local commands are handled
#'     client-of-LLM, skills inject their prompt, etc.
#'
#'   Graceful degradation: on a shinychat build without the typeahead, the
#'   registration message is simply ignored and the footer `pickerInput` remains
#'   as the fallback slash UI. REPL is unaffected (uses `.preprocess_input`).
#' @name server_slash
#' @keywords internal
NULL

# Build the slash-command definitions for the client typeahead: local commands
# (handled without the LLM) + discovered skills. echo = FALSE for all, because
# codeagent re-submits the reconstructed input through the normal path, which
# renders the user message itself (avoids a double user bubble).
# Truncate a slash-command description for the palette (long skill descriptions
# like /cli overflow the dropdown). Keeps it to one line, adds an ellipsis.
.truncate_desc <- function(x, n = 72L) {
  x <- gsub("[\r\n]+", " ", as.character(x %||% ""))
  x <- trimws(x)
  if (nchar(x) <= n) return(x)
  paste0(substr(x, 1L, n - 1L), "\u2026")
}

# `local_echo`: TRUE under shinychat history, where a local command is an
# exchange like any input (the browser echoes it and the owner admits it).
.slash_command_defs <- function(cwd = getwd(), skills = NULL, local_echo = FALSE) {
  local_desc <- c(
    model    = "Switch the model", compact = "Compact the context now",
    clear    = "Clear the conversation", rewind = "Rewind the last turn(s)",
    help     = "Show help", sessions = "List saved sessions",
    budget   = "Show token budget",
    bg       = "Run a task in a background sub-agent",
    bgstatus = "List background sub-agents"
  )
  # Local commands: echo = FALSE. They do NOT go to the LLM, so we must not let
  # shinychat enter its "awaitResponse" (loading spinner waiting for AI) state.
  # We render the user-echo bubble + result ourselves in the dispatcher so the
  # invocation is still visible in the chat log (matching assistant-ui /
  # Claude Code convention) without a hanging loading state.
  local_defs <- lapply(.LOCAL_COMMANDS, function(nm) {
    list(name = nm, description = unname(local_desc[nm]) %||% nm, echo = isTRUE(local_echo))
  })

  # Skill commands: echo = TRUE (shinychat's default for handler-backed
  # commands). shinychat renders the "/skill args" user bubble and enters the
  # awaitResponse state, which is correct because skills DO invoke the LLM.
  skill_defs <- tryCatch({
    metas <- list_skills_meta(cwd, skills)
    lapply(metas, function(m) {
      list(name = m$name,
           description = .truncate_desc(m$description %||% m$name),
           echo = TRUE)
    })
  }, error = function(e) list())

  # De-duplicate by name (a command may also be a skill, e.g. /compact).
  # Local wins on conflict (its echo=FALSE + manual handling is intentional).
  all_defs <- c(local_defs, skill_defs)
  seen <- character(0)
  out  <- list()
  for (d in all_defs) {
    if (is.null(d$name) || d$name %in% seen) next
    seen <- c(seen, d$name)
    out  <- c(out, list(d))
  }
  out
}

# Send the command definitions to the client typeahead (shinychat protocol).
.send_slash_commands <- function(session, cwd = getwd(), id = "chat", skills = NULL) {
  defs <- tryCatch(.slash_command_defs(cwd, skills,
                                       local_echo = !is.null(.history_owner(session, id))),
                   error = function(e) list())
  if (!length(defs)) return(invisible(FALSE))
  resolved <- tryCatch(session$ns(id), error = function(e) id)
  if (is.null(resolved) || !nzchar(resolved)) resolved <- id
  tryCatch(
    session$sendCustomMessage("shinyChatMessage", list(
      id     = resolved,
      action = list(type = "update_slash_commands", commands = defs)
    )),
    error = function(e) NULL)
  invisible(TRUE)
}

#' Convert a skill prompt to shinychat slash-command content
#'
#' @param input Character input or a list of turn contents whose first
#'   character element is the skill prompt.
#' @param parsed Parsed slash-command metadata.
#' @param redact_user_text Whether to replace the user arguments with a
#'   redaction marker.
#' @return The input with its text converted to `ContentSlashCommand` when the
#'   command is a skill and shinychat provides the constructor.
#' @keywords internal
.as_skill_slash_content <- function(input, parsed, redact_user_text = FALSE) {
  constructor <- .shinychat_export("ContentSlashCommand")
  if (!is.function(constructor) || !identical(parsed$type, "skill")) return(input)
  user_text <- if (isTRUE(redact_user_text)) "[redacted]" else parsed$args %||% ""
  wrap <- function(text) constructor(
    text = text, command = parsed$name %||% "", user_text = user_text)
  if (is.character(input) && length(input) == 1L) return(wrap(input))
  # the skill prompt: the first text element (the system-reminder is its own
  # ContentText block, before or after it, and stays outside the command)
  if (is.list(input) && length(input) > 0L) {
    at <- which(vapply(input, function(x) is.character(x) && length(x) == 1L,
                       logical(1)))[1L]
    if (!is.na(at)) input[[at]] <- wrap(input[[at]])
  }
  input
}

#' @keywords internal
server_slash <- function(input, session, cwd = getwd(), id = "chat",
                         stream_task = NULL,
                         chat = NULL, settings = NULL, state = NULL,
                         start_turn = NULL) {
  # Register commands once the client has connected (after the first flush).
  tryCatch(
    session$onFlushed(function() .send_slash_commands(session, cwd, id, settings$skills),
                      once = TRUE),
    error = function(e) .send_slash_commands(session, cwd, id, settings$skills))

  # Selection -> dispatch DIRECTLY (never re-submit; see @details).
  shiny::observeEvent(input[[paste0(id, "_slash_command")]], {
    parsed <- .slash_parse_selection(input[[paste0(id, "_slash_command")]])
    if (is.null(parsed)) return()
    # Under shinychat history an echoed command (local or skill) is an input
    # like a typed message: the owner admits it (answering the browser, which
    # holds it) and the turn answers that exchange, as chat_server() does.
    # start_turn() runs local commands with the exchange's stream.
    owner <- .history_owner(session, id)
    if (!is.null(owner) && isTRUE(input[[paste0(id, "_slash_command")]]$echo)) {
      val <- paste0("/", parsed$name,
                    if (nzchar(parsed$args)) paste0(" ", parsed$args) else "")
      data <- input[[paste0(id, "_slash_command")]]
      admitted <- tryCatch(owner$admit_wire_input(data, function(attachments) val,
                                                  source = "slash"),
                           error = function(e) NULL)
      if (!is.null(admitted) && is.function(start_turn))
        tryCatch(start_turn(admitted, source = "slash"), error = function(e) NULL)
      return()
    }
    if (isTRUE(shiny::isolate(tryCatch(state$busy, error = function(e) FALSE))))
      return()   # a local command (e.g. /compact) is still in progress

    if (identical(parsed$type, "command")) {
      # Local command: does NOT touch the LLM (echo=FALSE, so shinychat renders
      # no bubble and no loading state). To keep the invocation visible in the
      # chat log -- matching assistant-ui / Claude Code convention where the
      # command AND its result are shown -- we manually echo the "/command args"
      # as a user bubble here; .handle_chat_command() then appends the result
      # (or opens a dialog, e.g. /model).
      echo_val <- paste0("/", parsed$name,
                         if (nzchar(parsed$args)) paste0(" ", parsed$args) else "")
      # Escape for safe markdown rendering: use backticks so the command text
      # is rendered as inline code and cannot inject HTML/markdown.
      tryCatch(
        shinychat::chat_append(id, sprintf("`%s`", echo_val), role = "user",
                               session = session),
        error = function(e) NULL)
      if (!is.null(chat))
        tryCatch(.handle_chat_command(parsed, chat, settings, state, session, cwd),
                 error = function(e) NULL)
      return()
    }

    # Skill command: run through the shared stream_task, which injects the
    # skill prompt (.preprocess_input -> load_skill_prompt) before streaming.
    val <- paste0("/", parsed$name,
                  if (nzchar(parsed$args)) paste0(" ", parsed$args) else "")
    if (is.function(start_turn)) {
      tryCatch(start_turn(val), error = function(e) NULL)
    } else if (!is.null(stream_task)) {
      if (isTRUE(tryCatch(stream_task$status() == "running", error = function(e) FALSE)))
        return()
      tryCatch(stream_task$invoke(val), error = function(e) NULL)
    }
  })
  invisible(NULL)
}

# Parse a client `{command, userText}` selection into a routing decision.
# Pure + testable. Returns NULL for empty/invalid input; otherwise a list
# `list(type, name, args)` where `type` is "command" (local, run directly) or
# "skill" (needs the LLM, go through stream_task).
.slash_parse_selection <- function(data) {
  cmd <- if (is.list(data)) data$command else NULL
  if (is.null(cmd) || !is.character(cmd) || length(cmd) != 1L || !nzchar(cmd))
    return(NULL)
  ut <- if (is.list(data)) (data$userText %||% "") else ""
  if (!is.character(ut) || length(ut) != 1L) ut <- ""
  list(type = if (cmd %in% .LOCAL_COMMANDS) "command" else "skill",
       name = cmd, args = ut)
}
