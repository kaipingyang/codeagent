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
