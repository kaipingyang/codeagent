#' @title shinychat conversation history for codeagent's own chat loop
#' @description `codeagent_server(history = shinychat::history_options(...))`
#'   and `codeagent_app(ui_layout = "dsh")`: shinychat's exchange-tree history
#'   (list, switch, new, rename, delete, Edit and Retry branches, restore on
#'   reload) on top of codeagent's engine.
#'
#' Since shinychat 0.5.1.9000, history is wired only by `chat_server()`, which
#' runs its own chat loop. codeagent keeps its loop (permission gate, hooks,
#' Data Shield, compaction, citations) and attaches the history owner the way
#' `chat_server()` does, through shinychat internals that
#' `tests/testthat/test-shinychat-contract.R` pins:
#'
#' * `enable_history()` with `response_hooks` -- `start` runs a codeagent turn
#'   for an Edit or Retry, `busy` reports the turn task;
#' * `resolve_history_owner()` and the owner's `bind_stream()`: every admitted
#'   input is bound to one display stream before anything else happens;
#' * `chat_append_stream(ownership =)`: everything the turn shows (tool cards,
#'   gated reply, notes, block and error messages) goes through that one
#'   stream, so every exchange concludes.
#'
#' The owner holds the real Chat: what it records as the model context is the
#' context the model had (system-reminder and compaction included); what it
#' records as the display is exactly what the stream showed (gated text). On
#' Edit, Retry, branch switch and restore the owner sets the Chat's turns
#' itself; codeagent's save/restore callbacks carry its own per-conversation
#' state: the session id of the lossless session log ([save_session()]) and
#' the generative UI canvas.
#' @name history_shinychat
#' @keywords internal
NULL

# Version of the values codeagent saves with each history node. Records
# without it come from codeagent's earlier history, whose model context was a
# presentation copy: those continue from the session log instead.
.HISTORY_VALUES_VERSION <- 2L

# A shinychat internal, looked up at call time (pinned by the contract test).
.shinychat_internal <- function(name) utils::getFromNamespace(name, "shinychat")

# The history owner of the chat in this session, or NULL (no history).
.history_owner <- function(session, id = "chat") {
  if (is.null(session)) return(NULL)
  owner <- tryCatch(.shinychat_internal("resolve_history_owner")(session, id),
                    error = function(e) NULL)
  if (inherits(owner, "HistoryOwnerV2")) owner else NULL
}

# Bind the exchange the owner just admitted to the stream that will answer it.
# NULL without history; FALSE when the owner refused (nothing to answer: the
# caller returns without streaming).
.history_bind <- function(session, chat, source = "input", id = "chat") {
  owner <- .history_owner(session, id)
  if (is.null(owner)) return(NULL)
  ownership <- tryCatch(owner$bind_stream(chat, source = source),
                        error = function(e) NULL)
  if (is.null(ownership)) return(FALSE)
  .history_live_add(ownership)
  ownership
}

# Exchanges a live owner in this process is answering (conversation id +
# exchange id), from the moment they are bound until their stream ended. The
# stale-tail repair (.history_repair_record()) never touches one of them.
.history_live <- new.env(parent = emptyenv())
.history_live_key <- function(ownership) {
  rid <- tryCatch(ownership$owner$record@id, error = function(e) NULL)
  nid <- tryCatch(ownership$exchange_id, error = function(e) NULL)
  if (!is.character(rid) || !is.character(nid)) return(NULL)
  paste(rid, nid, sep = "/")
}
.history_live_add <- function(ownership) {
  key <- .history_live_key(ownership)
  if (!is.null(key)) assign(key, TRUE, envir = .history_live)
  invisible(key)
}
.history_live_remove <- function(ownership) {
  key <- .history_live_key(ownership)
  if (!is.null(key) && exists(key, envir = .history_live, inherits = FALSE))
    rm(list = key, envir = .history_live)
  invisible(key)
}
.history_is_live <- function(record_id, node_id)
  exists(paste(record_id, node_id, sep = "/"), envir = .history_live, inherits = FALSE)

# Show a turn's output. Without history: chat_append(). With history: the
# exchange's bound stream; a receipt that is no longer current (Stop before
# the stream opened) is drained without pulling the generator.
.show_turn <- function(session, x, ownership = NULL, id = "chat") {
  if (is.null(ownership))
    return(shinychat::chat_append(id, x, session = session))
  if (!isTRUE(tryCatch(ownership$current(), error = function(e) FALSE))) {
    tryCatch(ownership$drained(), error = function(e) NULL)
    .history_live_remove(ownership)
    return(promises::promise_resolve(NULL))
  }
  gen <- .shinychat_internal("as_generator")(x)
  p <- .shinychat_internal("chat_append_stream")(
    id, gen, role = "assistant", icon = NULL, session = session,
    ownership = ownership)
  # Conclude (if the page closed first) and settle the exchange as soon as
  # its stream has drained (see .history_conclude_closed() and
  # .history_settle_now()); the stream's own outcome is passed through.
  p <- promises::then(p,
    onFulfilled = function(value) {
      .history_conclude_closed(session, ownership, "ok")
      value
    },
    onRejected = function(reason) {
      .history_conclude_closed(session, ownership, "error")
      stop(reason)
    })
  promises::finally(p, function() {
    .history_settle_now(session, ownership)
    .history_live_remove(ownership)
  })
}

# A history write codeagent attempted failed. The server log always gets the
# exchange and the cause. A page that is still open is told the way shinychat
# tells it about its own failed writes (notify_error():
# showNotification(type = "error", duration = NULL) with a fixed text, never
# the cause -- which may name a path or, under a Data Shield, a protected
# value) -- but only where shinychat does not already: a failed settle of an
# open page is retried by shinychat's own queued settlement, which notifies
# ("Could not settle conversation"), and a failed exchange that falls back to
# throwing gets shinychat's stream notification. A closed page: the log
# only. No retry.
.history_log_failure <- function(what, node_id = NULL, cause = NULL, session = NULL,
                                 notice = NULL) {
  warning(sprintf("[codeagent] history: %s%s%s", what,
                  if (length(node_id)) paste0(" (exchange ", node_id, ")") else "",
                  if (!is.null(cause)) paste0(": ", conditionMessage(cause)) else ""),
          call. = FALSE)
  open <- !is.null(session) && !isTRUE(tryCatch(session$isClosed(), error = function(e) TRUE))
  if (open && is.character(notice) && length(notice) == 1L)
    tryCatch(shiny::showNotification(notice, type = "error", duration = NULL, session = session),
             error = function(e) NULL)
  invisible(FALSE)
}

# The page closed after the turn's reply was shown but before its stream's
# promise chain ended: the receipt is no longer current (the session is
# closed), so shinychat never concludes the exchange and it stays "pending"
# in the store -- not continuable, and save_on_disconnect skips it. Conclude
# it with the owner's own conclusion, through a receipt stand-in that is
# still current: same reply (`partial`), same client. Only for a closed
# session, an exchange still pending and still the one responding.
.history_conclude_closed <- function(session, ownership, status = "ok") {
  if (!isTRUE(tryCatch(session$isClosed(), error = function(e) FALSE))) return(invisible(FALSE))
  owner <- tryCatch(ownership$owner, error = function(e) NULL)
  priv <- tryCatch(owner$.__enclos_env__$private, error = function(e) NULL)
  node_id <- tryCatch(ownership$exchange_id, error = function(e) NULL)
  record <- tryCatch(owner$record, error = function(e) NULL)
  if (is.null(priv) || is.null(record) || !is.character(node_id) || length(node_id) != 1L)
    return(invisible(FALSE))
  node <- tryCatch(record@nodes[[node_id]], error = function(e) NULL)
  if (is.null(node) || !identical(node@status, "pending") ||
      !identical(priv$phases$responding, node_id))
    return(invisible(FALSE))
  stand_in <- list(client = ownership$client, partial = ownership$partial,
                   current = function() TRUE, finish = function() invisible())
  error <- if (identical(status, "ok")) NULL else
    .shinychat_internal("HIST_V2_ERROR_STREAM_TERMINAL")
  ok <- tryCatch({
    shiny::isolate(priv$conclude_exchange(node_id, status, error, ownership$client, stand_in))
    TRUE
  }, error = function(e)
    .history_log_failure("could not save the exchange of a page that closed", node_id, e))
  priv$phases$responding <- NULL
  invisible(isTRUE(ok))
}

