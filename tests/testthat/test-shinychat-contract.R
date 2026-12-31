# Contract with the installed shinychat history internals.
#
# codeagent keeps its own chat loop and attaches shinychat's exchange-tree
# history the way chat_server() does (R/history_shinychat.R), through
# internals that are not exported. These tests pin every one of them --
# existence, formals, the response hooks, the owner's methods and the
# behaviour codeagent relies on -- so a shinychat update that changes them
# fails here, before a user's history is affected. Run first when bumping the
# shinychat SHA.

# The contract holds for one shinychat build: the SHA pinned in DESCRIPTION
# (Remotes). Any other installed build fails every test here (it does not
# skip): the internals below are not a public API and may differ.
pinned_shinychat_sha <- function() {
  rem <- utils::packageDescription("codeagent")$Remotes %||% ""
  m <- regmatches(rem, regexpr("posit-dev/shinychat/pkg-r@[0-9a-f]{40}", rem))
  if (length(m)) sub("^.*@", "", m) else NA_character_
}

require_pinned_shinychat <- function() {
  pinned <- pinned_shinychat_sha()
  installed <- utils::packageDescription("shinychat")$RemoteSha %||% NA_character_
  if (!identical(installed, pinned)) {
    fail(sprintf("installed shinychat %s (RemoteSha %s) is not the pinned build %s",
                 utils::packageVersion("shinychat"), installed, pinned))
    skip("not the pinned shinychat")
  }
  invisible(TRUE)
}

test_that("the installed shinychat is the build pinned in DESCRIPTION", {
  expect_match(pinned_shinychat_sha(), "^[0-9a-f]{40}$")
  require_pinned_shinychat()
  succeed()
})

sc <- function(name) utils::getFromNamespace(name, "shinychat")

test_that("the internals codeagent calls exist with the formals it uses", {
  require_pinned_shinychat()
  expect_identical(names(formals(sc("enable_history"))),
                   c("id", "client", "options", "session", "settled_hook",
                     "response_hooks"))
  expect_identical(names(formals(sc("resolve_history_owner"))), c("session", "id"))
  expect_identical(names(formals(sc("chat_append_stream"))),
                   c("id", "stream", "role", "icon", "session", "ownership"))
  expect_true(is.function(sc("as_generator")))
  expect_true(inherits(sc("as_generator")("x"), "coro_generator_instance"))
})

test_that("history_options() keeps the fields codeagent reads and sets", {
  require_pinned_shinychat()
  opts <- shinychat::history_options(title = NULL)
  expect_s3_class(opts, "chat_history_config")
  expect_true(all(c("restore_mode", "store", "scope", "title", "max_store_mb")
                  %in% names(opts)))
  expect_true("dir" %in% names(formals(shinychat::FileConversationStore$public_methods$initialize)))
  expect_error(shinychat::chat_enable_history(), class = "defunctError")
})

test_that("the owner takes the response hooks codeagent passes", {
  require_pinned_shinychat()
  init <- sc("HistoryOwnerV2")$public_methods$initialize
  expect_true(all(c("settled_hook", "response_hooks") %in% names(formals(init))))
  body_src <- paste(deparse(body(init)), collapse = "\n")
  for (hook in c("response_hooks$start", "response_hooks$busy", "response_hooks$commit"))
    expect_match(body_src, hook, fixed = TRUE)
  expect_identical(names(formals(sc("send_chat_action"))),
                   c("id", "action", "html_deps", "session"))
})

