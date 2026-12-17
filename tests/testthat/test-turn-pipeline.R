# tests/testthat/test-turn-pipeline.R
# Unit tests for R/turn_pipeline.R: .inject_reminder_to_input, .turn_setup,
# .turn_teardown.

# The reminder is its own content block (test-reminder-block.R has the rest).
.rb_text <- function(x) vapply(x, function(e)
  if (is.character(e)) e else tryCatch(e@text, error = function(err) "<other>"), "")

test_that(".inject_reminder_to_input handles character input", {
  result <- codeagent:::.inject_reminder_to_input("hello", "<system-reminder>r</system-reminder>")
  expect_true(is.list(result))
  expect_identical(result[[1L]], "hello")
  expect_true(S7::S7_inherits(result[[2L]], ellmer::ContentText))
  expect_identical(result[[2L]]@text, "<system-reminder>r</system-reminder>")
})

test_that(".inject_reminder_to_input handles list input (text + attachment)", {
  input  <- list("hello", list(type = "image"))
  result <- codeagent:::.inject_reminder_to_input(input, "<system-reminder>r</system-reminder>")
  expect_equal(length(result), 3L)
  expect_identical(result[[1L]], "hello")       # the user's text is unchanged
  expect_identical(result[[2L]]@text, "<system-reminder>r</system-reminder>")
  expect_equal(result[[3L]], list(type = "image"))
})

test_that(".inject_reminder_to_input returns input unchanged for empty reminder", {
  expect_equal(codeagent:::.inject_reminder_to_input("hello", ""),  "hello")
  expect_equal(codeagent:::.inject_reminder_to_input("hello", NULL), "hello")
})

test_that(".turn_setup returns character input with reminder injected", {
  skip_if_not_installed("ellmer")
  ch <- ellmer::chat_anthropic(model = "claude-haiku-4-5-20251001",
                               credentials = function() "fake")
  result <- codeagent:::.turn_setup(ch, "test prompt", iteration = 1L,
                                    cwd = getwd())
  # the user's text, then the system-reminder as its own block
  expect_identical(result[[1L]], "test prompt")
  expect_true(codeagent:::.is_reminder_content(result[[2L]]))
})

test_that(".turn_setup with iteration > 1 still returns the input", {
  skip_if_not_installed("ellmer")
  ch <- ellmer::chat_anthropic(model = "claude-haiku-4-5-20251001",
                               credentials = function() "fake")
  # iteration > 1: no memory recall (expensive), but date/cwd still injected
  result <- codeagent:::.turn_setup(ch, "test", iteration = 2L,
                                    cwd = getwd())
  expect_identical(result[[1L]], "test")
  expect_true(grepl("Agent loop iteration: 2", result[[2L]]@text))
})

test_that(".turn_setup with list input preserves attachment", {
  skip_if_not_installed("ellmer")
  ch <- ellmer::chat_anthropic(model = "claude-haiku-4-5-20251001",
                               credentials = function() "fake")
  input  <- list("tell me about this image", list(type = "image_url"))
  result <- codeagent:::.turn_setup(ch, input, iteration = 2L, cwd = getwd())
  # list shape preserved, reminder added after the text element
  expect_true(is.list(result))
  expect_identical(result[[1L]], "tell me about this image")
  expect_true(codeagent:::.is_reminder_content(result[[2L]]))
  expect_equal(result[[3L]], list(type = "image_url"))
})

test_that(".turn_teardown returns required fields", {
  skip_if_not_installed("ellmer")
  tmp <- withr::local_tempdir()
  ch  <- ellmer::chat_anthropic(model = "claude-haiku-4-5-20251001",
                                credentials = function() "fake")
  usage <- codeagent:::.turn_teardown(ch, cwd = tmp, session_id = NULL)
  expect_true(is.list(usage))
  expect_true("n_tokens"     %in% names(usage))
  expect_true("model_limit"  %in% names(usage))
  expect_true("warning_state" %in% names(usage))
  expect_true("cost_last"    %in% names(usage))
  expect_true(is.integer(usage$n_tokens) || is.numeric(usage$n_tokens))
})

test_that(".turn_teardown saves session file when session_id provided", {
  skip_if_not_installed("ellmer")
  tmp <- withr::local_tempdir()
  ch  <- ellmer::chat_anthropic(model = "claude-haiku-4-5-20251001",
                                credentials = function() "fake")
  sid <- "test-turn-teardown-session"
  codeagent:::.turn_teardown(ch, cwd = tmp, session_id = sid)
  session_dir <- codeagent:::.get_project_session_dir(tmp)
  expect_true(file.exists(file.path(session_dir, paste0(sid, ".jsonl"))))
})

test_that(".turn_setup applies cheap resource controls before compaction", {
  order <- character(0)
  chat <- list()
  resources <- list(maybe_replace = function(chat) {
    order <<- c(order, "resource")
    invisible(NULL)
  })
  controller <- list(maybe_compact = function(...) {
    order <<- c(order, "compaction")
    invisible(NULL)
  })

  codeagent:::.turn_setup(
    chat,
    "test",
    iteration = 2L,
    cwd = getwd(),
    compaction_ctrl = controller,
    resource_state = resources
  )

  expect_identical(order, c("resource", "compaction"))
})

test_that(".turn_setup disables stale usage after resource mutation", {
  captured <- NULL
  resources <- list(maybe_replace = function(chat) TRUE)
  controller <- list(maybe_compact = function(..., use_provider_usage = TRUE) {
    captured <<- use_provider_usage
    invisible(NULL)
  })

  codeagent:::.turn_setup(
    list(),
    "test",
    iteration = 2L,
    cwd = getwd(),
    compaction_ctrl = controller,
    resource_state = resources
  )

  expect_false(captured)
})