# With save callbacks (codeagent always registers one) shinychat concludes an
# exchange as a "candidate" checkpoint and settles it -- captures the values,
# marks it valid -- only on the session's next flush. chat_server() gets that
# flush at once: its ExtendedTask completes the moment the stream does.
# codeagent's turn task still runs its bookkeeping (hooks, session log save)
# after the stream, so the flush comes later, and a page closed, reloaded or
# navigated away in between left the last exchange a candidate: it is saved,
# but not continuable, and save_on_disconnect skips it. Settle it here, in
# the same tick the stream drained, through the owner's own settlement (the
# queued one then finds nothing to do). Returns TRUE when it settled one.
.history_settle_now <- function(session, ownership) {
  owner <- tryCatch(ownership$owner, error = function(e) NULL) %||% .history_owner(session)
  node_id <- tryCatch(ownership$exchange_id, error = function(e) NULL)
  record <- tryCatch(owner$record, error = function(e) NULL)
  if (is.null(record) || !is.character(node_id) || length(node_id) != 1L)
    return(invisible(FALSE))
  node <- tryCatch(record@nodes[[node_id]], error = function(e) NULL)
  if (is.null(node) || !identical(node@checkpoint, "candidate") ||
      !node@status %in% c("ok", "error", "cancelled"))
    return(invisible(FALSE))
  priv <- tryCatch(owner$.__enclos_env__$private, error = function(e) NULL)
  if (is.null(priv)) return(invisible(FALSE))
  closed <- isTRUE(tryCatch(session$isClosed(), error = function(e) TRUE))
  ok <- tryCatch({
    if (!closed) {
      # The owner's settlement: values, valid checkpoint, metadata, title.
      shiny::withReactiveDomain(session, shiny::isolate(
        priv$settle_response(node_id, record@id)))
    } else {
      # The page already went away (its close was processed before the
      # stream's promise chain ended), and the owner settles only an open
      # session. Do its record part: capture the values, mark the checkpoint
      # valid, write the record straight to the store (nothing is announced
      # to a closed page).
      .history_settle_closed(owner, priv, record, node_id)
    }
    TRUE
  }, error = function(e) {
    .history_log_failure("could not settle the exchange; it stays a candidate checkpoint",
                         node_id, e)
    NA
  })
  settled <- !identical(tryCatch(owner$record@nodes[[node_id]]@checkpoint,
                                 error = function(e) ""), "candidate")
  # The owner's settlement returns without a word when it no longer applies
  # (another conversation opened meanwhile, the page detached, a child added).
  if (isTRUE(ok) && !settled)
    .history_log_failure("the exchange was not settled; it stays a candidate checkpoint", node_id)
  invisible(isTRUE(ok) && settled)
}

.history_settle_closed <- function(owner, priv, record, node_id) {
  if (isTRUE(.shinychat_internal("hist_v2_has_children")(record, node_id))) return(invisible(FALSE))
  captured <- shiny::isolate(priv$capture_values(record, node_id))
  captured@nodes[[node_id]]@checkpoint <- "valid"
  captured@response_count <- captured@response_count + 1L
  snapshot <- .shinychat_internal("hist_v2_detach_record")(captured)   # validates it too
  priv$store$put(owner$partition, snapshot)
  owner$record <- captured
  invisible(TRUE)
}

# No history owner will drive this chat: tell the browser, as chat_server(
# history = FALSE) does, so a chat UI built with history = TRUE does not keep
# its send box locked waiting for one.
.history_release_composer <- function(session, id = "chat") {
  tryCatch(.shinychat_internal("send_chat_action")(
    id, list(type = "history_update", enabled = FALSE,
             conversations = list(), active_id = NULL),
    session = session), error = function(e) NULL)
  invisible(NULL)
}

# A promise of `value` once `p` settled either way.
.settle_as <- function(p, value) {
  promises::then(promises::promise_resolve(p), function(x) value,
                 onRejected = function(e) value)
}

# The condition that ends a failed turn under history: the exchange is
# recorded as failed (Retry offered). Its message is fixed: shinychat shows it
# in a notification, and the model error itself may carry a protected value.
.history_request_failed <- function(message = "The model request failed.") {
  structure(class = c("codeagent_request_failed", "error", "condition"),
            list(message = message, call = NULL))
}

# End the exchange a turn's stream answers as failed (Retry offered), after
# the stream showed codeagent's own message. A stream that throws would do
# the same, but shinychat then also shows the error in a notification, with
# the raw message unless shiny.sanitize.errors is on; so the stream closes
# its display and reports the failure to the owner itself, as shinychat's
# own failure path does, and then ends normally. Falls back to throwing.
.history_fail_exchange <- function(session, ownership, id = "chat") {
  ok <- tryCatch({
    code <- .shinychat_internal(if (isTRUE(ownership$streamed()))
      "HIST_V2_ERROR_STREAM_TERMINAL" else "HIST_V2_ERROR_STREAM_START")
    shinychat::chat_append_message(id, list(role = "assistant", content = ""),
                                   chunk = "end", operation = "append", session = session)
    ownership$set_open(FALSE)
    ownership$owner$on_response_error(code, ownership = ownership)
    TRUE
  }, error = function(e)
    .history_log_failure("could not record the failed exchange; failing its stream instead",
                         tryCatch(ownership$exchange_id, error = function(e2) NULL), e))
  if (!isTRUE(ok)) stop(.history_request_failed())
  invisible(TRUE)
}

# The answer to an input admitted while a reply is still running: a message,
# then the exchange fails (Retry offered).
.history_busy_answer <- function(session, ownership) {
  coro::generator(function() {
    yield("A reply is still running; retry this message when it has finished.")
    .history_fail_exchange(session, ownership)
    invisible(NULL)
  })()
}

# A stopped reply under history: shinychat makes the cancelled exchange
# continuable only when the Chat's last user turn says exactly what the user
# typed. codeagent sent the typed text plus its per-turn <system-reminder>
# (its own content block; concatenated to the text in older turns), so it is
# removed from that turn: the reminder is ephemeral context, the reply it
# framed was stopped.
.history_unremind_stopped_turn <- function(chat) {
  turns <- tryCatch(chat$get_turns(), error = function(e) NULL)
  if (!length(turns)) return(invisible(FALSE))
  roles <- vapply(turns, function(t) tryCatch(t@role, error = function(e) ""), "")
  i <- utils::tail(which(roles == "user"), 1L)
  if (!length(i)) return(invisible(FALSE))
  clean <- .unremind_turn(turns[[i]])
  if (identical(clean@contents, turns[[i]]@contents)) return(invisible(FALSE))
  turns[[i]] <- clean
  tryCatch({ chat$set_turns(turns); TRUE }, error = function(e) FALSE)
}