test_that("a bound receipt has the fields codeagent uses; values are captured", {
  require_pinned_shinychat()
  client <- ellmer::chat_anthropic(model = "claude-sonnet-4-6")
  saved <- 0L
  shiny::testServer(function(input, output, session) {
    sc("enable_history")("chat", client,
      options = shinychat::history_options(restore_mode = "none", scope = "u", store = "memory",
                                           title = NULL),
      session = session,
      response_hooks = list(start = function(x) NULL, busy = function() FALSE,
                            commit = function(x) NULL))
  }, {
    session$flushReact()
    owner <- sc("resolve_history_owner")(session, "chat")
    expect_s3_class(owner, "HistoryOwnerV2")
    owner$add_save_callback(function(values) { saved <<- saved + 1L; values$k <- 1L; values })
    val <- owner$admit_wire_input(list(text = "hi", client_message_id = "m1"),
                                  function(a) list("hi"))
    expect_identical(val, list("hi"))
    expect_true(saved >= 1L)                       # captured at admission
    receipt <- owner$bind_stream(client, source = "input")
    expect_true(all(c("current", "drained", "partial", "set_open", "streamed", "exchange_id", "owner",
                      "client")
                    %in% names(receipt)))
    expect_true(receipt$current())
    expect_null(owner$bind_stream(client, source = "input"))    # one stream per exchange
    owner$cancel_stream()
    expect_false(receipt$current())
    receipt$drained()
  })
})

test_that("the owner's phases tell codeagent which operation restores", {
  # .history_operation(): staging = Edit / Retry, replaying = branch switch,
  # restoring_values = open.
  require_pinned_shinychat()
  pm <- sc("HistoryOwnerV2")$public_methods
  priv <- sc("HistoryOwnerV2")$private_methods
  src <- function(f) paste(deparse(f), collapse = "\n")
  expect_match(src(priv$stage_resubmit), "private$phases$staging <- list(node_id = staged)", fixed = TRUE)
  expect_match(src(priv$stage_resubmit), "private$run_restore_callbacks(values)", fixed = TRUE)
  expect_match(src(pm$navigate), "private$phases$replaying <- TRUE", fixed = TRUE)
  expect_match(src(pm$restore), "private$phases$restoring_values <- operation", fixed = TRUE)
})

test_that("restoring writes the recorded system prompt back (codeagent re-applies its own)", {
  require_pinned_shinychat()
  priv <- sc("HistoryOwnerV2")$private_methods
  expect_match(paste(deparse(priv$apply_model), collapse = "\n"),
               "private$client$set_system_prompt", fixed = TRUE)
  expect_match(paste(deparse(sc("HistoryOwnerV2")$public_methods$restore), collapse = "\n"),
               "private$client$set_system_prompt", fixed = TRUE)
})

test_that("values are captured again when an exchange settles", {
  require_pinned_shinychat()
  priv <- sc("HistoryOwnerV2")$private_methods
  expect_match(paste(deparse(priv$settle_response), collapse = "\n"),
               "private$capture_values(record, node_id)", fixed = TRUE)
})

test_that("the history owner has the methods codeagent calls", {
  require_pinned_shinychat()
  owner <- sc("HistoryOwnerV2")
  methods <- names(owner$public_methods)
  expect_true(all(c("bind_stream", "cancel_stream", "add_save_callback",
                    "add_restore_callback", "admit_wire_input", "replace_client")
                  %in% methods))
  expect_identical(names(formals(owner$public_methods$bind_stream)), c("client", "source"))
  expect_identical(names(formals(owner$public_methods$admit_wire_input)),
                   c("payload", "decode", "source"))
  expect_identical(names(formals(owner$public_methods$add_save_callback)), "fn")
  expect_identical(names(formals(owner$public_methods$add_restore_callback)), "fn")
  expect_identical(names(formals(owner$public_methods$replace_client)), c("client", "sync"))
})

test_that("a stopped exchange is captured only when the last user turn is the typed text", {
  # Why codeagent removes its <system-reminder> from a stopped turn
  # (.history_unremind_stopped_turn()): shinychat compares the sent text with
  # the accepted input.
  require_pinned_shinychat()
  src <- paste(deparse(sc("HistoryOwnerV2")$private_methods$stopped_tail_matches),
               collapse = "\n")
  expect_match(src, "identical(sent, accepted)", fixed = TRUE)
})

