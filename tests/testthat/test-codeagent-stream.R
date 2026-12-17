# tests/testthat/test-codeagent-stream.R
# Unit tests for R/stream.R: codeagent_stream_async + codeagent_stream.
# Uses duck-typed fake chat objects (list-based) to avoid real API calls.

library(ellmer)

# ---------------------------------------------------------------------------
# Helpers: fake chat and fake generator
# ---------------------------------------------------------------------------

.mk_fake_gen <- function(chunks) {
  force(chunks)
  coro::async_generator(function() {
    for (ch in chunks) coro::yield(ch)
  })
}

.mk_fake_chat <- function(chunks) {
  list(
    stream_async    = function(...) .mk_fake_gen(chunks)(),
    get_tokens      = function(...) data.frame(input = 10L, output = 5L,
                                               cached_input = 0L, cost = 0.001),
    get_cost        = function(include = "all") 0.001,
    on_tool_request = function(cb) invisible(NULL),
    on_tool_result  = function(cb) invisible(NULL),
    get_turns       = function(...) list()
  )
}

# Pump a coro::async promise to completion in a test (no Shiny event loop).
.pump <- function(p, timeout_s = 5) {
  done <- FALSE; result <- NULL
  promises::then(p, function(r) { result <<- r; done <<- TRUE })
  t <- Sys.time() + timeout_s
  while (!isTRUE(done) && Sys.time() < t) later::run_now(timeoutSecs = 0.1)
  result
}

# ---------------------------------------------------------------------------
# codeagent_stream_async: text / thinking / tool events
# ---------------------------------------------------------------------------

test_that("codeagent_stream_async collects text chunks via on_delta", {
  skip_if_not_installed("coro"); skip_if_not_installed("promises")
  skip_if_not_installed("later")

  chunks <- list(ContentText("hello "), ContentText("world"))
  chat   <- .mk_fake_chat(chunks)

  deltas <- character(0)
  p <- codeagent_stream_async(chat, "test",
                               on_delta = function(t) deltas <<- c(deltas, t))
  result <- .pump(p)

  expect_equal(paste(deltas, collapse = ""), "hello world")
  expect_equal(result$text, "hello world")
  expect_equal(result$stop_reason, "completed")
})

test_that("codeagent_stream_async fires on_thinking for ContentThinking chunks", {
  skip_if_not_installed("coro"); skip_if_not_installed("promises")
  skip_if_not_installed("later")

  chunks <- list(ContentThinking(thinking = "hmm..."), ContentText("answer"))
  chat   <- .mk_fake_chat(chunks)

  thinkings <- character(0); deltas <- character(0)
  p <- codeagent_stream_async(chat, "test",
    on_thinking = function(t) thinkings <<- c(thinkings, t),
    on_delta    = function(t) deltas    <<- c(deltas, t))
  result <- .pump(p)

  expect_equal(thinkings, "hmm...")
  expect_equal(deltas, "answer")
  expect_equal(result$text, "answer")
})

test_that("codeagent_stream_async fires on_tool_request from ContentToolRequest chunk", {
  skip_if_not_installed("coro"); skip_if_not_installed("promises")
  skip_if_not_installed("later")

  req    <- ContentToolRequest(id = "r1", name = "Bash",
                               arguments = list(command = "ls"))
  chunks <- list(ContentText("Running... "), req)
  chat   <- .mk_fake_chat(chunks)

  tool_reqs <- list()
  p <- codeagent_stream_async(chat, "test",
    on_tool_request = function(r) tool_reqs[[length(tool_reqs)+1L]] <<- r)
  .pump(p)

  expect_length(tool_reqs, 1L)
  expect_equal(tool_reqs[[1L]]$id,   "r1")
  expect_equal(tool_reqs[[1L]]$name, "Bash")
})

test_that("codeagent_stream_async fires on_tool_result with display and artifact", {
  skip_if_not_installed("coro"); skip_if_not_installed("promises")
  skip_if_not_installed("later")

  req    <- ContentToolRequest(id = "r1", name = "Read",
                               arguments = list(file_path = "R/utils.R"))
  res    <- tool_result(
    value = "100 lines", kind = "text", title = "Read utils.R",
    payload = list(text = "100 lines"))
  res@request <- req
  chunks <- list(req, res)
  chat   <- .mk_fake_chat(chunks)

  tool_results <- list()
  p <- codeagent_stream_async(chat, "test",
    on_tool_result = function(r) tool_results[[length(tool_results)+1L]] <<- r)
  .pump(p)

  expect_length(tool_results, 1L)
  tr <- tool_results[[1L]]
  expect_equal(tr$name, "Read")
  expect_named(
    tr, c("id", "name", "display", "value", "is_error", "artifact"),
    ignore.order = FALSE)
  expect_true("display" %in% names(tr))
  expect_true("artifact" %in% names(tr))
  expect_identical(tr$artifact$schema, "codeagent.tool-artifact")
  expect_identical(tr$artifact$version, 1L)
  expect_identical(tool_result_artifact(tr)$kind, "text")
  expect_identical(tool_result_value(tr), "100 lines")
  expect_false(tr$is_error)
})

