# The shinychat adapter: the one place codeagent touches shinychat internals.
#
# codeagent runs its own chat loop instead of shinychat::chat_server() but
# drives shinychat's exchange-tree history the way chat_server() does. Every
# internal it needs -- an unexported function, a method or field of the
# history owner (HistoryOwnerV2), a field of a stream receipt, a private
# field of the owner or of a FileConversationStore -- is reached through a
# function below, and nowhere else (R/history_shinychat.R holds codeagent's
# history logic on top of these; R/server_chat.R and R/server_slash.R call
# only these and that logic). references/shinychat-internals.md lists them
# grouped like this file; tests/testthat/test-shinychat-contract.R pins each
# one against the shinychat build in DESCRIPTION.

# An unexported shinychat object, looked up at call time.
.shinychat_internal <- function(name) utils::getFromNamespace(name, "shinychat")

# ---- attach ---------------------------------------------------------------

# Attach a history owner to chat `id` without chat_server(). `settled_hook`
# runs on the owner's first decision (restored or not) and on every New chat;
# `response_hooks` lets Edit/Retry start a codeagent turn (`start`) and lets
# the owner see codeagent's busy state (`busy`).
.sc_enable <- function(id, chat, options, session, settled_hook, response_hooks) {
  .shinychat_internal("enable_history")(
    id, chat, options = options, session = session,
    settled_hook = settled_hook, response_hooks = response_hooks)
}

# The history owner of chat `id` in this session, or NULL (no history).
.sc_owner <- function(session, id = "chat") {
  if (is.null(session)) return(NULL)
  owner <- tryCatch(.shinychat_internal("resolve_history_owner")(session, id),
                    error = function(e) NULL)
  if (inherits(owner, "HistoryOwnerV2")) owner else NULL
}

# Tell a chat_ui(history = TRUE) that no owner will drive it, as
# chat_server(history = FALSE) does, so its send box is not locked forever.
.sc_release_composer <- function(session, id = "chat") {
  tryCatch(.shinychat_internal("send_chat_action")(
    id, list(type = "history_update", enabled = FALSE,
             conversations = list(), active_id = NULL),
    session = session), error = function(e) NULL)
  invisible(NULL)
}

# ---- store ----------------------------------------------------------------

# The ConversationStore history_options(store =) resolves to.
.sc_resolve_store <- function(store) .shinychat_internal("resolve_store")(store)

# Directory of conversation `id` in a FileConversationStore (NULL for another
# kind of store), from the store's own path functions.
.sc_conversation_dir <- function(store, partition, id) {
  if (!inherits(store, "FileConversationStore")) return(NULL)
  tryCatch(.shinychat_internal("safe_conv_path")(
    store$.__enclos_env__$private$partition_dir(partition), id),
    error = function(e) NULL)
}

# ---- owner state and callbacks -------------------------------------------

.sc_private <- function(owner) tryCatch(owner$.__enclos_env__$private, error = function(e) NULL)

# The owner's working record (an S7 HistV2Record) or NULL.
.sc_record <- function(owner) tryCatch(owner$record, error = function(e) NULL)

# The active conversation's id (reactive: invalidated by every navigation
# update -- open, New chat, an exchange concluded, Retry, Edit, branch switch).
.sc_conversation_id <- function(owner) owner$conversation_id()

.sc_on_save <- function(owner, fn) owner$add_save_callback(fn)
.sc_on_restore <- function(owner, fn) owner$add_restore_callback(fn)

# The owner's phases (`staging`, `replaying`, `restoring_values`,
# `responding`, ...): a restore callback gets only the values.
.sc_phases <- function(owner) tryCatch(.sc_private(owner)$phases, error = function(e) NULL)

# TRUE when the active conversation is a read-only view (isolated, or under
# a restriction such as app_restore_failed).
.sc_view_restricted <- function(owner) {
  priv <- .sc_private(owner)
  isTRUE(priv$isolated) || !is.null(priv$restriction)
}

# ---- one turn: bind, stream, end ------------------------------------------

# Bind the exchange the owner admitted to the stream that will answer it: a
# receipt, or NULL (nothing to answer).
.sc_bind <- function(owner, chat, source = "input")
  tryCatch(owner$bind_stream(chat, source = source), error = function(e) NULL)