# Not pinned here (it lives in a coro state machine): chat_append_stream()
# stops pulling a revoked stream at its next item, which is why codeagent's turn
# generator reads the model stream to its end after Stop without yielding.
# tests/e2e/verify-shinychat-history.R checks Stop -> next message -> Retry.

test_that("recorded turns: what shinychat's capture accepts, and what codeagent records", {
  # shinychat (#503) compares and validates recorded turns through
  # serializeJSON()/unserializeJSON(): its own classed display and plain tags
  # now survive; values with closures (bslib cards, tagFunction(), widgets)
  # still do not, and a POSIXlt overflows its external-pointer scan.
  # codeagent's normalizer records those as static HTML / POSIXct.
  require_pinned_shinychat()
  capture <- function(extra) {
    res <- ellmer::ContentToolResult("x", extra = extra,
                                     request = ellmer::ContentToolRequest("r", "T", list()))
    sc("hist_v2_turns_entry_for")(NULL, list(ellmer::contents_record(ellmer::Turn("user", list(res)))))
  }
  expect_no_error(capture(list(display = shinychat::tool_result_display(
    title = "t", html = htmltools::tags$b("x")))))
  hooks <- list(display = list(html = htmltools::tagFunction(function() htmltools::tags$i("y"))))
  expect_error(capture(hooks), "Could not preserve")
  res <- .record_safe_extra(ellmer::ContentToolResult("x", extra = c(hooks, list(
    when = as.POSIXlt("2026-01-01", tz = "UTC")))))
  expect_no_error(capture(res@extra))
  expect_s3_class(res@extra$when, "POSIXct")
  # a thrown tool error is recorded as its message
  thrown <- ellmer::ContentToolResult(error = simpleError("tool exploded"),
                                      request = ellmer::ContentToolRequest("r", "T", list()))
  client <- ellmer::chat_anthropic(model = "claude-sonnet-4-6")
  client$set_turns(list(ellmer::Turn("user", "go"), ellmer::Turn("user", list(thrown))))
  rec <- sc("get_turns_recorded")(client)
  expect_identical(rec[[2]]$props$contents[[1]]$props$error, "tool exploded")
})

test_that("save callbacks must return the values list (codeagent's does)", {
  require_pinned_shinychat()
  expect_warning(out <- sc("call_on_save")(function(values) NULL, list(a = 1)),
                 "returned NULL")
  expect_identical(out, list(a = 1))
  values <- sc("hist_v2_canonical_values")(list(codeagent_history = 2L,
    codeagent_session_id = "00000000-0000-4000-8000-000000000000",
    codeagent_genui = list(schema = "s", trace = list(list(id = "a")))))
  expect_identical(values$codeagent_history, 2L)
})

test_that("a failed exchange can be concluded without a throwing stream", {
  # .history_fail_exchange(): a stream that throws makes chat_append_stream()
  # also show shiny::showNotification() with the error; codeagent shows its
  # own message, closes the display and reports the failure as shinychat's
  # failure path does.
  require_pinned_shinychat()
  expect_match(paste(deparse(shinychat:::chat_append_stream), collapse = "\n"),
               "shiny::showNotification", fixed = TRUE)
  expect_match(paste(deparse(sc("settle_failed_ownership")), collapse = "\n"),
               "ownership$owner$on_response_error(error, ownership = ownership)", fixed = TRUE)
  expect_identical(names(formals(sc("HistoryOwnerV2")$public_methods$on_response_error)),
                   c("error", "ownership"))
  expect_type(sc("HIST_V2_ERROR_STREAM_TERMINAL"), "character")
  expect_type(sc("HIST_V2_ERROR_STREAM_START"), "character")
  expect_true(all(c("id", "msg", "operation", "chunk", "session") %in%
                    names(formals(shinychat::chat_append_message))))
})

