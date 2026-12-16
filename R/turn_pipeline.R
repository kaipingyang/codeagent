#' @title Turn pipeline helpers
#' @description
#'   Shared per-turn setup and teardown for console, Shiny, and ink frontends.
#'   Centralises: compaction, resource replacement, system-reminder injection,
#'   session save, and usage/cost reporting.
#' @name turn_pipeline
#' @keywords internal
NULL

# ---------------------------------------------------------------------------
# .inject_reminder_to_input
# ---------------------------------------------------------------------------
# Add a <system-reminder> to `input` as its own ellmer::ContentText block, next
# to the user's text (after it by default, before it with `before = TRUE`); the
# user's text itself is never changed. See .reminder_content() (R/prompts.R).
# `input` can be:
#   - character scalar (CLI / ink)
#   - list (Shiny: text element + Content attachments)
# Returns a list of turn contents (one per argument to `chat$chat()` /
# `chat$stream_async()`), or `input` unchanged when there is no reminder.
.inject_reminder_to_input <- function(input, reminder, before = FALSE) {
  if (!nzchar(paste(reminder %||% "", collapse = ""))) return(input)
  block <- .reminder_content(paste(reminder, collapse = "\n"))
  if (is.character(input)) {
    text <- paste(input, collapse = "\n")
    if (!nzchar(text)) return(list(block))
    return(if (isTRUE(before)) list(block, text) else list(text, block))
  }
  if (S7::S7_inherits(input, ellmer::Content)) input <- list(input)
  if (!is.list(input)) return(input)
  # an empty text element would become its own "[empty string]" part (shinychat
  # itself leaves an empty text out; a caller's list may still carry one)
  input <- Filter(function(x) !(is.character(x) && !any(nzchar(x))), input)
  # the user's text: the first character element or (non-reminder) ContentText
  is_text <- vapply(input, function(x)
    (is.character(x) && length(x) == 1L) ||
      (S7::S7_inherits(x, ellmer::ContentText) && !.is_reminder_content(x)),
    logical(1))
  at <- which(is_text)[1L]
  # no text (attachments only): the block goes first (`before`) or last
  if (is.na(at)) at <- if (isTRUE(before)) 0L else length(input)
  else if (isTRUE(before)) at <- at - 1L
  append(input, list(block), after = at)
}

# The positional arguments for `chat$chat()` / `chat$stream_async()`: a list of
# turn contents is spread across the dots, anything else is one argument.
.turn_input_args <- function(input) if (is.list(input)) input else list(input)

# Send `input` (a string or a list of turn contents) with `chat$chat()`.
.chat_send <- function(chat, input) do.call(chat$chat, .turn_input_args(input))

# The user's own text in turn input (before or after reminder injection): the
# first text element, without harness context. "" when there is none.
.turn_input_user_text <- function(input) {
  if (is.list(input)) input <- Filter(function(x) !.is_reminder_content(x), input)
  if (is.list(input) && length(input) &&
      S7::S7_inherits(input[[1L]], ellmer::ContentText))
    return(.strip_system_reminder(input[[1L]]@text))
  .strip_system_reminder(.user_input_text(input))
}

# The user message with the system-reminder and a host's context. By default
# the user's text comes first, then the reminder and the context. With
# `context_first`, the context, then the reminder, then the user's text: a
# host context that is the same in every conversation (what a project
# contains) then extends the prompt prefix the provider caches across
# conversations -- after the user's words and the minute-stamped reminder it
# never could (LiveTFLAI 2026-12-01: a new conversation's first request had
# ~8 k uncached tokens, ~5 k of them the same study context every time).
.inject_turn_context <- function(input, reminder, context = NULL, context_first = FALSE) {
  ctx <- paste(as.character(context %||% character()), collapse = "\n")
  if (!isTRUE(context_first) || !nzchar(ctx))
    return(.inject_reminder_to_input(input, .append_prompt_context(reminder, context)))
  block <- .append_prompt_context("", ctx)
  lead <- if (nzchar(reminder %||% "")) paste0(block, "\n\n", reminder) else block
  .inject_reminder_to_input(input, lead, before = TRUE)
}