# Admit an echoed slash command (typeahead) as an exchange, as chat_server()
# does in its own observer: the admitted input, or NULL.
.sc_admit_slash <- function(owner, data, value) {
  tryCatch(owner$admit_wire_input(data, function(attachments) value, source = "slash"),
           error = function(e) NULL)
}

# Stop: settle the running exchange as cancelled (Retry offered).
.sc_cancel <- function(owner) {
  if (!is.null(owner)) tryCatch(owner$cancel_stream(), error = function(e) NULL)
  invisible(NULL)
}

# Receipt fields.
.sc_receipt_current <- function(receipt)
  isTRUE(tryCatch(receipt$current(), error = function(e) FALSE))
.sc_receipt_drain <- function(receipt) {
  tryCatch(receipt$drained(), error = function(e) NULL)
  invisible(NULL)
}
.sc_receipt_owner <- function(receipt) tryCatch(receipt$owner, error = function(e) NULL)
.sc_receipt_exchange <- function(receipt) tryCatch(receipt$exchange_id, error = function(e) NULL)
.sc_receipt_record_id <- function(receipt)
  tryCatch(receipt$owner$record@id, error = function(e) NULL)

# Stream `x` (a string, a generator, ...) as the reply of the receipt's
# exchange: the stream promise.
.sc_stream <- function(session, x, receipt, id = "chat") {
  gen <- .shinychat_internal("as_generator")(x)
  .shinychat_internal("chat_append_stream")(
    id, gen, role = "assistant", icon = NULL, session = session, ownership = receipt)
}

# End the receipt's exchange as failed (Retry offered) without throwing from
# the stream (which would also notify with the raw error): close the display,
# then report the failure to the owner as shinychat's own failure path does.
# Errors propagate to the caller.
.sc_fail <- function(session, receipt, id = "chat") {
  code <- .shinychat_internal(if (isTRUE(receipt$streamed()))
    "HIST_V2_ERROR_STREAM_TERMINAL" else "HIST_V2_ERROR_STREAM_START")
  shinychat::chat_append_message(id, list(role = "assistant", content = ""),
                                 chunk = "end", operation = "append", session = session)
  receipt$set_open(FALSE)
  receipt$owner$on_response_error(code, ownership = receipt)
  invisible(TRUE)
}

# ---- settle and conclude ------------------------------------------------

# The exchange the owner is responding to (its private phase), or NULL.
.sc_responding <- function(owner) .sc_phases(owner)$responding

# Conclude exchange `node_id` with the owner's own conclusion, through a
# stand-in for a receipt that is no longer current (the page closed): same
# reply, same client. Clears the responding phase afterwards, whatever
# happened. Errors propagate (after the phase is cleared).
.sc_conclude <- function(owner, receipt, node_id, status = "ok") {
  priv <- .sc_private(owner)
  on.exit(priv$phases$responding <- NULL, add = TRUE)
  stand_in <- list(client = receipt$client, partial = receipt$partial,
                   current = function() TRUE, finish = function() invisible())
  error <- if (identical(status, "ok")) NULL else
    .shinychat_internal("HIST_V2_ERROR_STREAM_TERMINAL")
  shiny::isolate(priv$conclude_exchange(node_id, status, error, receipt$client, stand_in))
  invisible(TRUE)
}

# The owner's settlement of a concluded exchange on an open page: values,
# valid checkpoint, metadata, title.
.sc_settle <- function(session, owner, node_id, record_id) {
  priv <- .sc_private(owner)
  shiny::withReactiveDomain(session, shiny::isolate(priv$settle_response(node_id, record_id)))
  invisible(TRUE)
}

# The record part of that settlement when the page already closed (the owner
# settles only an open session): capture the values, mark the checkpoint
# valid, write the record to the store. FALSE when the exchange has children.
.sc_settle_closed <- function(owner, record, node_id) {
  if (isTRUE(.shinychat_internal("hist_v2_has_children")(record, node_id))) return(invisible(FALSE))
  priv <- .sc_private(owner)
  captured <- shiny::isolate(priv$capture_values(record, node_id))
  captured@nodes[[node_id]]@checkpoint <- "valid"
  captured@response_count <- captured@response_count + 1L
  snapshot <- .shinychat_internal("hist_v2_detach_record")(captured)   # validates it too
  priv$store$put(owner$partition, snapshot)
  owner$record <- captured
  invisible(TRUE)
}
