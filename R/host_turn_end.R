# The host's on_turn_end (codeagent_server()): after each turn the host gets
# what happened and can offer next steps, shown as buttons under the reply.
# They are shinychat suggestions (class "suggestion submit": a click sends the
# text as the user's message); the model never sees them.

# What the turn did: the user's text, the reply and every tool call of the
# turns added since `round_start`. PURE apart from reading the chat's turns.
.host_turn_info <- function(chat, round_start, prompt, text) {
  turns <- tryCatch(chat$get_turns(), error = function(e) list())
  new <- if (length(turns) > round_start) turns[(round_start + 1L):length(turns)] else list()
  tools <- list()
  for (t in new) for (c in tryCatch(t@contents, error = function(e) list())) {
    if (!S7::S7_inherits(c, ellmer::ContentToolResult)) next
    req <- tryCatch(c@request, error = function(e) NULL)
    tools[[length(tools) + 1L]] <- list(
      name = tryCatch(req@name, error = function(e) NA_character_) %||% NA_character_,
      arguments = tryCatch(req@arguments, error = function(e) list()),
      value = tryCatch(c@value, error = function(e) NULL),
      error = !is.null(tryCatch(c@error, error = function(e) NULL)),
      extra = tryCatch(c@extra, error = function(e) list()))
  }
  list(prompt = paste(as.character(prompt %||% ""), collapse = " "), text = as.character(text %||% ""), tools = tools)
}

# Suggestions as buttons: a character vector, values sent on click, names (if
# any) shown. At most 4; empty ones dropped. NULL when there are none.
.suggestions_ui <- function(s) {
  if (!is.character(s) || !length(s)) return(NULL)
  keep <- !is.na(s) & nzchar(trimws(s))
  s <- utils::head(s[keep], 4L)
  if (!length(s)) return(NULL)
  labels <- names(s)
  labels <- if (is.null(labels)) unname(s) else ifelse(is.na(labels) | !nzchar(labels), unname(s), labels)
  htmltools::tags$div(class = "ca-suggestions", role = "group", `aria-label` = "Suggested next steps",
    lapply(seq_along(s), function(i)
      htmltools::tags$span(class = "suggestion submit ca-suggestion", `data-suggestion` = unname(s[[i]]),
                           title = unname(s[[i]]), labels[[i]])))
}

# Call the host; the suggestions it returns as UI, or NULL (a failing host
# shows nothing).
.host_turn_end_ui <- function(fn, chat, round_start, prompt, text) {
  info <- .host_turn_info(chat, round_start, prompt, text)
  s <- tryCatch(fn(info), error = function(e) {
    message("[codeagent] on_turn_end failed: ", conditionMessage(e)); NULL })
  .suggestions_ui(s)
}

# Call the host and show what it returns as its own message.
.host_turn_end <- function(fn, chat, round_start, prompt, text, session) {
  ui <- .host_turn_end_ui(fn, chat, round_start, prompt, text)
  if (!is.null(ui)) tryCatch(shinychat::chat_append("chat", ui, role = "assistant", session = session),
                             error = function(e) NULL)
  invisible(ui)
}