# A host title function, called with recorded turns from which codeagent's
# injected reminder context is removed (.unremind_recorded_turns()).
# Under a Data Shield the title it returns is a string shown and stored without
# the reply's output gate, so it passes that gate here: if the gate would change
# or withhold anything, the title is the first user message (the user's own
# words, as the model received them), shortened like shinychat's own fallback.
# An error in `fn` is left to shinychat (it warns and keeps no title).
.history_title_fn <- function(fn, settings = list(), chat = NULL) {
  force(fn); force(settings); force(chat)
  function(recorded_turns) {
    turns <- .unremind_recorded_turns(recorded_turns)
    title <- fn(turns)
    if (is.null(.input_gate_shield(settings, chat)) || is.null(title)) return(title)
    text <- paste(as.character(title), collapse = " ")
    gated <- .output_gate_guarded(text, settings, chat)
    if (identical(gated$action, "pass") && identical(gated$text, text)) return(title)
    .history_fallback_title(turns)
  }
}

# The first user message of recorded turns, shortened to shinychat's fallback
# title length (50 characters, "..." when cut). NULL when there is none.
.HISTORY_TITLE_MAX <- 50L
.history_fallback_title <- function(recorded_turns) {
  for (r in recorded_turns %||% list()) {
    turn <- tryCatch(ellmer::contents_replay(r), error = function(e) NULL)
    text <- trimws(.user_turn_text(turn))
    if (!nzchar(text)) next
    if (nchar(text) <= .HISTORY_TITLE_MAX) return(text)
    return(paste0(substr(text, 1L, .HISTORY_TITLE_MAX - 3L), "..."))
  }
  NULL
}

# --- A last reply that did not finish --------------------------------------
#
# shinychat refuses a typed message when the active exchange left no valid
# checkpoint (a failed or stopped reply whose context could not be kept, or a
# tail repaired as interrupted below): Retry and Edit still work, but the
# composer only reports that the message could not be sent. codeagent shows a
# persistent hint above the composer while that is the case. The rule is
# shinychat's own (hist_v2_node_denies_typed_followup() and
# continuation_allowed(), pinned in test-shinychat-contract.R); an
# interrupted read-only view has shinychat's own notice instead.

.HISTORY_HINT <- "The last reply did not finish. Retry or edit your last message to continue."

# The hint's box; hidden until the server shows it (inst/www/agent.js).
.history_hint_ui <- function()
  htmltools::div(id = "ca_history_hint", class = "ca-history-hint", role = "status",
                 hidden = NA, .HISTORY_HINT)

# TRUE when shinychat would refuse a typed follow-up to the active exchange
# because that exchange did not finish (failed or stopped, no valid checkpoint).
# FALSE while a reply runs (pending) and for read-only views. Never errors.
.history_followup_denied <- function(owner) {
  isTRUE(tryCatch({
    priv <- owner$.__enclos_env__$private
    record <- owner$record
    if (is.null(record) || isTRUE(priv$isolated) || !is.null(priv$restriction)) return(FALSE)
    leaf <- .history_active_leaf(record)
    !is.null(.history_slot(leaf, "input")) &&
      identical(.history_slot(leaf, "checkpoint"), "invalid") &&
      isTRUE(.history_slot(leaf, "status") %in% c("error", "cancelled"))
  }, error = function(e) FALSE))
}

.history_active_leaf <- function(record) record@nodes[[record@active_leaf]]
.history_slot <- function(x, name)
  if (S7::S7_inherits(x)) S7::prop(x, name) else x[[name]]

# Show or hide the hint whenever shinychat publishes a change to the active
# conversation (its conversation_id() reactive is invalidated by every
# navigation update: open, New chat, an exchange concluded, Retry, Edit,
# branch switch). Sends only on a change.
.history_watch_hint <- function(session, owner) {
  shown <- new.env(parent = emptyenv())
  shown$value <- NA
  shiny::observe({
    tryCatch(owner$conversation_id(), error = function(e) NULL)
    denied <- shiny::isolate(.history_followup_denied(owner))
    if (identical(denied, shown$value)) return(invisible(NULL))
    shown$value <- denied
    tryCatch(session$sendCustomMessage("ca_history_hint", list(show = denied)),
             error = function(e) NULL)
    invisible(NULL)
  })
}

# --- Stale tails of conversations whose R process died ------------------------
#
# A conversation whose last exchange is still `pending` (the process died
# mid-reply) or an `ok` "candidate" (died after the reply, before settling)
# opens in shinychat as an interrupted, read-only view: New chat only, and a
# complete reply of the candidate case is hidden. codeagent repairs such a
# tail when the record is read from the store -- before shinychat decides on
# isolation -- for every path that loads a record (page load, the list, a
# switch):
# * `ok` + candidate: the reply and the model context are complete; only the
#   settlement (values, valid checkpoint) is missing. Mark it valid; its
#   values resolve from its own entry or its parent's. Safe whatever other
#   processes do.
# * `pending`, last written (`updated_at`) at least `stale_after` seconds
#   ago: a failed terminal "The reply was interrupted." under its valid
#   parent, so Retry and Edit work. A fresher pending tail may still be
#   answered by another process: left to shinychat (read-only). A record
#   without `updated_at` (a custom store) is left too, with a log line.
# Never an exchange a live owner in this process is answering
# (.history_live), and never written back by the read itself.

.HISTORY_STALE_AFTER <- 600   # seconds
.HISTORY_INTERRUPTED <- "The reply was interrupted."

.history_stale_after <- function(options = NULL) {
  v <- options$codeagent_stale_after %||%
    getOption("codeagent.history_stale_after", .HISTORY_STALE_AFTER)
  if (!is.numeric(v) || length(v) != 1L || is.na(v) || v < 0) {
    warning("[codeagent] history: `stale_after` must be a non-negative number of seconds; ",
            "using ", .HISTORY_STALE_AFTER, ".", call. = FALSE)
    v <- .HISTORY_STALE_AFTER
  }
  as.numeric(v)
}

.history_parse_time <- function(x) {
  if (!is.character(x) || length(x) != 1L || !nzchar(x)) return(NA)
  as.POSIXct(x, format = "%Y-%m-%dT%H:%M:%OSZ", tz = "UTC")
}

# The repair itself, on the plain stored list (schema 2). Returns the record,
# repaired or not.
.history_repair_record <- function(raw, stale_after = .HISTORY_STALE_AFTER,
                                   now = Sys.time(), is_live = .history_is_live) {
  if (!is.list(raw) || !identical(suppressWarnings(as.integer(raw$schema_version)), 2L))
    return(raw)
  leaf <- raw$active_leaf
  if (!is.character(leaf) || length(leaf) != 1L) return(raw)
  node <- raw$nodes[[leaf]]
  if (!is.list(node) || is.null(node$input)) return(raw)
  if (isTRUE(tryCatch(is_live(raw$id, leaf), error = function(e) FALSE))) return(raw)
  status <- node$status; checkpoint <- node$checkpoint
  if (identical(status, "ok") && identical(checkpoint, "candidate")) {
    raw$nodes[[leaf]]$checkpoint <- "valid"
    raw$response_count <- as.integer(raw$response_count %||% 0L) + 1L
    message("[codeagent] history: conversation ", raw$id, ": settled the last exchange (",
            leaf, ") that was left unsettled")
    return(raw)
  }
  if (!identical(status, "pending")) return(raw)
  written <- .history_parse_time(raw$updated_at)
  if (is.na(written)) {
    message("[codeagent] history: conversation ", raw$id, ": its last exchange (", leaf,
            ") is pending, but the record has no time of its last write; left read-only")
    return(raw)
  }
  age <- as.numeric(difftime(now, written, units = "secs"))
  if (age < stale_after) return(raw)
  raw$nodes[[leaf]]$status <- "error"
  raw$nodes[[leaf]]$error <- list(message = .HISTORY_INTERRUPTED)
  raw$nodes[[leaf]]$checkpoint <- "invalid"
  message("[codeagent] history: conversation ", raw$id, ": its last exchange (", leaf,
          ") was interrupted ", round(age), "s ago; shown as failed (Retry)")
  raw
}

