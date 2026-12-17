# Helpers of codeagent's shinychat history wiring (R/history_shinychat.R) and
# of the turn's one display stream (R/server_chat.R). The wiring itself is
# exercised in test-embed.R; shinychat internals in test-shinychat-contract.R.

test_that("without a history owner nothing is bound", {
  session <- shiny::MockShinySession$new()
  expect_null(.history_owner(session))
  expect_null(.history_owner(NULL))
  expect_null(.history_bind(session, chat = NULL))
})

test_that("a receipt that is no longer current is drained, not streamed", {
  drained <- FALSE
  receipt <- list(current = function() FALSE, drained = function(final = FALSE) drained <<- TRUE)
  p <- .show_turn(shiny::MockShinySession$new(), "text", receipt)
  expect_true(promises::is.promise(p))
  expect_true(drained)
})

test_that(".settle_as() resolves either way", {
  got <- NULL
  promises::then(.settle_as(promises::promise_reject(simpleError("x")), "blocked"),
                 function(v) got <<- v)
  for (i in 1:10) later::run_now(0.01)
  expect_identical(got, "blocked")
})

test_that("the turn's tail: gated text when buffered, only the finish note when live", {
  fin <- list(text = "gated reply", finish = list(note = "[stopped: length]"))
  expect_identical(.turn_tail_text(fin, TRUE), "gated reply")
  expect_identical(.turn_tail_text(fin, FALSE), "\n\n[stopped: length]")
  expect_null(.turn_tail_text(list(text = "", finish = list()), TRUE))
  expect_null(.turn_tail_text(list(text = "x", finish = list()), FALSE))
})

test_that("a failed request withholds the raw error in buffered mode", {
  e <- simpleError("boom SECRET-0001")
  expect_false(grepl("SECRET-0001", .request_failed_text(e, TRUE), fixed = TRUE))
  expect_match(.request_failed_text(e, TRUE), "Request failed", fixed = TRUE)
  expect_match(.request_failed_text(e, FALSE), "SECRET-0001", fixed = TRUE)
  cond <- .history_request_failed()
  expect_s3_class(cond, "error")
  expect_identical(conditionMessage(cond), "The model request failed.")
})

test_that("buffered display shows only gated tool cards", {
  txt <- ellmer::ContentText("model text")
  expect_null(.turn_display_chunk(txt, TRUE, list(), NULL))
  expect_identical(.turn_display_chunk(txt, FALSE, list(), NULL), txt)
  req <- ellmer::ContentToolRequest(id = "a", name = "Read", arguments = list())
  expect_s3_class(.turn_display_chunk(req, TRUE, list(), NULL), "ellmer::ContentToolRequest")
})

test_that("the host's suggestions come back as UI for the turn's stream", {
  chat <- ellmer::chat_anthropic(model = "claude-sonnet-4-6")
  ui <- .host_turn_end_ui(function(info) c(Next = "go on"), chat, 0L, "q", "a")
  expect_match(as.character(ui), "go on", fixed = TRUE)
  expect_null(suppressMessages(.host_turn_end_ui(function(info) stop("x"), chat, 0L, "q", "a")))
})

test_that("a turn closes with the reply, the request-failed message, or nothing after Stop", {
  ok <- function() list(text = "reply", finish = list(note = NULL))
  boom <- function() stop("finalizer failed SECRET-0002")
  ui_fn <- function(info) c("next")
  chat <- ellmer::chat_anthropic(model = "claude-sonnet-4-6")
  r <- .turn_close(NULL, TRUE, FALSE, ok, TRUE, ui_fn, chat, 0L, "q")
  expect_identical(r$show[[1]], "reply"); expect_length(r$show, 2L)
  expect_true(r$suggested); expect_false(r$fail)
  # under history a stopped turn shows nothing and runs no host code
  r <- .turn_close(NULL, TRUE, TRUE, boom, TRUE, function(i) stop("no"), chat, 0L, "q")
  expect_length(r$show, 0L); expect_null(r$value); expect_false(r$fail)
  # a finalizer error becomes the fixed request-failed message, never a raw one
  r <- .turn_close(NULL, TRUE, FALSE, boom, TRUE, NULL, chat, 0L, "q")
  expect_true(r$fail)
  expect_false(grepl("SECRET-0002", r$show[[1]], fixed = TRUE))
  # without history a failure is shown but the exchange does not fail
  r <- .turn_close(simpleError("x"), FALSE, FALSE, ok, FALSE, NULL, chat, 0L, "q")
  expect_false(r$fail); expect_match(r$show[[1]], "Request failed", fixed = TRUE)
})

