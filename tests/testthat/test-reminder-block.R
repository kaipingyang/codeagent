# The per-turn <system-reminder> (and a host's additional_context) is its own
# ellmer::ContentText block in the user turn, apart from the user's words.
# Consumers read the user's words with .user_turn_text() / .unremind_turn(),
# which also handle turns written before (reminder concatenated to the text).

rb_reminder <- "<system-reminder>\nCurrent date/time: x\n</system-reminder>"
rb_texts <- function(x) vapply(x, function(e)
  if (is.character(e)) e else tryCatch(e@text, error = function(err) "<other>"), "")
rb_as_contents <- function(x) lapply(x, function(e)
  if (is.character(e)) ellmer::ContentText(e) else e)

# --- input shapes ---------------------------------------------------------------

test_that("a character scalar gets the reminder as a second block", {
  out <- .inject_reminder_to_input("hello", rb_reminder)
  expect_identical(rb_texts(out), c("hello", rb_reminder))
  expect_false(.is_reminder_content(ellmer::ContentText("hello")))
  expect_true(.is_reminder_content(out[[2]]))
  # before = TRUE: the block first, the text unchanged
  expect_identical(rb_texts(.inject_reminder_to_input("hello", rb_reminder, before = TRUE)),
                   c(rb_reminder, "hello"))
  # an empty text sends only the reminder (no empty text part)
  expect_identical(rb_texts(.inject_reminder_to_input("", rb_reminder)), rb_reminder)
})

test_that("a list keeps attachments in place and the reminder follows the text", {
  img <- ellmer::ContentImageRemote("https://example.org/a.png")
  out <- .inject_reminder_to_input(list("look", img), rb_reminder)
  expect_length(out, 3L)
  expect_identical(out[[1]], "look")
  expect_true(.is_reminder_content(out[[2]]))
  expect_identical(out[[3]], img)
  # attachment only: the reminder is added at the end, nothing is dropped
  only <- .inject_reminder_to_input(list(img), rb_reminder)
  expect_identical(only[[1]], img)
  expect_true(.is_reminder_content(only[[2]]))
})

test_that("context_first with attachments only puts the reminder first", {
  img <- ellmer::ContentImageRemote("https://example.org/a.png")
  out <- .inject_turn_context(list(img), rb_reminder, "CTX", context_first = TRUE)
  expect_length(out, 2L)
  expect_true(.is_reminder_content(out[[1]]))
  expect_identical(out[[2]], img)
  two <- .inject_reminder_to_input(list(img, img), rb_reminder, before = TRUE)
  expect_true(.is_reminder_content(two[[1]]))
})

test_that("an empty text element is dropped, never sent as an empty part", {
  # shinychat leaves an empty composer text out of the contents itself; a
  # caller's list may still carry one
  img <- ellmer::ContentImageRemote("https://example.org/a.png")
  for (before in c(FALSE, TRUE)) {
    out <- .inject_reminder_to_input(list("", img), rb_reminder, before = before)
    expect_length(out, 2L)
    expect_false(any(vapply(out, is.character, logical(1))))
    expect_identical(out[[if (before) 2L else 1L]], img)
  }
  expect_identical(
    shinychat:::user_input_contents(list(text = "", attachments = list())), list())
})

test_that("user text that only starts with the tag is the user's words", {
  user <- ellmer::ContentText("<system-reminder> -- what does this tag mean?")
  expect_false(.is_reminder_content(user))
  turn <- ellmer::Turn("user", list(user, ellmer::ContentText(rb_reminder)))
  expect_identical(.user_turn_text(turn), "<system-reminder> -- what does this tag mean?")
  expect_length(.unremind_turn(turn)@contents, 1L)
  # text after a closed block is not a reminder either
  mixed <- ellmer::ContentText(paste0(rb_reminder, "\n\nand my question"))
  expect_false(.is_reminder_content(mixed))
  # codeagent's own block: a reminder followed by a host's context
  own <- .inject_turn_context("q", rb_reminder, "CTX")[[2]]
  expect_true(.is_reminder_content(own))
})

test_that("the StopFailure hook keeps the raw input and adds the user's text", {
  seen <- NULL
  hooks <- list(run_stop_failure = function(error, context) seen <<- context,
                run_notification = function(...) NULL)
  input <- .inject_reminder_to_input("my question", rb_reminder)
  .handle_agent_error(simpleError("something odd"), list(), input, NULL, hooks = hooks)
  expect_identical(seen$input, input)
  expect_identical(seen$input_text, "my question")
})