# The store a history owner gets: the host's store, read through the repair.
# ---------------------------------------------------------------------------
# What the history store may hold (Data Shield) and the schema-1 backup
# ---------------------------------------------------------------------------

.HISTORY_V1_BACKUP <- "v1_backup"
.HISTORY_V1_FILES <- c("record.json", "turns.jsonl", "ui.jsonl")
.HISTORY_BLOCKED_TEXT <- "[Not stored: this message was blocked by the Data Shield (subject identifiers).]"
.HISTORY_HELD_TEXT <- paste("[Not stored: this message looked like a table of results;",
                            "the Data Shield held it and it was not sent to the model.]")
.HISTORY_HELD_CONTEXT_TEXT <- paste("[Not stored: this message looked like subject-level data from",
                                    "outside the loaded study; the Data Shield held it and it was not",
                                    "sent to the model.]")

# Messages the user confirmed in the input gate's question card ("Send it to
# the model"), by text hash, on the session's Chat. Until a held message is
# confirmed the store keeps the placeholder; once it is, the next write keeps
# what the model got.
.history_sent_registry <- function(chat) {
  if (!is.environment(chat)) return(NULL)
  reg <- tryCatch(attr(chat, "codeagent_history_sent", exact = TRUE), error = function(e) NULL)
  if (is.environment(reg)) return(reg)
  reg <- new.env(parent = emptyenv())
  ok <- tryCatch({ attr(chat, "codeagent_history_sent") <- reg; TRUE }, error = function(e) FALSE)
  if (isTRUE(ok)) reg else NULL
}

# Record that the texts of `input` (a string, or a contents list) were sent to
# the model after the user confirmed them.
.history_mark_sent <- function(chat, input) {
  reg <- .history_sent_registry(chat)
  if (is.null(reg)) return(invisible(FALSE))
  els <- if (is.list(input)) input else list(input)
  for (el in els) {
    txt <- if (is.character(el)) el else tryCatch(.input_gate_content_text(el), error = function(e) "")
    if (is.character(txt) && length(txt) == 1L && nzchar(txt))
      assign(rlang::hash(txt), TRUE, envir = reg)
  }
  invisible(TRUE)
}

# function(text) -> the text the store may keep, for the session's Data
# Shield; NULL without a shield. The gate's own decision, recomputed on the
# stored text (shinychat records a message when it is admitted, before the
# gate runs): subject identifiers -> a placeholder (the message was blocked
# and never sent); under shield_prompt("block") any protected value -> the
# placeholder; under "ask" a pasted table of results -> a placeholder until the
# user confirms sending it (.history_mark_sent()), so a table the user chose
# not to send is never stored; other protected values -> the redacted text the
# model got. A scan error stores the placeholder (fail closed). The scan is
# cached per text (so is whether it holds a table); the confirmation is
# looked up on every write.
.history_scrubber <- function(settings, chat) {
  cache <- new.env(parent = emptyenv())
  held_table <- function(key, text) {
    tk <- paste0(key, ":table")
    hit <- cache[[tk]]
    if (is.null(hit)) {
      hit <- !is.null(tryCatch(.input_gate_table(text), error = function(e) "?"))
      assign(tk, hit, envir = cache)
    }
    hit
  }
  function(text) {
    shield <- .input_gate_shield(settings, chat)
    if (is.null(shield) || !is.character(text) || length(text) != 1L || !nzchar(text))
      return(text)
    policy <- settings$data_shield_prompt_on_fail %||%
      tryCatch(shield$prompt_on_fail(), error = function(e) NULL) %||% "redact"
    key <- rlang::hash(text)
    out <- cache[[key]]
    if (is.null(out)) {
      r <- tryCatch(shield$scan_prompt(text, on_fail = "redact", on_progress = NULL,
                                       scanners = c("regex", "value_match")),
                    error = function(e) NULL)
      out <- if (is.null(r) || isTRUE(r$identifier)) .HISTORY_BLOCKED_TEXT
             else if (identical(policy, "block") && !identical(r$action %||% "pass", "pass"))
               .HISTORY_BLOCKED_TEXT
             else if (is.character(r$text) && length(r$text) == 1L) r$text
             else .HISTORY_BLOCKED_TEXT
      assign(key, out, envir = cache)
      # identifier-shaped values in context (shield_context()): held like a table
      assign(paste0(key, ":context"), !is.null(r) && !is.null(r$context), envir = cache)
    }
    held_ctx <- isTRUE(cache[[paste0(key, ":context")]])
    # a pasted table the user has not (yet) confirmed sending: not stored. Only
    # where the gate can ask (a Shiny session); without a question card the
    # gate sends it on.
    if (!identical(out, .HISTORY_BLOCKED_TEXT) && identical(policy, "ask") &&
        is.function(settings$shiny_ask_question_fn) &&
        (held_ctx || held_table(key, text))) {
      reg <- .history_sent_registry(chat)
      if (is.null(reg) || is.null(reg[[key]]))
        return(if (held_ctx) .HISTORY_HELD_CONTEXT_TEXT else .HISTORY_HELD_TEXT)
    }
    out
  }
}

# The record with every typed message and the title passed through `scrub`
# (schema 2: nodes[[id]]$input$segments[[k]]$content; schema 1 records are not
# written by this shinychat).
.history_scrub_record <- function(record, scrub) {
  if (!is.function(scrub) || !is.list(record)) return(record)
  if (is.character(record$title) && length(record$title) == 1L)
    record$title <- scrub(record$title)
  for (id in names(record$nodes)) {
    segs <- record$nodes[[id]]$input$segments
    if (!is.list(segs)) next
    for (k in seq_along(segs)) {
      txt <- segs[[k]]$content
      if (is.character(txt) && length(txt) == 1L)
        record$nodes[[id]]$input$segments[[k]]$content <- scrub(txt)
    }
  }
  record
}

# ---- recorded turns that can be read back --------------------------------
# shinychat stores each recorded model turn with jsonlite::serializeJSON(). A
# turn holding a weak reference or an external pointer, or a call whose text
# has one (a tool error's stack trace: "rlang::wref_key(<weak reference>)"),
# is written but cannot be read back: shinychat then drops the line ("Skipping
# malformed JSONL line") and those turns are lost. Before a write, a turn that
# does not survive the round trip is repaired: stack traces and source
# references are dropped, and weak references, external pointers and calls
# that do not parse become NULL. A turn that round-trips is written unchanged.

.HISTORY_DROP_ATTRS <- c("stack.trace", "srcref", "srcfile", "wholeSrcref", "trace")

.history_parses <- function(code) {
  isTRUE(tryCatch({ parse(text = code, keep.source = FALSE); TRUE }, error = function(e) FALSE))
}