# ---------------------------------------------------------------------------
# .turn_setup
# ---------------------------------------------------------------------------
#' Run per-turn setup: compaction, resource replacement, system-reminder injection.
#'
#' @param client A `CodeagentClient` or bare `ellmer::Chat`.
#' @param input Character scalar (CLI/ink) OR list (Shiny: text + attachments).
#' @param iteration Integer. Current loop iteration (1 = first).
#' @param cwd Character or NULL. Working directory.
#' @param compaction_ctrl A `CompactionController` or NULL.
#' @param resource_state A `ContentReplacementState` or NULL.
#' @param session_id Character or NULL. When the context changed before this
#'   turn (compaction here, or a /compact /clear /rewind since the last save),
#'   the session log records a boundary now, so the end-of-turn save only
#'   appends the new turns.
#' @param additional_context Character or NULL. Context a UserPromptSubmit
#'   hook added (see `.run_user_prompt_submit()`); appended after the
#'   system-reminder, as [agent_loop()] does.
#' @param context_first Logical. Put `additional_context` and the reminder
#'   before the user's text (see `.inject_turn_context()`).
#' @return The turn contents: `input` with the system-reminder added as its
#'   own content block (a list, see `.inject_reminder_to_input()`).
#' @keywords internal
.turn_setup <- function(client, input, iteration = 1L, cwd = NULL,
                         compaction_ctrl = NULL, resource_state = NULL,
                         session_id = NULL, additional_context = NULL,
                         context_first = FALSE) {
  chat     <- if (inherits(client, "CodeagentClient")) client$chat else client
  settings <- if (inherits(client, "CodeagentClient")) client$settings else list()
  if (is.null(cwd)) cwd <- settings$cwd %||% getwd()

  # Cheap resource replacement before summary decisions
  resource_changed <- FALSE
  if (!is.null(resource_state))
    resource_changed <- isTRUE(tryCatch(
      resource_state$maybe_replace(chat),
      error = function(e) FALSE
    ))

  # Adaptive compaction (before sending the turn)
  if (!is.null(compaction_ctrl))
    tryCatch(
      compaction_ctrl$maybe_compact(
        chat,
        settings$model_limit %||% 200000L,
        compact_model = .resolve_compact_model(chat, settings),
        model = settings$model %||% "",
        hooks = settings$hooks_registry %||% NULL,
        use_provider_usage = !resource_changed),
      error = function(e) NULL)
  if (!is.null(session_id)) .session_sync_context(chat, cwd, session_id)

  # system-reminder injection: extract text for the reminder query,
  # then inject back into the original input (preserving list shape).
  text_part <- if (is.list(input) && length(input) > 0L && is.character(input[[1L]]))
                 input[[1L]]
               else if (is.character(input))
                 input
               else ""

  reminder <- tryCatch(
    .build_system_reminder(settings, as.integer(iteration), cwd, query = text_part),
    error = function(e) "")
  .inject_turn_context(input, reminder, additional_context, context_first)
}

# ---------------------------------------------------------------------------
# .run_user_prompt_submit
# ---------------------------------------------------------------------------
# UserPromptSubmit hooks (Claude Code parity) for the entry points that do not
# go through agent_loop(): the Shiny chat, codeagent_stream_async() and the
# REPL. Runs on the text the user typed, before the Data Shield input gate,
# as agent_loop() does. Returns list(action = "allow", additional_context =
# <chr or NULL>) or list(action = "block", message = <chr>). A failing
# registry never blocks the turn.
.run_user_prompt_submit <- function(settings, input) {
  hooks <- tryCatch(settings$hooks_registry, error = function(e) NULL)
  if (is.null(hooks)) return(list(action = "allow", additional_context = NULL))
  # hooks see only what the user typed, never injected harness context (a
  # caller may hand codeagent_stream_async() input that already carries it)
  text <- .turn_input_user_text(input)
  tryCatch(hooks$run_user_prompt_submit(text),
           error = function(e) list(action = "allow", additional_context = NULL))
}

# ---------------------------------------------------------------------------
# .turn_teardown
# ---------------------------------------------------------------------------
#' Run per-turn teardown: save session and return usage + cost.
#'
#' @param client A `CodeagentClient` or bare `ellmer::Chat`.
#' @param cwd Character or NULL.
#' @param session_id Character or NULL.
#' @param presentation_text Character or NULL. Safe finalized assistant text for
#'   the session's presentation record.
#' @return Named list with elements:
#'   * `n_tokens`: integer token count (real or estimated)
#'   * `model_limit`: integer context window limit
#'   * `warning_state`: list from `calculate_token_warning_state()` or NULL
#'   * `cost_last`: numeric cost of the last turn in USD, or NA_real_
#' @keywords internal
.turn_teardown <- function(client, cwd = NULL, session_id = NULL,
                           presentation_text = NULL) {
  chat     <- if (inherits(client, "CodeagentClient")) client$chat else client
  settings <- if (inherits(client, "CodeagentClient")) client$settings else list()
  if (is.null(cwd)) cwd <- settings$cwd %||% getwd()

  tryCatch(save_session(
    chat, cwd, session_id, assistant_text_override = presentation_text),
    error = function(e) NULL)

  n    <- tryCatch(token_count_with_estimation(chat, allow_network = FALSE), error = function(e) 0L)
  lim  <- settings$model_limit %||% 200000L
  ws   <- tryCatch(calculate_token_warning_state(n, settings$model %||% ""),
                   error = function(e) NULL)
  cost <- tryCatch(chat$get_cost(include = "last"), error = function(e) NA_real_)

  list(n_tokens = n, model_limit = lim, warning_state = ws, cost_last = cost)
}