test_that("a skill prompt becomes a slash command; the reminder stays a separate block", {
  skip_if_not(is.function(.shinychat_export("ContentSlashCommand")))
  parsed <- list(type = "skill", name = "review", args = "R/a.R")
  for (first in c(FALSE, TRUE)) {
    inp <- .inject_turn_context("SKILL PROMPT", rb_reminder, "CTX", context_first = first)
    out <- .as_skill_slash_content(inp, parsed)
    is_slash <- vapply(out, inherits, logical(1), "shinychat::ContentSlashCommand")
    expect_identical(sum(is_slash), 1L)
    expect_identical(out[is_slash][[1]]@text, "SKILL PROMPT")
    expect_false(.is_reminder_content(out[is_slash][[1]]))
    expect_true(.is_reminder_content(out[!is_slash][[1]]))
    turn <- ellmer::Turn("user", rb_as_contents(out))
    expect_identical(.user_turn_text(turn), "SKILL PROMPT")
  }
})

test_that(".chat_send spreads turn contents across chat$chat()'s dots", {
  got <- NULL
  chat <- list(chat = function(...) { got <<- list(...); "ok" })
  expect_identical(.chat_send(chat, list("q", ellmer::ContentText(rb_reminder))), "ok")
  expect_length(got, 2L)
  expect_identical(.chat_send(chat, "plain"), "ok")
  expect_identical(got, list("plain"))
})

test_that(".turn_input_user_text reads the user's words before and after injection", {
  expect_identical(.turn_input_user_text("hi"), "hi")
  expect_identical(.turn_input_user_text(.inject_reminder_to_input("hi", rb_reminder)), "hi")
  expect_identical(.turn_input_user_text(.inject_reminder_to_input("hi", rb_reminder, TRUE)), "hi")
  expect_identical(.turn_input_user_text(paste0("hi\n\n", rb_reminder)), "hi")
})

# --- the helper on new and old turns -----------------------------------------

test_that(".user_turn_text / .unremind_turn handle the block form and the old form", {
  new <- ellmer::Turn("user", rb_as_contents(.inject_turn_context("question", rb_reminder, "CTX")))
  expect_length(new@contents, 2L)
  expect_identical(.user_turn_text(new), "question")
  expect_length(.unremind_turn(new)@contents, 1L)
  old <- ellmer::Turn("user", paste0("question\n\n", rb_reminder))
  expect_identical(.user_turn_text(old), "question")
  expect_identical(.unremind_turn(old)@text, "question")
  # other roles and other content are untouched
  asst <- ellmer::Turn("assistant", rb_reminder)
  expect_identical(.unremind_turn(asst), asst)
  expect_identical(.user_turn_text(asst), "")
  img <- ellmer::ContentImageRemote("https://example.org/a.png")
  with_img <- ellmer::Turn("user", list(ellmer::ContentText("q"), img,
                                        ellmer::ContentText(rb_reminder)))
  expect_identical(.unremind_turn(with_img)@contents, list(ellmer::ContentText("q"), img))
})

test_that("recorded turns (a host title function's input) lose their reminders", {
  rec <- lapply(list(
    ellmer::Turn("user", list(ellmer::ContentText("q1"), ellmer::ContentText(rb_reminder))),
    ellmer::Turn("assistant", "a1"),
    ellmer::Turn("user", paste0("q2\n\n", rb_reminder))), ellmer::contents_record)
  clean <- lapply(.unremind_recorded_turns(rec), ellmer::contents_replay)
  expect_identical(vapply(clean, function(t) t@text, ""), c("q1", "a1", "q2"))
  # a record that cannot be replayed is passed on unchanged
  expect_identical(.unremind_recorded_turns(list(list(x = 1))), list(list(x = 1)))
})

# --- the model sees the same text ----------------------------------------------

test_that("an OpenAI-compatible request carries the reminder as a second text part", {
  chat <- ellmer::chat_openai_compatible(base_url = "http://127.0.0.1:1/v1", model = "m",
                                         credentials = function() "k")
  turn <- ellmer::Turn("user", rb_as_contents(.inject_reminder_to_input("q", rb_reminder)))
  msg <- ellmer:::as_json(chat$get_provider(), turn)
  parts <- msg[[1]]$content
  expect_identical(msg[[1]]$role, "user")
  expect_identical(vapply(parts, `[[`, "", "type"), c("text", "text"))
  expect_identical(vapply(parts, `[[`, "", "text"), c("q", rb_reminder))
})