test_that("an input admitted while a reply runs is answered and recorded as failed", {
  failed <- NULL
  receipt <- list(streamed = function() TRUE, set_open = function(open) NULL,
                  owner = list(on_response_error = function(error, ownership) failed <<- error))
  g <- .history_busy_answer(shiny::MockShinySession$new(), receipt)
  first <- g()
  expect_match(first, "still running", fixed = TRUE)
  g()                                   # then the exchange fails, without throwing
  expect_false(is.null(failed))
})

test_that("a failed exchange is reported to the owner, not thrown", {
  calls <- list()
  receipt <- list(
    streamed = function() TRUE,
    set_open = function(open) calls$open <<- open,
    owner = list(on_response_error = function(error, ownership) calls$error <<- error))
  session <- shiny::MockShinySession$new()
  expect_true(.history_fail_exchange(session, receipt))
  expect_false(calls$open)
  expect_identical(calls$error, utils::getFromNamespace("HIST_V2_ERROR_STREAM_TERMINAL", "shinychat"))
  broken <- list(streamed = function() stop("x"))
  expect_warning(
    expect_error(.history_fail_exchange(session, broken), class = "codeagent_request_failed"),
    "could not record the failed exchange")
})

test_that("a failed history write: cause in the log; a fixed notice to an open page only", {
  shown <- list()
  page <- function(closed) list(isClosed = function() closed,
    sendNotification = function(type, message) shown[[length(shown) + 1L]] <<- message)
  cause <- simpleError("cannot open /srv/store/SUBJECT001.json")
  expect_warning(.history_log_failure("the canvas is saved without its state", "n_0002", cause,
                                      session = page(FALSE), notice = "Could not save the canvas"),
                 "n_0002.*SUBJECT001")
  expect_length(shown, 1L)
  expect_match(shown[[1]]$html, "Could not save the canvas", fixed = TRUE)
  expect_false(grepl("SUBJECT001", shown[[1]]$html, fixed = TRUE))   # never the cause
  expect_identical(shown[[1]]$type, "error")
  expect_null(shown[[1]]$duration)                                  # stays, like shinychat's
  # a closed page, or a failure shinychat reports itself: the log only
  expect_warning(.history_log_failure("x", NULL, cause, session = page(TRUE), notice = "N"), "x")
  expect_warning(.history_log_failure("y", NULL, cause, session = page(FALSE)), "y")
  expect_length(shown, 1L)
})

# --- stale tails left by a dead process -----------------------------------------

.stale_record <- function(status, checkpoint = "candidate", updated = "2026-12-16T10:00:00Z") {
  list(schema_version = 2L, id = "c_1", updated_at = updated, response_count = 1L,
       active_leaf = "n_0002",
       nodes = list(
         n_0000 = list(status = "pending", checkpoint = "valid", children = list("n_0001")),
         n_0001 = list(parent_id = "n_0000", status = "ok", checkpoint = "valid",
                       input = list(segments = list(list(content = "a")))),
         n_0002 = list(parent_id = "n_0001", status = status, checkpoint = checkpoint,
                       input = list(segments = list(list(content = "b"))))))
}
.at <- function(x) as.POSIXct(x, tz = "UTC")
none_live <- function(...) FALSE

test_that("a settled-but-unmarked last reply opens valid, whatever its age", {
  expect_message(r <- .history_repair_record(.stale_record("ok"), 600,
                                             now = .at("2026-12-16 10:00:01"), is_live = none_live),
                 "settled the last exchange")
  expect_identical(r$nodes$n_0002$checkpoint, "valid")
  expect_identical(r$nodes$n_0002$status, "ok")
  expect_identical(r$response_count, 2L)
})

test_that("a stale pending tail becomes a failed exchange; a fresh one is left alone", {
  rec <- .stale_record("pending")
  # exactly at the threshold: repaired
  expect_message(r <- .history_repair_record(rec, 600, now = .at("2026-12-16 10:10:00"),
                                             is_live = none_live), "interrupted")
  expect_identical(r$nodes$n_0002$status, "error")
  expect_identical(r$nodes$n_0002$checkpoint, "invalid")
  expect_identical(r$nodes$n_0002$error$message, "The reply was interrupted.")
  expect_identical(r$nodes$n_0001$checkpoint, "valid")          # Retry's parent
  # one second short: left to shinychat (read-only)
  expect_identical(.history_repair_record(rec, 600, now = .at("2026-12-16 10:09:59"),
                                          is_live = none_live), rec)
  # never one a live owner in this process answers
  expect_identical(.history_repair_record(rec, 0, now = .at("2026-12-17 10:00:00"),
                                          is_live = function(rid, nid) TRUE), rec)
})

test_that("a store record without the time of its last write is left read-only", {
  rec <- .stale_record("pending", updated = NULL)
  expect_message(r <- .history_repair_record(rec, 0, is_live = none_live), "no time of its last write")
  expect_identical(r, rec)
})

