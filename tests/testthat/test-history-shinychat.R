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