# Types serializeJSON() writes and unserializeJSON() always reads back. A
# value made only of these (attributes included) round-trips, so it needs no
# serialize/unserialize check; anything else (a call, a symbol, a closure, an
# environment, a weak reference, an external pointer, S4, ...) takes the full
# check, so the result is the same either way.
.HISTORY_PLAIN_TYPES <- c("NULL", "list", "logical", "integer", "double", "character",
                          "complex")

.history_plain <- function(x, depth = 0L) {
  if (depth > 200L || !(typeof(x) %in% .HISTORY_PLAIN_TYPES)) return(FALSE)
  at <- attributes(x)
  for (a in at) if (!.history_plain(a, depth + 1L)) return(FALSE)
  if (is.list(x)) for (el in x) if (!.history_plain(el, depth + 1L)) return(FALSE)
  TRUE
}

.history_json_plain <- function(json) {
  types <- regmatches(json, gregexpr('"type":"[A-Za-z0-9_]+"', json, perl = TRUE))[[1L]]
  all(substr(types, 9L, nchar(types) - 1L) %in% .HISTORY_PLAIN_TYPES)
}

.history_roundtrips <- function(x) {
  if (.history_plain(x)) return(TRUE)
  isTRUE(tryCatch({
    j <- suppressWarnings(jsonlite::serializeJSON(x, digits = 17))
    jsonlite::unserializeJSON(j)
    TRUE
  }, error = function(e) FALSE))
}

# Every write re-sends the conversation's turns; the check is remembered per
# text (by hash) so each turn is decoded once per process.
.history_json_ok <- new.env(parent = emptyenv())

.history_json_roundtrips <- function(json) {
  key <- rlang::hash(json)
  hit <- .history_json_ok[[key]]
  if (!is.null(hit)) return(hit)
  ok <- .history_json_plain(json) ||
    isTRUE(tryCatch({ jsonlite::unserializeJSON(json); TRUE }, error = function(e) FALSE))
  if (length(ls(.history_json_ok, all.names = TRUE)) > 5000L)
    rm(list = ls(.history_json_ok, all.names = TRUE), envir = .history_json_ok)
  assign(key, ok, envir = .history_json_ok)
  ok
}

# An R object without what cannot be serialized and read back.
.history_safe_object <- function(x, depth = 0L) {
  if (depth > 200L) return(NULL)
  if (typeof(x) %in% c("weakref", "externalptr")) return(NULL)
  if (is.language(x) && !is.symbol(x)) {
    code <- tryCatch(paste(deparse(x, width.cutoff = 500L), collapse = "\n"), error = function(e) "")
    if (!.history_parses(code)) return(NULL)
  }
  if (is.environment(x)) return(x)
  for (a in intersect(names(attributes(x)), .HISTORY_DROP_ATTRS)) attr(x, a) <- NULL
  if (is.list(x) || is.pairlist(x)) {
    for (i in seq_along(x)) {
      v <- .history_safe_object(x[[i]], depth + 1L)
      if (is.null(v)) x[i] <- list(NULL) else x[[i]] <- v
    }
  }
  at <- attributes(x)
  for (a in setdiff(names(at), c("names", "class", "dim", "dimnames", "row.names", "levels"))) {
    v <- .history_safe_object(at[[a]], depth + 1L)
    attr(x, a) <- v
  }
  x
}

# The same repair on serializeJSON() text that does not read back.
.history_safe_json_node <- function(x, depth = 0L) {
  if (!is.list(x) || is.null(x$type) || depth > 400L) return(x)
  null_node <- list(type = "NULL", attributes = stats::setNames(list(), character(0)),
                    value = stats::setNames(list(), character(0)))
  if (x$type %in% c("weakref", "externalptr")) return(null_node)
  if (identical(x$type, "language") &&
      !.history_parses(paste(unlist(x$value), collapse = "\n"))) return(null_node)
  if (is.list(x$attributes)) {
    keep <- setdiff(names(x$attributes), .HISTORY_DROP_ATTRS)
    attrs <- x$attributes[keep]
    if (!length(attrs)) attrs <- stats::setNames(list(), character(0))
    for (k in names(attrs)) attrs[[k]] <- .history_safe_json_node(attrs[[k]], depth + 1L)
    x$attributes <- attrs
  }
  if (is.list(x$value) && x$type %in% c("list", "pairlist", "S4", "closure", "environment"))
    for (i in seq_along(x$value)) {
      v <- .history_safe_json_node(x$value[[i]], depth + 1L)
      if (!is.null(v)) x$value[[i]] <- v
    }
  x
}

.history_safe_turn_json <- function(json) {
  if (.history_json_roundtrips(json)) return(json)
  tree <- tryCatch(jsonlite::fromJSON(json, simplifyVector = FALSE), error = function(e) NULL)
  if (is.null(tree)) return(json)
  fixed <- tryCatch(as.character(jsonlite::toJSON(.history_safe_json_node(tree), auto_unbox = TRUE,
                                                   digits = NA, null = "null", na = "null")),
                    error = function(e) NULL)
  if (is.null(fixed) || !.history_json_roundtrips(fixed)) return(json)
  # written the way shinychat writes a turn
  obj <- jsonlite::unserializeJSON(fixed)
  as.character(jsonlite::serializeJSON(obj, digits = 17))
}

.history_safe_turn <- function(turn) {
  if (is.character(turn) && length(turn) == 1L) return(.history_safe_turn_json(turn))
  if (!is.list(turn) || .history_roundtrips(turn)) return(turn)
  .history_safe_object(turn)
}

# The record with every recorded model turn readable back (schema 2:
# nodes[[id]]$state[["shinychat:turns"]]$data; schema 1: nodes[[id]]$turns).
.history_safe_record <- function(record) {
  if (!is.list(record) || !is.list(record$nodes)) return(record)
  for (id in names(record$nodes)) {
    node <- record$nodes[[id]]
    if (!is.list(node)) next
    st <- node$state[["shinychat:turns"]]
    if (is.list(st) && is.list(st$data) && length(st$data))
      for (k in seq_along(st$data)) {
        v <- .history_safe_turn(st$data[[k]])
        if (!is.null(v)) record$nodes[[id]]$state[["shinychat:turns"]]$data[[k]] <- v
      }
    if (is.list(node$turns) && length(node$turns))
      for (k in seq_along(node$turns)) {
        v <- .history_safe_turn(node$turns[[k]])
        if (!is.null(v)) record$nodes[[id]]$turns[[k]] <- v
      }
  }
  record
}

# Directory of conversation `id` in a FileConversationStore (NULL for another
# kind of store). Uses the store's own path functions (pinned by
# tests/testthat/test-shinychat-contract.R).
.history_conversation_dir <- function(store, partition, id) {
  if (!inherits(store, "FileConversationStore")) return(NULL)
  tryCatch(.shinychat_internal("safe_conv_path")(
    store$.__enclos_env__$private$partition_dir(partition), id),
    error = function(e) NULL)
}

.history_file_schema <- function(file) {
  raw <- tryCatch(jsonlite::fromJSON(file, simplifyVector = FALSE), error = function(e) NULL)
  if (is.null(raw)) return(NA_integer_)
  v <- raw$schema_version %||% 1L
  suppressWarnings(as.integer(v))
}

