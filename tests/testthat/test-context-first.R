# codeagent_server(context_first =): a host context that is the same in every
# conversation goes before the minute-stamped reminder and the user's words,
# so it is part of the prompt prefix a provider caches across conversations.

test_that("by default the user's text comes first, then the reminder and the context", {
  out <- .inject_turn_context("Generate t_dm", "<system-reminder>\nCurrent date/time: x\n</system-reminder>", "Keys: t_dm")
  expect_match(out, "^Generate t_dm\n\n<system-reminder>\nCurrent date/time")
  expect_match(out, "<system-reminder>\nKeys: t_dm\n</system-reminder>$")
})

test_that("context_first puts the context, then the reminder, then the user's text", {
  r <- "<system-reminder>\nCurrent date/time: x\n</system-reminder>"
  out <- .inject_turn_context("Generate t_dm", r, "Keys: t_dm", context_first = TRUE)
  expect_identical(out, paste0("<system-reminder>\nKeys: t_dm\n</system-reminder>\n\n", r, "\n\nGenerate t_dm"))
  # two conversations with the same context share everything before the reminder
  a <- .inject_turn_context("Generate t_dm", r, "Keys: t_dm", TRUE)
  b <- .inject_turn_context("Show AE", sub("x", "y", r), "Keys: t_dm", TRUE)
  pre <- "<system-reminder>\nKeys: t_dm\n</system-reminder>\n\n<system-reminder>\nCurrent date/time: "
  expect_true(startsWith(a, pre) && startsWith(b, pre))
  # stripped for titles and the transcript as before
  expect_identical(.strip_system_reminder(out), "Generate t_dm")
  # list input (text + attachments): the text element only
  li <- .inject_turn_context(list("hi", "att"), r, "Keys", TRUE)
  expect_match(li[[1]], "hi$"); expect_identical(li[[2]], "att")
  # no context: as before (the reminder after the user's text)
  expect_identical(.inject_turn_context("hi", r, NULL, TRUE), paste0("hi\n\n", r))
})

test_that("codeagent_server takes context_first and the chat passes it to the turn", {
  expect_true("context_first" %in% names(formals(codeagent_server)))
  expect_match(paste(deparse(body(server_chat)), collapse = "\n"), "context_first = isTRUE(settings$host_context_first)", fixed = TRUE)
})