test_that("other records pass through untouched", {
  for (rec in list(.stale_record("ok", "valid"), .stale_record("error", "valid"),
                   list(schema_version = 1L, nodes = list()), NULL))
    expect_identical(.history_repair_record(rec, 0, is_live = none_live), rec)
})

test_that("the repairing store reads through the repair and delegates everything else", {
  inner <- shinychat::FileConversationStore$new(dir = withr::local_tempdir())
  part <- utils::getFromNamespace("conversation_partition", "shinychat")("chat", "u")
  rec <- .stale_record("pending", updated = "2000-01-01T00:00:00Z")
  rec$title <- "T"; rec$created_at <- "2000-01-01T00:00:00Z"
  store <- .HistoryRepairStore$new(inner, stale_after = 60)
  expect_s3_class(store, "ConversationStore")
  # the memory store too
  mem <- .HistoryRepairStore$new(utils::getFromNamespace("resolve_store", "shinychat")("memory"), 60)
  for (st in list(store, mem)) {
    st$inner$put(part, rec)
    expect_identical(st$inner$get(part, "c_1")$nodes$n_0002$status, "pending")   # stored as is
    expect_message(got <- st$get(part, "c_1"), "interrupted")
    expect_identical(got$nodes$n_0002$status, "error")
    expect_identical(st$inner$get(part, "c_1")$nodes$n_0002$status, "pending")   # read only
    expect_length(st$list(part), 1L)
    st$delete(part, "c_1")
    expect_length(st$list(part), 0L)
  }
})

test_that("the threshold: codeagent_history_options(), then the R option, then 10 minutes", {
  expect_identical(.history_stale_after(NULL), 600)
  withr::local_options(codeagent.history_stale_after = 5)
  expect_identical(.history_stale_after(shinychat::history_options()), 5)
  opts <- codeagent_history_options(withr::local_tempdir(), stale_after = 30)
  expect_identical(.history_stale_after(opts), 30)
  expect_error(codeagent_history_options(withr::local_tempdir(), stale_after = -1), "stale_after")
})

# --- the hint for a last reply that did not finish -------------------------------

test_that("the hint follows shinychat's refusal of a typed follow-up", {
  mk <- function(status, checkpoint, input = TRUE) {
    leaf <- list(status = status, checkpoint = checkpoint, input = if (input) "q")
    rec <- list(active_leaf = "n2", nodes = list(n2 = leaf))
    o <- new.env()
    o$record <- rec
    o$.__enclos_env__ <- new.env()
    o$.__enclos_env__$private <- list(isolated = FALSE, restriction = NULL)
    o
  }
  # .history_followup_denied() reads S7 slots; emulate them on plain lists
  local_mocked_bindings(.history_active_leaf = function(record)
    record$nodes[[record$active_leaf]])
  expect_true(.history_followup_denied(mk("error", "invalid")))
  expect_true(.history_followup_denied(mk("cancelled", "invalid")))
  expect_false(.history_followup_denied(mk("error", "valid")))      # follow-ups allowed
  expect_false(.history_followup_denied(mk("pending", "invalid")))  # a reply is running
  expect_false(.history_followup_denied(mk("ok", "valid")))
  expect_false(.history_followup_denied(mk("error", "invalid", input = FALSE)))
  iso <- mk("error", "invalid"); iso$.__enclos_env__$private$isolated <- TRUE
  expect_false(.history_followup_denied(iso))                       # shinychat's own notice
  expect_false(.history_followup_denied(NULL))
})

test_that("the hint is sent on a change of the active conversation only", {
  sent <- list()
  fake_session <- list(sendCustomMessage = function(type, msg)
    sent[[length(sent) + 1L]] <<- list(type, msg))
  denied <- FALSE
  local_mocked_bindings(.history_followup_denied = function(owner) denied)
  rev <- shiny::reactiveVal(0L)
  owner <- list(conversation_id = function() rev())
  shiny::testServer(function(input, output, session) {
    .history_watch_hint(fake_session, owner)
  }, {
    session$flushReact()
    expect_identical(sent[[1]], list("ca_history_hint", list(show = FALSE)))
    rev(1L); session$flushReact()
    expect_length(sent, 1L)                      # unchanged: nothing sent
    denied <<- TRUE; rev(2L); session$flushReact()
    expect_identical(sent[[2]][[2]]$show, TRUE)
    denied <<- FALSE; rev(3L); session$flushReact()
    expect_identical(sent[[3]][[2]]$show, FALSE)
  })
})

test_that("the hint box is in every chat UI, hidden by default", {
  for (html in list(as.character(codeagent_chat_ui(history = TRUE)))) {
    expect_match(html, 'id="ca_history_hint"', fixed = TRUE)
    expect_match(html, "hidden", fixed = TRUE)
  }
  expect_match(as.character(.history_hint_ui()), .HISTORY_HINT, fixed = TRUE)
})