test_that("settlement: what .history_settle_now() relies on", {
  # A concluded exchange stays a candidate until the next flush (an input's
  # settlement does not request one), and save_on_disconnect saves only a
  # valid leaf -- so codeagent settles at once through these pieces.
  require_pinned_shinychat()
  owner <- sc("HistoryOwnerV2")
  priv <- owner$private_methods
  src <- function(f) gsub("\\s+", " ", paste(deparse(f), collapse = " "))
  expect_identical(names(formals(priv$settle_response)), c("node_id", "record_id"))
  expect_identical(names(formals(priv$capture_values)), c("record", "node_id"))
  expect_identical(names(formals(priv$schedule_settlement)), c("node_id", "record_id", "request_flush"))
  expect_match(src(priv$conclude_position),
               "request_flush = identical(private$pending_input_source, \"slash\")", fixed = TRUE)
  expect_match(src(priv$save_live_model), "@checkpoint, \"valid\")", fixed = TRUE)
  expect_match(src(priv$settle_response), "private$still_attached()", fixed = TRUE)
  expect_true("partition" %in% names(owner$public_fields))
  expect_true("store" %in% names(owner$private_fields))
  expect_true(is.function(shinychat::ConversationStore$public_methods$put))
  expect_identical(names(formals(sc("hist_v2_has_children"))), c("record", "node_id"))
  expect_identical(names(formals(sc("hist_v2_detach_record"))), "record")
})

test_that("conclusion: what .history_conclude_closed() relies on", {
  # A receipt is not current once the session closed, and the conclusion
  # returns before writing for a non-current receipt; codeagent concludes a
  # closed page's exchange through a stand-in receipt.
  require_pinned_shinychat()
  priv <- sc("HistoryOwnerV2")$private_methods
  src <- function(f) gsub("\\s+", " ", paste(deparse(f), collapse = " "))
  expect_identical(names(formals(priv$conclude_exchange)),
                   c("node_id", "status", "error", "client", "ownership", "turns", "turns_entry"))
  expect_match(src(priv$conclude_position), "if (!is.null(ownership) && !ownership$current()) {", fixed = TRUE)
  expect_match(src(priv$conclude_position), "on.exit(ownership$finish())", fixed = TRUE)
  expect_match(src(priv$captured_display), "ownership$partial()", fixed = TRUE)
  expect_match(src(priv$still_attached), "private$session$isClosed()", fixed = TRUE)
  expect_match(src(sc("HistoryOwnerV2")$public_methods$bind_stream),
               "private$still_attached()", fixed = TRUE)
  expect_match(src(sc("HistoryOwnerV2")$public_methods$bind_stream),
               "node_id <- private$phases$responding", fixed = TRUE)
})

test_that("an interrupted conversation (dead process) opens read-only", {
  # What a conversation looks like after the R process died mid-turn: its
  # last exchange is pending or a candidate, so the opened record is an
  # isolated, display-only view (codeagent relies on this, see
  # tests/e2e/verify-shinychat-history.R).
  require_pinned_shinychat()
  src <- function(f) gsub("\\s+", " ", paste(deparse(f), collapse = " "))
  expect_match(src(sc("hist_v2_record_requires_isolation")),
               "!hist_v2_node_is_restorable(record@nodes[[leaf]])", fixed = TRUE)
  expect_match(src(sc("HistoryOwnerV2")$public_methods$restore),
               "isolated <- hist_v2_record_requires_isolation(record)", fixed = TRUE)
})

test_that("shinychat reports its own failed history writes to the page", {
  # Why codeagent adds a notification only where shinychat does not: a failed
  # settle is retried by the queued settlement, which notifies; notify_error()
  # shows a fixed text and logs the cause.
  require_pinned_shinychat()
  src <- function(f) gsub("\\s+", " ", paste(deparse(f), collapse = " "))
  expect_match(src(sc("notify_error")), "shiny::showNotification(prefix, type = \"error\", duration = NULL)", fixed = TRUE)
  expect_match(src(sc("HistoryOwnerV2")$private_methods$schedule_settlement),
               "notify_error(\"Could not settle conversation\", e)", fixed = TRUE)
})