# Before a schema-1 conversation is rewritten as schema 2 (shinychat deletes
# its turns.jsonl and ui.jsonl), copy its files to <conversation>/v1_backup/
# once. Copied into a temporary directory first and renamed, so a backup is
# whole or absent; a failed backup stops the write and the conversation stays
# schema 1.
#
# A directory whose record.json was read as schema 2 is remembered for the
# process (`.history_schema2_dirs`), so later writes do not read the whole
# record again. The memory holds only while the directory has no turns.jsonl
# / ui.jsonl (a schema-1 conversation's files, which the schema-2 rewrite
# deletes and codeagent_history_restore_v1() puts back; it also forgets the
# directory).
.history_schema2_dirs <- new.env(parent = emptyenv())

.history_schema2_key <- function(cdir) normalizePath(cdir, winslash = "/", mustWork = FALSE)

.history_schema2_forget <- function(cdir) {
  key <- .history_schema2_key(cdir)
  if (exists(key, envir = .history_schema2_dirs, inherits = FALSE))
    rm(list = key, envir = .history_schema2_dirs)
  invisible(NULL)
}

.history_backup_v1 <- function(store, partition, record) {
  if (!identical(suppressWarnings(as.integer(record$schema_version)), 2L)) return(invisible(FALSE))
  cdir <- .history_conversation_dir(store, partition, record$id)
  if (is.null(cdir)) return(invisible(FALSE))
  key <- .history_schema2_key(cdir)
  if (isTRUE(.history_schema2_dirs[[key]]) &&
      !any(file.exists(file.path(cdir, setdiff(.HISTORY_V1_FILES, "record.json")))))
    return(invisible(FALSE))
  rec <- file.path(cdir, "record.json")
  bak <- file.path(cdir, .HISTORY_V1_BACKUP)
  if (!file.exists(rec) || dir.exists(bak)) return(invisible(FALSE))
  schema <- .history_file_schema(rec)
  if (identical(schema, 2L)) {
    if (length(ls(.history_schema2_dirs, all.names = TRUE)) > 5000L)
      rm(list = ls(.history_schema2_dirs, all.names = TRUE), envir = .history_schema2_dirs)
    assign(key, TRUE, envir = .history_schema2_dirs)
  }
  if (!identical(schema, 1L)) return(invisible(FALSE))
  tmp <- file.path(cdir, paste0(".", .HISTORY_V1_BACKUP, ".tmp"))
  unlink(tmp, recursive = TRUE)
  files <- file.path(cdir, .HISTORY_V1_FILES)
  files <- files[file.exists(files)]
  ok <- dir.create(tmp, showWarnings = FALSE) &&
    all(file.copy(files, tmp, copy.date = TRUE)) &&
    identical(unname(tools::md5sum(files)), unname(tools::md5sum(file.path(tmp, basename(files))))) &&
    file.rename(tmp, bak)
  if (!isTRUE(ok)) {
    unlink(tmp, recursive = TRUE)
    stop(sprintf("Could not back up conversation %s before upgrading it; it was not changed.",
                 record$id), call. = FALSE)
  }
  invisible(TRUE)
}

# The store's get(), with its "Skipping malformed JSONL line" warnings turned
# into one warning naming the conversation: those model turns are left out of
# the conversation (and out of a schema-2 rewrite of it); its v1 backup keeps
# the original lines.
.history_get_noting_lost <- function(store, partition, id) {
  lost <- character(0)
  rec <- withCallingHandlers(store$get(partition, id), warning = function(w) {
    msg <- conditionMessage(w)
    if (grepl("malformed JSONL line", msg, fixed = TRUE)) {
      lost <<- c(lost, sub("^Skipping malformed JSONL line ([^:]+:[0-9]+).*$", "\\1",
                           strsplit(msg, "\n", fixed = TRUE)[[1L]][1L]))
      invokeRestart("muffleWarning")
    }
  })
  if (!length(lost)) return(rec)
  fixed <- .history_get_repaired(store, partition, id)
  if (!is.null(fixed)) {
    warning(sprintf(paste("Conversation %s: %d unreadable line(s) (%s) were repaired on reading",
                          "(stack traces and unreadable values dropped); its files are unchanged."),
                    id, length(lost), paste(basename(lost), collapse = ", ")), call. = FALSE)
    return(fixed)
  }
  warning(sprintf(paste("Conversation %s: %d unreadable line(s) left out (%s).",
                        "If it is upgraded, its v1_backup/ keeps them."),
                  id, length(lost), paste(basename(lost), collapse = ", ")), call. = FALSE)
  rec
}

# A schema-1 conversation read from a repaired copy: its unreadable
# turns.jsonl lines (written before turns were repaired on writing) are
# repaired as on writing (.history_safe_turn_json()) in a temporary copy, so
# its model turns are not lost. NULL when that does not give a clean read.
# The conversation's own files are only read.
.history_get_repaired <- function(store, partition, id) {
  cdir <- .history_conversation_dir(store, partition, id)
  if (is.null(cdir) || !identical(.history_file_schema(file.path(cdir, "record.json")), 1L) ||
      !file.exists(file.path(cdir, "turns.jsonl")))
    return(NULL)
  tmp <- tempfile("ca_history_")
  on.exit(unlink(tmp, recursive = TRUE), add = TRUE)
  tryCatch({
    copy <- shinychat::FileConversationStore$new(dir = tmp)
    tdir <- .history_conversation_dir(copy, partition, id)
    dir.create(dirname(tdir), recursive = TRUE, showWarnings = FALSE)
    if (!isTRUE(file.copy(cdir, dirname(tdir), recursive = TRUE))) return(NULL)
    unlink(file.path(tdir, .HISTORY_V1_BACKUP), recursive = TRUE)
    lines <- readLines(file.path(tdir, "turns.jsonl"), warn = FALSE, encoding = "UTF-8")
    lines <- vapply(lines, function(l) {
      o <- tryCatch(jsonlite::fromJSON(l, simplifyVector = FALSE), error = function(e) NULL)
      if (!is.list(o) || !is.character(o$data) || length(o$data) != 1L) return(l)
      d <- .history_safe_turn_json(o$data)
      if (identical(d, o$data)) l
      else as.character(jsonlite::toJSON(list(seq = o$seq, data = d), auto_unbox = TRUE, digits = NA))
    }, "", USE.NAMES = FALSE)
    writeLines(lines, file.path(tdir, "turns.jsonl"), useBytes = TRUE)
    bad <- FALSE
    rec <- withCallingHandlers(copy$get(partition, id), warning = function(w) {
      if (grepl("malformed JSONL line", conditionMessage(w), fixed = TRUE)) bad <<- TRUE
      invokeRestart("muffleWarning")
    })
    if (bad) NULL else rec
  }, error = function(e) NULL)
}

.HistoryRepairStore <- R6::R6Class(".HistoryRepairStore",
  inherit = shinychat::ConversationStore,
  public = list(
    inner = NULL, stale_after = NULL, scrub = NULL,
    # scrub: NULL or function(text) giving what may be stored for a message
    # the user typed (.history_scrubber()).
    initialize = function(inner, stale_after = .HISTORY_STALE_AFTER, scrub = NULL) {
      self$inner <- inner
      self$stale_after <- stale_after
      self$scrub <- scrub
    },
    list = function(partition) self$inner$list(partition),
    get = function(partition, id)
      .history_repair_record(.history_get_noting_lost(self$inner, partition, id),
                             self$stale_after),
    # What is stored is what passed the Data Shield input gate; a schema-1
    # conversation keeps its files in v1_backup/ before shinychat rewrites it
    # as schema 2 (codeagent_history_restore_v1() puts them back).
    put = function(partition, record) {
      record <- .history_scrub_record(record, self$scrub)
      record <- .history_safe_record(record)
      .history_backup_v1(self$inner, partition, record)
      self$inner$put(partition, record)
    },
    delete = function(partition, id) self$inner$delete(partition, id),
    search = function(partition, query) self$inner$search(partition, query),
    total_size = function(partition) self$inner$total_size(partition)
  )
)