# --- compaction serialisation: unchanged, the reminder is still included ----------

test_that("a summary sees the reminder text as before, now as its own TEXT block", {
  new <- ellmer::Turn("user", rb_as_contents(.inject_reminder_to_input("q", rb_reminder)))
  s <- .serialize_compact_turn(new, 1L)
  expect_match(s, "TEXT:\nq", fixed = TRUE)
  expect_match(s, paste0("TEXT:\n", rb_reminder), fixed = TRUE)
})

# --- sessions -------------------------------------------------------------------

test_that("save/replay keeps the block for the model and the user's words for display", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  cwd <- withr::local_tempdir()
  chat <- ellmer::chat_anthropic(model = "claude-sonnet-4-6", credentials = function() "k")
  chat$set_turns(list(
    ellmer::Turn("user", rb_as_contents(.inject_reminder_to_input("my question", rb_reminder))),
    ellmer::Turn("assistant", "answer")))
  sid <- save_session(chat, cwd)
  # lossless state: both blocks come back
  back <- ellmer::chat_anthropic(model = "claude-sonnet-4-6", credentials = function() "k")
  restore_session_into_chat(back, sid, cwd)
  ut <- back$get_turns()[[1]]
  expect_length(ut@contents, 2L)
  expect_true(.is_reminder_content(ut@contents[[2]]))
  # presentation text, messages and the session title are the user's words
  msgs <- get_session_messages(sid, cwd)
  expect_identical(msgs[[1]]$text, "my question")
  info <- list_sessions(cwd)
  expect_identical(info[[1]]$summary, "my question")
  # UI replay copy: no reminder block; the live Chat is untouched
  replay <- .presentation_chat_for_replay(back)
  expect_length(replay$get_turns()[[1]]@contents, 1L)
  expect_length(back$get_turns()[[1]]@contents, 2L)
})

test_that("an older session (reminder concatenated) still shows only the user's words", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  cwd <- withr::local_tempdir()
  chat <- ellmer::chat_anthropic(model = "claude-sonnet-4-6", credentials = function() "k")
  chat$set_turns(list(ellmer::Turn("user", paste0("old question\n\n", rb_reminder)),
                      ellmer::Turn("assistant", "answer")))
  sid <- save_session(chat, cwd)
  expect_identical(get_session_messages(sid, cwd)[[1]]$text, "old question")
  expect_identical(list_sessions(cwd)[[1]]$summary, "old question")
  expect_identical(.presentation_chat_for_replay(chat)$get_turns()[[1]]@text, "old question")
})

# --- Data Shield input gate ---------------------------------------------------------

test_that("the input gate scans the user's words, not the injected context", {
  local_mocked_bindings(.turn_teardown = function(...) list(n_tokens = 1L))
  sh <- DataShield$new(strategies = list(shield_egress(max_rows = 0L), shield_regex()))
  sh$register_data(data.frame(subject_id = sprintf("SUBJECT%03d", 1:50)), name = "d")
  sent <- NULL
  chat <- list(stream_async = function(...) {
    sent <<- list(...)
    coro::async_generator(function() coro::yield(ellmer::ContentText("ok")))()
  })
  reg <- list(run_user_prompt_submit = function(message)
    list(action = "allow", additional_context = "host scope: SUBJECT002"))
  client <- structure(list(chat = chat, settings = list(
    hooks_registry = reg, data_shield_engine = sh,
    data_shield_prompt_on_fail = "redact")), class = "CodeagentClient")
  p <- codeagent_stream_async(client, "about SUBJECT001 please", iteration = 2L,
                              cwd = tempdir())
  done <- FALSE
  promises::then(p, function(r) done <<- TRUE)
  for (i in 1:50) { later::run_now(0.05); if (done) break }
  expect_true(done)
  expect_false(grepl("SUBJECT001", sent[[1]], fixed = TRUE))   # user's words redacted
  expect_match(sent[[1]], "^about .* please$")
  # the host's context rides in the reminder block, as before not rescanned
  expect_true(.is_reminder_content(sent[[2]]))
  expect_match(sent[[2]]@text, "host scope: SUBJECT002", fixed = TRUE)
})