test_that("stale-tail repair: the store and record shape it relies on", {
  # .HistoryRepairStore wraps the resolved store; .history_repair_record()
  # edits the stored list. Pinned: the store resolution, the methods the
  # owner calls on a store, the record fields read and written, and that an
  # error + invalid leaf restores selected with Retry.
  require_pinned_shinychat()
  src <- function(f) gsub("\\s+", " ", paste(deparse(f), collapse = " "))
  expect_identical(names(formals(sc("resolve_store"))), "store")
  expect_s3_class(sc("resolve_store")("memory"), "ConversationStore")
  owner_src <- paste(vapply(c(sc("HistoryOwnerV2")$public_methods, sc("HistoryOwnerV2")$private_methods),
                            function(f) if (is.function(f)) src(f) else "", ""), collapse = " ")
  used <- unique(regmatches(owner_src, gregexpr("private\\$store\\$[a-z_]+", owner_src))[[1]])
  expect_true(all(sub("private\\$store\\$", "", used) %in% c("list", "get", "put", "delete")))
  priv <- sc("HistoryOwnerV2")$private_methods
  expect_match(src(priv$retry_target), "node@status %in% c(\"error\", \"cancelled\") && !is.null(node@input)", fixed = TRUE)
  expect_match(src(sc("hist_v2_node_restorable_invalid_terminal")),
               "node@status %in% c(\"ok\", \"error\")", fixed = TRUE)
  # a stored record has the fields the repair reads and writes
  client <- ellmer::chat_anthropic(model = "claude-sonnet-4-6")
  store <- sc("resolve_store")("memory")
  shiny::testServer(function(input, output, session) {
    sc("enable_history")("chat", client,
      options = shinychat::history_options(restore_mode = "none", scope = "u", store = store, title = NULL),
      session = session, response_hooks = list(start = function(x) NULL, busy = function() FALSE,
                                               commit = function(x) NULL))
  }, {
    session$flushReact()
    owner <- sc("resolve_history_owner")(session, "chat")
    owner$admit_wire_input(list(text = "hi", client_message_id = "m1"), function(a) list("hi"))
    raw <- store$get(owner$partition, owner$record@id)
    expect_identical(as.integer(raw$schema_version), 2L)
    expect_true(all(c("id", "updated_at", "active_leaf", "nodes", "response_count") %in% names(raw)))
    leaf <- raw$nodes[[raw$active_leaf]]
    expect_identical(leaf$status, "pending")
    expect_true(all(c("status", "checkpoint", "input", "parent_id") %in% names(leaf)))
    expect_false(is.na(.history_parse_time(raw$updated_at)))
    # the repaired list parses back into a record that restores without isolation
    raw$nodes[[raw$active_leaf]]$status <- "error"
    raw$nodes[[raw$active_leaf]]$error <- list(message = "The reply was interrupted.")
    raw$nodes[[raw$active_leaf]]$checkpoint <- "invalid"
    rec <- sc("hist_v2_record_from_list")(raw)
    expect_false(sc("hist_v2_record_requires_isolation")(rec))
  })
})

test_that("a host title function is called as title_fn(recorded_turns)", {
  # Why codeagent wraps a host title function with .history_title_fn(): it is
  # handed the recorded (contents_record()) turns of the first exchange, the
  # ones that carry codeagent's injected <system-reminder> blocks.
  require_pinned_shinychat()
  src <- paste(deparse(sc("HistoryOwnerV2")$private_methods$retitle), collapse = "\n")
  expect_match(src, "turns <- hist_v2_resolve_turns(record)", fixed = TRUE)
  expect_match(src, "generate_title(if (is.function(option))", fixed = TRUE)
  expect_match(src, "option, private$client, turns)", fixed = TRUE)
  seen <- NULL
  rec <- list(ellmer::contents_record(ellmer::Turn("user", "q")))
  p <- sc("generate_title")(function(turns) { seen <<- turns; "T" }, NULL, rec)
  out <- NULL
  promises::then(p, function(x) out <<- x)
  for (i in 1:20) { later::run_now(0.01); if (!is.null(out)) break }
  expect_identical(seen, rec)
  expect_identical(out, "T")
})