#' Protect a host's own shinychat conversation store
#'
#' @description For hosts that call [shinychat::chat_server()] themselves
#'   (not [codeagent_server()]), this wraps their conversation store with the
#'   protections `codeagent_server(history =)` applies:
#'
#'   * a schema-1 conversation keeps its `record.json`, `turns.jsonl` and
#'     `ui.jsonl` in `v1_backup/` (checked by md5) before shinychat rewrites
#'     it as schema 2, so [codeagent_history_restore_v1()] can put it back;
#'   * objects that cannot be read back (environments, external pointers in a
#'     tool error's call stack) are taken out before a turn is written;
#'   * a schema-1 conversation with an unreadable turn line is read from a
#'     repaired copy, so its turns are kept (its own files are only read);
#'   * with `data_shield`, what the user typed is stored as the Data Shield
#'     input gate lets it through: a message with subject identifiers is
#'     stored as a placeholder, other protected values as replaced text.
#'
#' @param store A [shinychat::ConversationStore] (e.g.
#'   `shinychat::FileConversationStore$new(dir)`), or a directory path for one.
#' @param data_shield Optional [DataShield] whose rules
#'   filter stored user messages. `NULL`: messages are stored as typed.
#' @param stale_after Seconds after which a reply still marked running is
#'   shown as interrupted. Default: `getOption("codeagent.history_stale_after", 600)`.
#' @return A store to pass to `shinychat::history_options(store =)`.
#' @examples
#' \dontrun{
#' store <- codeagent_history_store(
#'   shinychat::FileConversationStore$new("history"))
#' shinychat::chat_server("chat", client,
#'   history = shinychat::history_options(store = store))
#' }
#' @export
codeagent_history_store <- function(store, data_shield = NULL, stale_after = NULL) {
  if (is.character(store) && length(store) == 1L && nzchar(store))
    store <- shinychat::FileConversationStore$new(dir = store)
  if (inherits(store, ".HistoryRepairStore")) store <- store$inner
  if (!inherits(store, "ConversationStore"))
    stop("`store` must be a shinychat ConversationStore or a directory path.", call. = FALSE)
  if (!is.null(data_shield) && !inherits(data_shield, "DataShield"))
    stop("`data_shield` must be NULL or a DataShield.", call. = FALSE)
  scrub <- if (!is.null(data_shield))
    .history_scrubber(list(data_shield_engine = data_shield), NULL)
  .HistoryRepairStore$new(store,
    .history_stale_after(list(codeagent_stale_after = stale_after)), scrub = scrub)
}

.enable_shinychat_history <- function(input, session, chat, core, options,
                                      greeting = NULL, on_restore = NULL) {
  if (!inherits(options, "chat_history_config"))
    stop("`history` must be NULL, \"codeagent\" or shinychat::history_options().",
         call. = FALSE)
  settings <- core$settings
  state    <- core$state
  cwd      <- settings$cwd %||% getwd()

  # Conversations left by a process that died mid-turn open repaired (above).
  # Messages are stored as the Data Shield input gate let them through.
  # A store the host already wrapped with codeagent_history_store() is
  # unwrapped first (one layer); the session's own shield filters messages
  # unless the host gave one.
  st <- options$store
  host_scrub <- NULL
  if (inherits(st, ".HistoryRepairStore")) { host_scrub <- st$scrub; st <- st$inner }
  options$store <- .HistoryRepairStore$new(
    .shinychat_internal("resolve_store")(st), .history_stale_after(options),
    scrub = host_scrub %||% .history_scrubber(settings, chat))

  # Titles. "auto" asks the model for a title and shows it without the Data
  # Shield output gate: with a shield it is off (the title is the first user
  # message). A host function(recorded_turns) is host code and is kept, with
  # or without a shield; it receives the turns without codeagent's injected
  # <system-reminder> context, so a title built from the first user message is
  # the user's words. Under a shield its title passes the output gate
  # (.history_title_fn()).
  if (!is.null(.input_gate_shield(settings, chat)) && identical(options$title, "auto"))
    options["title"] <- list(NULL)
  if (is.function(options$title)) options$title <- .history_title_fn(options$title, settings, chat)

  # The system prompt codeagent runs with. shinychat writes the prompt it
  # recorded back onto the Chat on open, Edit, Retry and branch switch (it may
  # describe tools, a permission mode or a canvas this session no longer
  # has); the restore callback puts this one back. Taken before shinychat
  # acts on each such input (a higher priority than its observers) and once
  # now, for the restore on page load.
  live <- new.env(parent = emptyenv())
  live$prompt <- tryCatch(chat$get_system_prompt(), error = function(e) NULL)
  live$conversation <- NULL
  snapshot_prompt <- function() {
    p <- tryCatch(chat$get_system_prompt(), error = function(e) NULL)
    if (!is.null(p)) live$prompt <- p
    invisible(NULL)
  }
  for (nm in c("chat_history_select", "chat_message_edit", "chat_message_resubmit",
               "chat_message_navigate"))
    local({
      key <- nm
      shiny::observeEvent(input[[key]], snapshot_prompt(), priority = 1000,
                          ignoreInit = TRUE)
    })

  send_budget <- function() tryCatch({
    n <- token_count_with_estimation(chat, allow_network = FALSE)
    session$sendCustomMessage("update_budget",
      .budget_payload(n, settings$model_limit %||% 200000L, settings$model %||% ""))
  }, error = function(e) NULL)

  # The first decision (restored or not) and every New chat: a fresh
  # conversation starts with fresh codeagent state and the greeting.
  settled <- function(restored) {
    # the history owner announced itself (its first decision): the input may open
    shiny::isolate(state$history_ready <- TRUE)
    if (isTRUE(restored)) return(invisible(NULL))
    live$conversation <- NULL
    tryCatch(.genui_reset(settings), error = function(e) NULL)
    .clear_interactions(state)
    .reset_session_state(state)
    if (!is.null(greeting)) tryCatch(
      shinychat::chat_set_greeting("chat", .as_host_greeting(greeting), session = session),
      error = function(e) NULL)
    send_budget()
    invisible(NULL)
  }

  shiny::isolate(state$history_ready <- FALSE)
  .shinychat_internal("enable_history")(
    "chat", chat, options = options, session = session,
    settled_hook = settled,
    response_hooks = list(
      # Edit / Retry: the owner has set the Chat to the parent's context and
      # admitted the replacement; codeagent runs the turn.
      start  = function(user_input) core$start_turn(user_input),
      busy   = core$busy,
      commit = function(content) invisible(NULL)))
  owner <- .history_owner(session)
  if (is.null(owner))
    stop("shinychat did not attach a history owner.", call. = FALSE)

  owner$add_save_callback(function(values) {
    live$conversation <- tryCatch(shiny::isolate(owner$conversation_id()),
                                  error = function(e) live$conversation)
    values$codeagent_history <- .HISTORY_VALUES_VERSION
    values$codeagent_session_id <- shiny::isolate(state$session_id)
    snap <- tryCatch(.genui_snapshot(settings, chat), error = function(e) {
      .history_log_failure("the canvas is saved without its state", NULL, e, session = session,
                           notice = "Could not save the canvas with the conversation")
      NULL
    })
    if (!is.null(snap)) values$codeagent_genui <- snap
    values
  })

  .history_watch_hint(session, owner)

  owner$add_restore_callback(function(values) {
    conv <- tryCatch(shiny::isolate(owner$conversation_id()), error = function(e) NULL)
    .history_restore_values(values, chat, settings, state, cwd,
                            operation = .history_operation(owner),
                            other_conversation = !identical(conv, live$conversation),
                            prompt = live$prompt)
    live$conversation <- conv
    snapshot_prompt()
    send_budget()
    if (is.function(on_restore)) tryCatch(on_restore(chat), error = function(e)
      .ui_toast(paste0("Restoring the host view failed: ", conditionMessage(e)), "warning"))
  })

  invisible(owner)
}