test_that("codeagent_stream_async fires on_error and returns stop_reason error", {
  skip_if_not_installed("coro"); skip_if_not_installed("promises")
  skip_if_not_installed("later")

  # Chat whose stream_async always throws
  chat <- list(
    stream_async    = function(...) {
      coro::async_generator(function() { stop("network error"); coro::yield("x") })()
    },
    get_tokens   = function(...) data.frame(input=0L,output=0L,cached_input=0L,cost=0),
    get_cost     = function(...) NA_real_,
    on_tool_request = function(cb) invisible(NULL),
    on_tool_result  = function(cb) invisible(NULL),
    get_turns    = function(...) list()
  )

  errors <- character(0)
  p <- codeagent_stream_async(chat, "test",
    on_error = function(msg, rec) errors <<- c(errors, msg))
  result <- .pump(p)

  expect_equal(result$stop_reason, "error")
  expect_length(errors, 1L)
  expect_true(nzchar(errors[[1L]]))
})

test_that("codeagent_stream_async acc visible in error handler (partial text returned)", {
  skip_if_not_installed("coro"); skip_if_not_installed("promises")
  skip_if_not_installed("later")

  # Stream: two text chunks then throws
  chat <- list(
    stream_async = function(...) {
      coro::async_generator(function() {
        coro::yield(ContentText("partial"))
        stop("mid-stream error")
      })()
    },
    get_tokens   = function(...) data.frame(input=0L,output=0L,cached_input=0L,cost=0),
    get_cost     = function(...) NA_real_,
    on_tool_request = function(cb) invisible(NULL),
    on_tool_result  = function(cb) invisible(NULL),
    get_turns    = function(...) list()
  )

  p <- codeagent_stream_async(chat, "test")
  result <- .pump(p)

  expect_equal(result$stop_reason, "error")
  # acc ("partial") should be visible in the error path
  expect_equal(result$text, "partial")
})

test_that("shielded stream error path gates the partial reply (kiro round-4 #1)", {
  skip_if_not_installed("coro"); skip_if_not_installed("promises")
  skip_if_not_installed("later")

  # A shield with a protected value; the stream emits it then throws.
  sh <- DataShield$new(strategies = list(shield_egress(max_rows = 0L)))
  df <- data.frame(id = sprintf("FAKEID%03d", 1:20), stringsAsFactors = FALSE)
  sh$register_data(df, "d", cols = "id")
  chat <- structure(list(
    stream_async = function(...) {
      coro::async_generator(function() {
        coro::yield(ContentText("leaked FAKEID001"))
        stop("mid-stream FAKEID002")
      })()
    },
    get_tokens = function(...) data.frame(input=0L,output=0L,cached_input=0L,cost=0),
    get_cost   = function(...) NA_real_,
    on_tool_request = function(cb) invisible(NULL),
    on_tool_result  = function(cb) invisible(NULL),
    get_turns  = function(...) list()
  ), class = "Chat")
  attr(chat, "codeagent_data_shield") <- sh
  client <- list(chat = chat, settings = list(data_shield_engine = sh))
  class(client) <- "CodeagentClient"

  err_msg <- NULL
  p <- codeagent_stream_async(client, "test",
                              on_error = function(msg, rec) err_msg <<- msg)
  result <- .pump(p)

  expect_equal(result$stop_reason, "error")
  # the partial reply must be scanned on the error path -> protected value gone
  expect_false(grepl("FAKEID001", result$text, fixed = TRUE))
  # on_error must NOT surface the raw error (which embeds FAKEID002)
  expect_false(is.null(err_msg))
  expect_false(grepl("FAKEID002", err_msg, fixed = TRUE))
})

# ---------------------------------------------------------------------------
# codeagent_stream: synchronous wrapper
# ---------------------------------------------------------------------------