test_that("what the unfinished-reply hint relies on", {
  # .history_followup_denied() mirrors shinychat's refusal of a typed
  # follow-up; .history_watch_hint() re-checks on conversation_id(), which
  # every navigation update invalidates.
  require_pinned_shinychat()
  src <- function(f) paste(deparse(f), collapse = "\n")
  o <- sc("HistoryOwnerV2")
  expect_match(src(sc("hist_v2_node_denies_typed_followup")),
               '!is.null(node@input) && identical(node@checkpoint, "invalid")', fixed = TRUE)
  ca <- src(o$private_methods$continuation_allowed)
  expect_match(ca, "private$isolated || !is.null(private$restriction)", fixed = TRUE)
  expect_match(ca, 'identical(leaf@checkpoint, "valid")', fixed = TRUE)
  expect_match(src(o$public_methods$on_user_input),
               "if (!private$continuation_allowed())", fixed = TRUE)
  expect_match(src(o$public_methods$conversation_id), "private$metadata_revision()", fixed = TRUE)
  expect_match(src(o$private_methods$send_navigation_update), "invalidate_metadata()", fixed = TRUE)
  for (m in c("reset_chat", "settle_response", "conclude_position", "stage_resubmit",
              "restore", "navigate")) {
    f <- o$private_methods[[m]] %||% o$public_methods[[m]]
    expect_match(src(f), "private$send_navigation_update(", fixed = TRUE, info = m)
  }
})

test_that("history safety: the FileConversationStore internals the v1 backup relies on", {
  # .history_conversation_dir() / .history_backup_v1() / .history_get_noting_lost()
  require_pinned_shinychat()
  src <- function(f) gsub("\\s+", " ", paste(deparse(f), collapse = " "))
  fcs <- shinychat::FileConversationStore
  expect_true(is.function(fcs$private_methods$partition_dir))
  expect_identical(names(formals(sc("safe_conv_path"))), c("scope_dir", "conv_id"))
  put <- src(fcs$public_methods$put)
  # the rewrite this backs up: a v1 record overwritten by a v2 one deletes these
  expect_match(put, "existing_version == 1L && schema_version == 2L", fixed = TRUE)
  expect_match(put, 'c("turns.jsonl", "ui.jsonl")', fixed = TRUE)
  expect_match(src(sc("history_warn_malformed_jsonl")), "Skipping malformed JSONL line", fixed = TRUE)
  # a record's typed message: nodes[[id]]$input$segments[[k]]$content
  expect_match(src(sc("hist_v2_node_to_list")), "input = ", fixed = TRUE)
})

test_that("shinychat internals are reached only through the adapter", {
  # R/shinychat_adapter.R is the one file that may name a shinychat internal,
  # call a history owner's or a receipt's methods, or read private fields.
  dir <- test_path("..", "..", "R")
  skip_if_not(dir.exists(dir), "source tree only (skipped in R CMD check)")
  files <- setdiff(list.files(dir, "\\.R$", full.names = TRUE),
                   file.path(dir, "shinychat_adapter.R"))
  for (f in files) {
    src <- readLines(f, warn = FALSE)
    src <- src[!grepl("^\\s*#", src)]
    expect_false(any(grepl("shinychat:::|getFromNamespace\\([^)]*\"shinychat\"", src)),
                 info = basename(f))
    expect_false(any(grepl(".shinychat_internal(", src, fixed = TRUE)), info = basename(f))
    expect_false(any(grepl("\\b(owner|ownership|receipt)\\$[A-Za-z_]+", src, perl = TRUE)),
                 info = basename(f))
  }
})