# Which history operation runs a restore callback, from the owner's phase
# (shinychat passes the callback only the values; pinned by the contract
# test): "resubmit" (Edit / Retry: the owner set the parent's context and
# admits the replacement next), "navigate" (branch switch) or "open"
# (opening a conversation, page load).
.history_operation <- function(owner) {
  phases <- tryCatch(owner$.__enclos_env__$private$phases, error = function(e) NULL)
  if (!is.null(phases$staging)) return("resubmit")
  if (isTRUE(phases$replaying)) return("navigate")
  "open"
}

# A history node was restored: the owner has already set the Chat's turns
# (and its recorded system prompt). codeagent follows with its own state:
# - its current system prompt (`prompt`) and the canvas section of it;
# - per-conversation state (iteration, compaction, resources, budget) is
#   reset when another conversation is opened, kept on Edit / Retry /
#   branch switch within the same one;
# - the session id: the session log is append-only, so a branch switch is
#   recorded there as a rewind and the earlier branch stays in the file;
# - a record from codeagent's earlier history (no `codeagent_history`)
#   holds a presentation copy as the model context: on open the model
#   continues from the session log instead; on Edit / Retry / branch switch
#   the owner's turns (the parent's context) are kept;
# - the canvas saved with the node.
.history_restore_values <- function(values, chat, settings, state, cwd,
                                    operation = "open", other_conversation = TRUE,
                                    prompt = NULL) {
  .clear_interactions(state)
  if (identical(operation, "open") && isTRUE(other_conversation))
    .reset_session_state(state)
  if (is.character(prompt) && length(prompt) == 1L)
    tryCatch(chat$set_system_prompt(prompt), error = function(e) NULL)
  tryCatch(.sync_delegation_prompt(chat, settings, cwd), error = function(e) NULL)
  tryCatch(.sync_genui_prompt(chat, settings), error = function(e) NULL)
  sid <- values$codeagent_session_id
  if (!is.character(sid) || length(sid) != 1L || is.null(.validate_uuid(sid)))
    sid <- .generate_uuid_v4()
  shiny::isolate(state$session_id <- sid)
  legacy <- is.null(values$codeagent_history)
  if (legacy && identical(operation, "open")) {
    tryCatch(restore_session_into_chat(chat, session_id = sid, cwd = cwd),
             error = function(e) NULL)
  } else {
    .session_sync_context(chat, cwd, sid, "rewind")
  }
  adapter <- settings$genui
  if (inherits(adapter, "GenUIAdapter")) {
    if (!legacy) {
      res <- tryCatch(adapter$restore(values$codeagent_genui,
                                      present_ids = .chat_request_ids(chat)),
                      error = function(e) list(ok = FALSE, message = paste0(
                        "The canvas could not be safely restored: ", .genui_message(e))))
      if (is.list(res) && isFALSE(res$ok)) .ui_toast(res$message, "warning")
    } else {
      tryCatch(.genui_restore_ui(settings, chat, sid, cwd), error = function(e) NULL)
    }
  }
  invisible(sid)
}

.as_host_greeting <- function(greeting) {
  if (inherits(greeting, "shinychat_greeting")) greeting
  else shinychat::chat_greeting(greeting, persistent = TRUE)
}

.history_local_user <- function() {
  u <- tryCatch(unname(Sys.info()[["user"]]), error = function(e) NULL)
  if (is.character(u) && length(u) == 1L && nzchar(u)) u else "local"
}

#' shinychat history stored with codeagent's project data
#'
#' A [shinychat::history_options()] for personal use: conversations (with
#' their Edit / Retry branches) are kept in a [shinychat::FileConversationStore]
#' under codeagent's project directory (`<codeagent home>/projects/<project>/
#' history/`), one partition per user. Opening a conversation continues the
#' model from the context the history recorded; codeagent's session log
#' ([save_session()]) is still written for each conversation. Like the
#' session log, the store holds the model's context (raw replies, thinking,
#' injected `<system-reminder>` context, the system prompt). Typed messages
#' and titles are stored as the Data Shield input gate let them through: a
#' message it blocked (subject identifiers) is stored as a placeholder, other
#' protected values as the redacted text the model got. A schema-1
#' conversation keeps its files in `v1_backup/` before shinychat upgrades it
#' (see [codeagent_history_restore_v1()]).
#'
#' `codeagent_app(ui_layout = "dsh")` uses it. A deployed host app passes its
#' own `shinychat::history_options()` to `codeagent_server(history = )`.
#'
#' @param cwd Project directory; selects the store directory.
#' @param user Partition key. A string, or `function(session)` returning one.
#'   The default uses the authenticated `session$user`, else the account name
#'   running the app.
#' @param max_store_mb Size limit per user and project. `NULL` (default): no
#'   limit. A number lets shinychat delete that user's oldest conversations once
#'   the limit is exceeded.
#' @param stale_after Seconds after which a conversation whose last reply is
#'   still unfinished (its R process died mid-reply) opens with that reply as
#'   failed ("The reply was interrupted.", Retry) instead of read-only. `NULL`
#'   (default): `getOption("codeagent.history_stale_after", 600)`, which also
#'   applies to a `shinychat::history_options()` given to
#'   [codeagent_server()]. A reply unfinished for less than this may still be
#'   running in another process and stays read-only (New chat).
#' @param ... Further arguments to [shinychat::history_options()] (e.g.
#'   `restore_mode`, `title`). `title` defaults to `NULL` here: the first user
#'   message, no extra model call.
#' @return A shinychat history configuration.
#' @export
codeagent_history_options <- function(cwd = getwd(), user = NULL,
                                      max_store_mb = NULL, stale_after = NULL, ...) {
  if (!is.null(stale_after) &&
      !(is.numeric(stale_after) && length(stale_after) == 1L && !is.na(stale_after) &&
        stale_after >= 0))
    stop("`stale_after` must be NULL or a non-negative number of seconds.", call. = FALSE)
  if (!is.null(max_store_mb) &&
      !(is.numeric(max_store_mb) && length(max_store_mb) == 1L &&
        !is.na(max_store_mb) && max_store_mb > 0))
    stop("`max_store_mb` must be NULL or a positive number.", call. = FALSE)
  scope <- if (is.function(user)) user
    else if (is.character(user) && length(user) == 1L) function(session) user
    else function(session) {
      u <- tryCatch(session$user, error = function(e) NULL)
      if (is.character(u) && length(u) == 1L && nzchar(u)) u
      else .history_local_user()
    }
  args <- list(...)
  if (!"title" %in% names(args)) args["title"] <- list(NULL)
  opts <- do.call(shinychat::history_options, c(list(
    scope = scope,
    store = codeagent_history_store(shinychat::FileConversationStore$new(
      dir = file.path(.get_project_session_dir(cwd), "history")), stale_after = stale_after),
    max_store_mb = max_store_mb), args))
  opts$codeagent_stale_after <- stale_after
  opts
}