test_that("codeagent_stream returns full text synchronously", {
  skip_if_not_installed("coro"); skip_if_not_installed("promises")
  skip_if_not_installed("later")

  chunks <- list(ContentText("sync "), ContentText("result"))
  chat   <- .mk_fake_chat(chunks)

  deltas <- character(0)
  result <- codeagent_stream(chat, "test",
                              on_delta = function(t) deltas <<- c(deltas, t))

  expect_equal(paste(deltas, collapse = ""), "sync result")
  expect_equal(result$text, "sync result")
  expect_equal(result$stop_reason, "completed")
})

test_that("codeagent_stream usage contains cost_last field", {
  skip_if_not_installed("coro"); skip_if_not_installed("promises")
  skip_if_not_installed("later")

  chunks <- list(ContentText("hi"))
  chat   <- .mk_fake_chat(chunks)

  result <- codeagent_stream(chat, "test")

  expect_true(!is.null(result$usage))
  expect_true("cost_last" %in% names(result$usage))
})


test_that("codeagent_stream_async expands multimodal input into ellmer content dots", {
  skip_if_not_installed("coro"); skip_if_not_installed("promises")
  skip_if_not_installed("later")

  seen <- NULL
  chat <- .mk_fake_chat(list(ContentText("ok")))
  chat$stream_async <- function(...) {
    seen <<- list(...)
    .mk_fake_gen(list(ContentText("ok")))()
  }
  image <- content_image_url("data:image/png;base64,AA==")

  result <- .pump(codeagent_stream_async(chat, list("describe this", image)))

  expect_equal(result$stop_reason, "completed")
  expect_identical(seen[[1L]], "describe this")
  # the system-reminder is its own block right after the text
  expect_true(codeagent:::.is_reminder_content(seen[[2L]]))
  expect_true(S7::S7_inherits(seen[[3L]], ellmer::ContentImage))
  expect_identical(seen$stream, "content")
})


test_that("finish reason mapper covers current and legacy values", {
  cases <- list(
    success = "completed", stop = "completed",
    max_tokens = "truncated", context_window = "truncated", length = "truncated",
    content_filter = "filtered", tool_use = "incomplete_tool_use",
    future_reason = "completed")
  for (raw in names(cases)) {
    mapped <- .map_finish_reason(raw)
    expect_identical(mapped$stop_reason, cases[[raw]], info = raw)
    expect_identical(mapped$finish_reason, raw, info = raw)
  }
  expect_identical(.map_finish_reason(NA_character_)$stop_reason, "completed")
  expect_true(nzchar(.map_finish_reason("max_tokens")$note))
})

test_that("public stream returns mapped finish reason and appends note", {
  skip_if_not_installed("coro"); skip_if_not_installed("promises")
  skip_if_not_installed("later")

  chat <- .mk_fake_chat(list(ContentText("partial")))
  chat$last_turn <- function(...) AssistantTurn(
    contents = list(ContentText("partial")), finish_reason = "max_tokens")
  deltas <- character()
  result <- .pump(codeagent_stream_async(
    chat, "test", on_delta = function(x) deltas <<- c(deltas, x)))

  expect_identical(result$stop_reason, "truncated")
  expect_identical(result$finish_reason, "max_tokens")
  expect_match(result$text, "truncated", ignore.case = TRUE)
  expect_match(paste(deltas, collapse = ""), "truncated", ignore.case = TRUE)
})


test_that("codeagent_stream_async transports future artifacts unchanged", {
  skip_if_not_installed("coro"); skip_if_not_installed("promises")
  skip_if_not_installed("later")

  req <- ContentToolRequest(id = "future-1", name = "FutureTool",
                            arguments = list())
  future <- list(
    schema = "codeagent.tool-artifact", version = 2L,
    kind = "future-kind", status = "success", icon = NULL, title = "Future",
    payload = list(extension = "kept"))
  res <- ContentToolResult(
    value = "portable future fallback", request = req,
    extra = list(codeagent = list(artifact = future)))
  chat <- .mk_fake_chat(list(res))

  events <- list()
  p <- codeagent_stream_async(
    chat, "test",
    on_tool_result = function(x) events[[length(events) + 1L]] <<- x)
  .pump(p)

  expect_length(events, 1L)
  expect_identical(events[[1L]]$artifact, future)
  expect_identical(tool_result_artifact(events[[1L]], version = NULL), future)
  expect_null(tool_result_artifact(events[[1L]]))
  expect_identical(tool_result_value(events[[1L]]),
                   "portable future fallback")
})