test_that("agent_loop sends the user's text and the reminder as two parts", {
  got <- NULL
  hooks <- list(
    run_session_start = function(...) NULL,
    run_user_prompt_submit = function(...) list(action = "allow", additional_context = "CTX"),
    run_pre_compact = function(...) NULL,
    run_assistant_message = function(...) NULL,
    run_stop = function(...) NULL)
  chat <- list(
    get_turns = function(...) list(),
    get_tokens = function(...) data.frame(),
    get_cost = function(...) NA_real_,
    chat = function(...) { got <<- list(...); "answer" },
    last_turn = function(...) ellmer::AssistantTurn(
      contents = list(ellmer::ContentText("answer")), finish_reason = "stop"))
  settings <- list(cwd = getwd(), max_turns = 10L, model_limit = 1000L,
                   model = "fake", verify_fn = NULL, hooks_registry = hooks)
  out <- agent_loop("question", chat, settings = settings,
                    compaction_ctrl = list(maybe_compact = function(...) FALSE),
                    budget_tracker = list(should_stop = function(...) FALSE),
                    resource_state = list(maybe_replace = function(...) NULL),
                    hooks = hooks, iteration = 2L)
  expect_identical(out$response, "answer")
  expect_identical(got[[1]], "question")
  expect_true(.is_reminder_content(got[[2]]))
  expect_match(got[[2]]@text, "<system-reminder>\nCTX\n</system-reminder>$")
})

# --- the Shiny turn: skill + attachment + context_first ---------------------------

.rb_capture_model <- function(log) {
  app <- webfakes::new_app()
  app$locals$log <- log
  app$post("/v1/chat/completions", function(req, res) {
    cat(rawToChar(req$.body), file = req$app$locals$log)
    chunk <- function(delta, finish = NULL) paste0("data: ", jsonlite::toJSON(list(
      id = "c1", object = "chat.completion.chunk", created = 1L, model = "m",
      choices = list(list(index = 0L, delta = delta, finish_reason = finish))),
      auto_unbox = TRUE, null = "null"), "\n\n")
    res$set_header("Content-Type", "text/event-stream")$send(paste0(
      chunk(list(role = "assistant", content = "done")),
      chunk(setNames(list(), character()), "stop"), "data: [DONE]\n\n"))
  })
  webfakes::new_app_process(app)
}

for (first in c(FALSE, TRUE)) local({
  first <- first
  test_that(paste0("a skill with an attachment: block order in the Shiny turn",
                   " (context_first = ", first, ")"), {
    skip_if_not(is.function(.shinychat_export("ContentSlashCommand")))
    home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
    cwd <- withr::local_tempdir()
    dir.create(file.path(cwd, ".claude", "skills", "rbskill"), recursive = TRUE)
    writeLines(c("---", "name: rbskill", "description: test skill", "---",
                 "SKILL BODY"), file.path(cwd, ".claude", "skills", "rbskill", "SKILL.md"))
    log <- tempfile(fileext = ".json")
    web <- .rb_capture_model(log)
    chat <- ellmer::chat_openai_compatible(base_url = web$url("/v1"), model = "m",
                                           credentials = function() "k")
    client <- codeagent_client(chat, register_tools = FALSE, permission_mode = "plan",
                               cwd = cwd)
    img <- ellmer::ContentImageInline("image/png", "AA==")
    shiny::testServer(function(input, output, session) {
      codeagent_server(input, output, session, client, context_first = first,
                       on_user_prompt = function(text) list(action = "add_context",
                                                            additional_context = "CTX"))
    }, {
      for (i in 1:20) { later::run_now(0.02); session$flushReact() }
      session$setInputs(chat_user_input = list("/rbskill do it", img))
      for (i in 1:200) {
        later::run_now(0.02); session$flushReact()
        if (file.exists(log) && file.size(log) > 0) break
      }
    })
    body <- jsonlite::fromJSON(paste(readLines(log, warn = FALSE), collapse = "\n"),
                               simplifyVector = FALSE)
    user <- Filter(function(m) identical(m$role, "user"), body$messages)
    parts <- user[[length(user)]]$content
    types <- vapply(parts, `[[`, "", "type")
    texts <- vapply(parts, function(p) p$text %||% "", "")
    reminder_at <- which(startsWith(texts, "<system-reminder>"))
    skill_at <- which(grepl("SKILL BODY", texts, fixed = TRUE))
    expect_length(reminder_at, 1L)
    expect_length(skill_at, 1L)
    expect_false(grepl("<system-reminder>", texts[[skill_at]], fixed = TRUE))
    expect_match(texts[[reminder_at]], "CTX", fixed = TRUE)
    expect_identical(types[[3]], "image_url")
    if (first) expect_identical(c(reminder_at, skill_at), 1:2)
    else expect_identical(c(skill_at, reminder_at), 1:2)
  })
})
