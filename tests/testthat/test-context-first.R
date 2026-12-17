# codeagent_server(context_first =): a host context that is the same in every
# conversation goes before the minute-stamped reminder and the user's words,
# so it is part of the prompt prefix a provider caches across conversations.

# The reminder and the context are one content block next to the user's text.
.cf_text <- function(x) vapply(x, function(e)
  if (is.character(e)) e else tryCatch(e@text, error = function(err) "<other>"), "")

test_that("by default the user's text comes first, then the reminder and the context", {
  out <- .inject_turn_context("Generate t_dm", "<system-reminder>\nCurrent date/time: x\n</system-reminder>", "Keys: t_dm")
  expect_length(out, 2L)
  expect_identical(out[[1]], "Generate t_dm")
  expect_match(out[[2]]@text, "^<system-reminder>\nCurrent date/time")
  expect_match(out[[2]]@text, "<system-reminder>\nKeys: t_dm\n</system-reminder>$")
})

test_that("context_first puts the context, then the reminder, then the user's text", {
  r <- "<system-reminder>\nCurrent date/time: x\n</system-reminder>"
  out <- .inject_turn_context("Generate t_dm", r, "Keys: t_dm", context_first = TRUE)
  expect_identical(.cf_text(out),
                   c(paste0("<system-reminder>\nKeys: t_dm\n</system-reminder>\n\n", r), "Generate t_dm"))
  # two conversations with the same context share everything before the reminder
  a <- .inject_turn_context("Generate t_dm", r, "Keys: t_dm", TRUE)
  b <- .inject_turn_context("Show AE", sub("x", "y", r), "Keys: t_dm", TRUE)
  pre <- "<system-reminder>\nKeys: t_dm\n</system-reminder>\n\n<system-reminder>\nCurrent date/time: "
  expect_true(startsWith(a[[1]]@text, pre) && startsWith(b[[1]]@text, pre))
  # the user's own text, for titles and the transcript
  turn <- ellmer::Turn("user", list(out[[1]], ellmer::ContentText(out[[2]])))
  expect_identical(.user_turn_text(turn), "Generate t_dm")
  # list input (text + attachments): the reminder block goes before the text
  li <- .inject_turn_context(list("hi", "att"), r, "Keys", TRUE)
  expect_identical(.cf_text(li)[2:3], c("hi", "att"))
  expect_true(.is_reminder_content(li[[1]]))
  # no context: as before (the reminder after the user's text)
  expect_identical(.cf_text(.inject_turn_context("hi", r, NULL, TRUE)), c("hi", r))
})

test_that("codeagent_server takes context_first and the chat passes it to the turn", {
  expect_true("context_first" %in% names(formals(codeagent_server)))
  expect_match(paste(deparse(body(server_chat)), collapse = "\n"), "context_first = isTRUE(settings$host_context_first)", fixed = TRUE)
})
