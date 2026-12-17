# Turn flows under shinychat history, against a fake streaming model
# (webfakes, no network). What the store keeps and what the browser is shown.

skip_if_not_installed("webfakes")
skip_if_not(utils::packageVersion("shinychat") >= "0.5.1.9000")

# A streaming OpenAI-compatible model that always answers `reply`.
.sse_model <- function(reply) {
  force(reply)
  app <- webfakes::new_app()
  app$post("/v1/chat/completions", function(req, res) {
    chunk <- function(delta, finish = NULL) paste0("data: ", jsonlite::toJSON(list(
      id = "c1", object = "chat.completion.chunk", created = 1L, model = "m",
      choices = list(list(index = 0L, delta = delta, finish_reason = finish))),
      auto_unbox = TRUE, null = "null"), "\n\n")
    body <- paste0(chunk(list(role = "assistant", content = reply)),
                   chunk(setNames(list(), character()), "stop"),
                   "data: [DONE]\n\n")
    res$set_header("Content-Type", "text/event-stream")$send(body)
  })
  webfakes::new_app_process(app)
}

.flow_client <- function(url, shield = NULL) {
  chat <- ellmer::chat_openai_compatible(base_url = url, model = "m",
                                         credentials = function() "k")
  codeagent_client(chat, register_tools = FALSE, permission_mode = "plan",
                   data_shield = shield,
                   cwd = withr::local_tempdir(.local_envir = parent.frame(2)))
}

.flow_shield <- function(on_fail) {
  sh <- DataShield$new(strategies = list(shield_egress(max_rows = 0L), shield_regex(),
                                         shield_prompt(on_fail)))
  sh$register_data(data.frame(subject_id = sprintf("SUBJECT%03d", 1:50)), name = "d")
  sh
}

.flow_opts <- function(dir) shinychat::history_options(
  restore_mode = "none", title = NULL, scope = "u1",
  store = shinychat::FileConversationStore$new(dir = dir))

.flow_pump <- function(session, owner, n = 200) {
  for (i in seq_len(n)) {
    later::run_now(0.02); session$flushReact()
    rec <- owner$record
    if (!is.null(rec) && !identical(rec@nodes[[rec@active_leaf]]@status, "pending") &&
        !.stream_is_running(session$userData$srv$stream_task)) break
  }
}

.flow_send <- function(session, owner, text) {
  val <- owner$admit_wire_input(list(text = text, client_message_id = paste0("m", sample.int(1e6, 1))),
                                function(attachments) list(text))
  session$setInputs(chat_user_input = val)
  .flow_pump(session, owner)
}

# What a conversation's record holds: the display (each node's messages,
# what the browser is sent on replay) or the model context (node state).
.flow_record <- function(dir, part = c("messages", "state")) {
  part <- match.arg(part)
  f <- list.files(dir, pattern = "^record\\.json$", recursive = TRUE, full.names = TRUE)
  paste(vapply(f, function(x) {
    r <- jsonlite::fromJSON(x, simplifyVector = FALSE)
    as.character(jsonlite::toJSON(lapply(r$nodes, `[[`, part), auto_unbox = TRUE))
  }, ""), collapse = "\n")
}

.flow_leaf <- function(owner) owner$record@nodes[[owner$record@active_leaf]]

test_that("a shielded reply: the display stored is gated, the model context is raw", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  web <- .sse_model("Patient SUBJECT003 is fine.")
  dir <- withr::local_tempdir()
  client <- .flow_client(web$url("/v1"), shield = .flow_shield("redact"))
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client,
                                             history = .flow_opts(dir))
  }, {
    session$flushReact()
    owner <- .history_owner(session)
    .flow_send(session, owner, "how is the patient?")
    expect_identical(.flow_leaf(owner)@status, "ok")
    ui <- .flow_record(dir, "messages")
    expect_false(grepl("SUBJECT003", ui, fixed = TRUE))     # what the browser gets
    expect_true(nzchar(ui))
    expect_true(grepl("SUBJECT003", .flow_record(dir, "state"), fixed = TRUE))  # model context
  })
})

test_that("a failed request under a shield: failed exchange, raw error withheld", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  dir <- withr::local_tempdir()
  client <- .flow_client("http://127.0.0.1:1/v1", shield = .flow_shield("redact"))
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client,
                                             history = .flow_opts(dir))
  }, {
    session$flushReact()
    owner <- .history_owner(session)
    suppressWarnings(.flow_send(session, owner, "hello"))
    expect_identical(.flow_leaf(owner)@status, "error")
    ui <- .flow_record(dir, "messages")
    expect_true(grepl("Details withheld", ui, fixed = TRUE))
    expect_false(grepl("<summary>Details", ui, fixed = TRUE))
    expect_false(grepl("127.0.0.1", ui, fixed = TRUE))
    expect_false(grepl("127.0.0.1", .flow_record(dir, "state"), fixed = TRUE))
  })
})

test_that("an input-gate block answers the exchange and the next message is admitted", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  web <- .sse_model("ok")
  dir <- withr::local_tempdir()
  client <- .flow_client(web$url("/v1"), shield = .flow_shield("block"))
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client,
                                             history = .flow_opts(dir))
  }, {
    session$flushReact()
    owner <- .history_owner(session)
    .flow_send(session, owner, "look up SUBJECT002")
    expect_identical(.flow_leaf(owner)@status, "ok")
    expect_match(.flow_record(dir, "messages"), "blocked", fixed = TRUE)
    expect_length(client$chat$get_turns(), 0L)                # never reached the model
    .flow_send(session, owner, "hello")
    expect_identical(.flow_leaf(owner)@status, "ok")
    expect_length(Filter(function(n) !is.null(n@input), owner$record@nodes), 2L)
  })
})

test_that("a pasted table asks first: send, don't send and dismiss all conclude", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  web <- .sse_model("thanks")
  dir <- withr::local_tempdir()
  client <- .flow_client(web$url("/v1"), shield = .flow_shield("ask"))
  table <- paste(sprintf("row %d\t%d\t%d\t%d", 1:6, 11:16, 21:26, 31:36), collapse = "\n")
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client,
                                             history = .flow_opts(dir))
  }, {
    session$flushReact()
    owner <- .history_owner(session)
    state <- session$userData$srv$state
    answer <- function(value) {
      val <- owner$admit_wire_input(list(text = table, client_message_id = paste0("t", sample.int(1e6, 1))),
                                    function(a) list(table))
      session$setInputs(chat_user_input = val)
      for (i in 1:20) { later::run_now(0.02); session$flushReact() }
      expect_identical(shiny::isolate(state$pending_interaction$type), "question")
      expect_identical(.flow_leaf(owner)@status, "pending")
      if (identical(value, "dismiss")) .clear_interactions(state) else .resolve_pending(state, value)
      .flow_pump(session, owner)
      .flow_leaf(owner)@status
    }
    expect_identical(answer("Don't send"), "ok")
    expect_match(.flow_record(dir, "messages"), "Not sent", fixed = TRUE)
    expect_identical(answer("dismiss"), "ok")
    expect_identical(answer("Send it to the model"), "ok")
    expect_match(.flow_record(dir, "messages"), "thanks", fixed = TRUE)
  })
})

test_that("a typeahead local command is an exchange under history", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  dir <- withr::local_tempdir()
  client <- .flow_client("http://127.0.0.1:1/v1")
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client,
                                             history = .flow_opts(dir))
  }, {
    session$flushReact()
    owner <- .history_owner(session)
    defs <- .slash_command_defs(local_echo = TRUE)
    expect_true(isTRUE(Filter(function(d) identical(d$name, "help"), defs)[[1]]$echo))
    session$setInputs(chat_slash_command = list(command = "help", userText = "", echo = TRUE,
                                                client_message_id = "s1"))
    .flow_pump(session, owner)
    expect_identical(.flow_leaf(owner)@status, "ok")
    expect_identical(.flow_leaf(owner)@input@segments[[1]]$content, "/help")
    expect_match(.flow_record(dir, "messages"), "Slash commands", fixed = TRUE)
  })
})

test_that("history restore: current prompt back, legacy fallback only on open, state reset per conversation", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  client <- .flow_client("http://127.0.0.1:1/v1")
  chat <- client$chat; cwd <- client$settings$cwd
  state <- shiny::reactiveValues(session_id = "x", iteration = 7L,
                                 compaction_ctrl = CompactionController$new(),
                                 resource_state = ContentReplacementState$new(),
                                 budget_tracker = BudgetTracker$new())
  old <- ellmer::chat_anthropic(model = "claude-sonnet-4-6")
  old$set_turns(list(ellmer::Turn("user", "first"), ellmer::Turn("assistant", "log answer"),
                     ellmer::Turn("user", "second"), ellmer::Turn("assistant", "log 2")))
  sid <- save_session(old, cwd)
  legacy <- list(codeagent_session_id = sid)
  parent <- list(ellmer::Turn("user", "first"), ellmer::Turn("assistant", "shown answer"))

  # Edit / Retry of a legacy record: the owner's parent context is kept
  chat$set_turns(parent); chat$set_system_prompt("RECORDED OLD PROMPT")
  .history_restore_values(legacy, chat, client$settings, state, cwd,
                          operation = "resubmit", other_conversation = FALSE,
                          prompt = "LIVE PROMPT")
  expect_identical(chat$get_turns()[[2]]@text, "shown answer")
  expect_identical(chat$get_system_prompt(), "LIVE PROMPT")
  expect_identical(shiny::isolate(state$iteration), 7L)        # same conversation
  .history_restore_values(legacy, chat, client$settings, state, cwd,
                          operation = "navigate", other_conversation = FALSE)
  expect_length(chat$get_turns(), 2L)

  # opening it: the model continues from the session log; another
  # conversation resets the per-conversation state
  # (a branch switch is logged as a rewind, so open a log that has none)
  sid2 <- save_session(old, cwd)
  .history_restore_values(list(codeagent_session_id = sid2), chat, client$settings, state, cwd,
                          operation = "open", other_conversation = TRUE)
  expect_identical(chat$get_turns()[[4]]@text, "log 2")
  expect_identical(shiny::isolate(state$iteration), 0L)
  expect_identical(shiny::isolate(state$session_id), sid2)
})

test_that("the restore operation is read from the owner's phase", {
  fake <- function(phases) {
    o <- new.env(); o$.__enclos_env__ <- new.env()
    o$.__enclos_env__$private <- list(phases = phases); o
  }
  expect_identical(.history_operation(fake(list(staging = list(node_id = "n")))), "resubmit")
  expect_identical(.history_operation(fake(list(replaying = TRUE))), "navigate")
  expect_identical(.history_operation(fake(list(restoring_values = new.env()))), "open")
  expect_identical(.history_operation(NULL), "open")
})

test_that("a shield keeps a host title function, given turns without reminders", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  client <- .flow_client("http://127.0.0.1:1/v1", shield = .flow_shield("redact"))
  seen <- NULL
  opts <- shinychat::history_options(restore_mode = "none", scope = "u1", store = "memory",
                                     title = function(turns) {
                                       seen <<- turns
                                       paste("S1 |", ellmer::contents_replay(turns[[1]])@text)
                                     })
  shiny::testServer(function(input, output, session)
    expect_no_warning(codeagent_server(input, output, session, client, history = opts)), {
    session$flushReact()
    fn <- .history_owner(session)$.__enclos_env__$private$title_option
    expect_true(is.function(fn))
    rec <- lapply(list(
      ellmer::Turn("user", list(ellmer::ContentText("first question"),
                                ellmer::ContentText("<system-reminder>\nctx\n</system-reminder>"))),
      ellmer::Turn("assistant", "answer")), ellmer::contents_record)
    expect_identical(fn(rec), "S1 | first question")
    expect_length(ellmer::contents_replay(seen[[1]])@contents, 1L)
    # an older turn (reminder concatenated to the text): stripped as well
    old <- list(ellmer::contents_record(
      ellmer::Turn("user", "old question\n\n<system-reminder>\nctx\n</system-reminder>")))
    expect_identical(fn(old), "S1 | old question")
  })
})

# A host title under a shield: the title it returns passes the output gate.
.flow_title_run <- function(title_fn, question = "how is the patient?") {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  web <- .sse_model("Patient SUBJECT003 is fine.")
  dir <- withr::local_tempdir()
  client <- .flow_client(web$url("/v1"), shield = .flow_shield("redact"))
  opts <- shinychat::history_options(restore_mode = "none", scope = "u1", title = title_fn,
                                     store = shinychat::FileConversationStore$new(dir = dir))
  got <- new.env()   # testServer evaluates its block in its own environment
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client, history = opts)
  }, {
    session$flushReact()
    owner <- .history_owner(session)
    .flow_send(session, owner, question)
    for (i in 1:50) { later::run_now(0.02); session$flushReact() }
    # the conversation list the browser is sent
    got$listed <- as.character(jsonlite::toJSON(
      owner$.__enclos_env__$private$list_records(), auto_unbox = TRUE))
  })
  out <- list(listed = got$listed)
  f <- list.files(dir, pattern = "^record\\.json$", recursive = TRUE, full.names = TRUE)
  out$stored <- vapply(f, function(x) as.character(
    jsonlite::fromJSON(x, simplifyVector = FALSE)$title %||% ""), "", USE.NAMES = FALSE)
  out$title <- out$stored[[1]]
  out
}

test_that("a shield: a host title with a protected value falls back to the first user message", {
  out <- .flow_title_run(function(turns) {
    reply <- ellmer::contents_replay(turns[[length(turns)]])@text
    paste("About", regmatches(reply, regexpr("SUBJECT[0-9]+", reply)))
  })
  expect_identical(out$title, "how is the patient?")
  expect_false(any(grepl("SUBJECT003", c(out$title, out$stored, out$listed), fixed = TRUE)))
  expect_true("how is the patient?" %in% out$stored)
  expect_match(out$listed, "how is the patient?", fixed = TRUE)
})

test_that("a shield: a LiveTFLAI-style host title passes unchanged", {
  out <- .flow_title_run(function(turns)
    paste("STUDY01 |", ellmer::contents_replay(turns[[1]])@text))
  expect_identical(out$title, "STUDY01 | how is the patient?")
  expect_true("STUDY01 | how is the patient?" %in% out$stored)
})

test_that("a shield: a failing host title function is handled as shinychat does", {
  expect_warning(out <- .flow_title_run(function(turns) stop("no title")),
                 "Title generation failed")
  expect_false(any(grepl("no title", c(out$title, out$stored), fixed = TRUE)))
})

test_that(".history_title_fn leaves titles alone without a shield", {
  fn <- .history_title_fn(function(turns) "About SUBJECT003")
  expect_identical(fn(list(ellmer::contents_record(ellmer::Turn("user", "q")))),
                   "About SUBJECT003")
  long <- paste(rep("word", 30), collapse = " ")
  fb <- .history_fallback_title(list(ellmer::contents_record(ellmer::Turn("user", long))))
  expect_identical(nchar(fb), 50L)
  expect_match(fb, "\\.\\.\\.$")
})

test_that("a shield turns an automatic title off", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  client <- .flow_client("http://127.0.0.1:1/v1", shield = .flow_shield("redact"))
  opts <- shinychat::history_options(restore_mode = "none", scope = "u1", store = "memory",
                                     title = "auto")
  shiny::testServer(function(input, output, session)
    codeagent_server(input, output, session, client, history = opts), {
    session$flushReact()
    expect_null(.history_owner(session)$.__enclos_env__$private$title_option)
  })
})

test_that("without a shinychat history the chat UI is released", {
  sent <- list()
  session <- list(sendCustomMessage = function(type, msg) sent[[length(sent) + 1L]] <<- list(type, msg),
                  ns = function(x) x)
  .history_release_composer(session)
  expect_identical(sent[[1]][[1]], "shinyChatMessage")
  expect_identical(sent[[1]][[2]]$action$type, "history_update")
  expect_false(sent[[1]][[2]]$action$enabled)
})

# A model that calls the host tool Boom first, then answers once the tool
# result (an error) is in the request.
.boom_model <- function() {
  app <- webfakes::new_app()
  app$post("/v1/chat/completions", function(req, res) {
    body <- rawToChar(req$.body)
    chunk <- function(delta, finish = NULL) paste0("data: ", jsonlite::toJSON(list(
      id = "c1", object = "chat.completion.chunk", created = 1L, model = "m",
      choices = list(list(index = 0L, delta = delta, finish_reason = finish))),
      auto_unbox = TRUE, null = "null"), "\n\n")
    out <- if (grepl('"role":"tool"', body, fixed = TRUE)) {
      paste0(chunk(list(role = "assistant", content = "The tool failed; here is the answer.")),
             chunk(setNames(list(), character()), "stop"))
    } else {
      paste0(chunk(list(role = "assistant", tool_calls = list(list(index = 0L, id = "call_1",
               type = "function", `function` = list(name = "Boom", arguments = "{\"n\":1}"))))),
             chunk(setNames(list(), character()), "tool_calls"))
    }
    res$set_header("Content-Type", "text/event-stream")$send(paste0(out, "data: [DONE]\n\n"))
  })
  webfakes::new_app_process(app)
}

.boom_tool <- function() ellmer::tool(function(n) stop("Boom exploded on SUBJECT004"),
  name = "Boom", description = "Always fails.", arguments = list(n = ellmer::type_integer("n")))

for (shielded in c(FALSE, TRUE)) local({
  shielded <- shielded
  test_that(paste("a throwing host tool ends its turn and is saved and restored",
                  if (shielded) "(Data Shield: its message stays off the display)" else ""), {
    home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
    web <- .boom_model()
    dir <- withr::local_tempdir()
    client <- .flow_client(web$url("/v1"), shield = if (shielded) .flow_shield("redact"))
    conv <- NULL
    shiny::testServer(function(input, output, session) {
      session$userData$srv <- codeagent_server(input, output, session, client,
        history = .flow_opts(dir), tools = list(.boom_tool()), tool_meta = list(Boom = "read"))
    }, {
      session$flushReact()
      # deferred setup (onFlushed) registers the host tool
      for (i in 1:20) { later::run_now(0.02); session$flushReact() }
      owner <- .history_owner(session)
      suppressWarnings(.flow_send(session, owner, "please boom"))
      expect_identical(.flow_leaf(owner)@status, "ok")
      expect_identical(.flow_leaf(owner)@checkpoint, "valid")
      expect_true("Boom" %in% names(client$chat$get_tools()))
      shown <- .flow_record(dir, "messages")
      expect_match(shown, "here is the answer", fixed = TRUE)
      if (shielded) expect_false(grepl("SUBJECT004", shown, fixed = TRUE))
      suppressWarnings(.flow_send(session, owner, "again"))
      expect_identical(.flow_leaf(owner)@checkpoint, "valid")
      conv <<- shiny::isolate(owner$conversation_id())
    })
    # a reload: a new session opens the saved conversation
    client2 <- .flow_client(web$url("/v1"), shield = if (shielded) .flow_shield("redact"))
    shiny::testServer(function(input, output, session) {
      codeagent_server(input, output, session, client2, history = .flow_opts(dir),
                       tools = list(.boom_tool()), tool_meta = list(Boom = "read"))
    }, {
      session$flushReact()
      owner <- .history_owner(session)
      owner$switch_to(conv)
      for (i in 1:20) { later::run_now(0.02); session$flushReact() }
      roles <- vapply(client2$chat$get_turns(), function(t) t@role, "")
      expect_true(length(roles) >= 4L)
      results <- unlist(lapply(client2$chat$get_turns(), function(t)
        Filter(function(x) S7::S7_inherits(x, ellmer::ContentToolResult), t@contents)))
      expect_true(length(results) >= 1L)              # the failed tool call came back
    })
  })
})

test_that("a concluded exchange is settled at once, also when the page already closed", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  web <- .sse_model("done")
  dir <- withr::local_tempdir()
  client <- .flow_client(web$url("/v1"))
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client,
                                             history = .flow_opts(dir))
  }, {
    session$flushReact()
    owner <- .history_owner(session)
    .flow_send(session, owner, "hello")
    leaf <- owner$record@active_leaf
    expect_identical(.flow_leaf(owner)@checkpoint, "valid")
    disk_checkpoint <- function() {
      f <- list.files(dir, "^record\\.json$", recursive = TRUE, full.names = TRUE)
      jsonlite::fromJSON(f, simplifyVector = FALSE)$nodes[[leaf]]$checkpoint
    }
    # the state a page closed right after the reply used to leave: candidate
    rec <- owner$record
    rec@nodes[[leaf]]@checkpoint <- "candidate"
    owner$record <- rec
    receipt <- list(owner = owner, exchange_id = leaf)
    # page already gone: the record part of the settlement, straight to the store
    closed <- list(isClosed = function() TRUE)
    expect_true(.history_settle_now(closed, receipt))
    expect_identical(.flow_leaf(owner)@checkpoint, "valid")
    expect_identical(disk_checkpoint(), "valid")
    expect_match(.flow_record(dir, "state"), "codeagent_session_id", fixed = TRUE)
    # page still open: the owner's own settlement
    rec <- owner$record; rec@nodes[[leaf]]@checkpoint <- "candidate"; owner$record <- rec
    expect_true(.history_settle_now(session, receipt))
    expect_identical(.flow_leaf(owner)@checkpoint, "valid")
    # nothing to settle
    expect_false(.history_settle_now(session, receipt))
    expect_false(.history_settle_now(session, list(owner = owner, exchange_id = NULL)))
  })
})

test_that("an exchange whose page closed before its stream ended is concluded and settled", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  dir <- withr::local_tempdir()
  client <- .flow_client("http://127.0.0.1:1/v1")
  shiny::testServer(function(input, output, session) {
    codeagent_server(input, output, session, client, history = .flow_opts(dir))
  }, {
    session$flushReact()
    owner <- .history_owner(session)
    # admitted and bound, the reply shown, then the page went away: the
    # receipt is no longer current, so shinychat would leave it pending
    owner$admit_wire_input(list(text = "hi", client_message_id = "m1"), function(a) list("hi"))
    receipt <- owner$bind_stream(client$chat, source = "input")
    client$chat$set_turns(list(ellmer::Turn("user", "hi"), ellmer::Turn("assistant", "hello")))
    closed <- list(isClosed = function() TRUE)
    expect_false(.history_conclude_closed(session, receipt))      # page still open: not ours
    expect_true(.history_conclude_closed(closed, receipt))
    expect_identical(.flow_leaf(owner)@status, "ok")
    expect_true(.history_settle_now(closed, receipt))
    expect_identical(.flow_leaf(owner)@checkpoint, "valid")
    f <- list.files(dir, "^record\\.json$", recursive = TRUE, full.names = TRUE)
    node <- jsonlite::fromJSON(f, simplifyVector = FALSE)$nodes[[owner$record@active_leaf]]
    expect_identical(node$status, "ok"); expect_identical(node$checkpoint, "valid")
    expect_false(.history_conclude_closed(closed, receipt))       # already concluded
  })
})

test_that("a failed history write is reported in the server log with its cause", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  dir <- withr::local_tempdir()
  client <- .flow_client("http://127.0.0.1:1/v1")
  shiny::testServer(function(input, output, session) {
    codeagent_server(input, output, session, client, history = .flow_opts(dir))
  }, {
    session$flushReact()
    owner <- .history_owner(session)
    owner$admit_wire_input(list(text = "hi", client_message_id = "m1"), function(a) list("hi"))
    receipt <- owner$bind_stream(client$chat, source = "input")
    client$chat$set_turns(list(ellmer::Turn("user", "hi"), ellmer::Turn("assistant", "hello")))
    closed <- list(isClosed = function() TRUE)
    priv <- owner$.__enclos_env__$private
    real_store <- priv$store
    broken <- list(put = function(partition, record) stop("disk full (test)"),
                   get = real_store$get, list = real_store$list)
    priv$store <- broken
    on.exit(priv$store <- real_store, add = TRUE)
    expect_warning(.history_conclude_closed(closed, receipt), "could not save the exchange.*disk full")
    # the owner concluded it in memory before its write failed; the settle
    # below writes the whole record again
    expect_identical(.flow_leaf(owner)@status, "ok")
    expect_warning(res <- .history_settle_now(closed, receipt),
                   "could not settle the exchange.*stays a candidate.*disk full")
    expect_false(res)
    expect_identical(.flow_leaf(owner)@checkpoint, "candidate")   # not claimed valid
    priv$store <- real_store
    expect_true(.history_settle_now(closed, receipt))
    f <- list.files(dir, "^record\\.json$", recursive = TRUE, full.names = TRUE)
    node <- jsonlite::fromJSON(f, simplifyVector = FALSE)$nodes[[owner$record@active_leaf]]
    expect_identical(c(node$status, node$checkpoint), c("ok", "valid"))
  })
})

test_that("the input stays gated until the history owner made its first decision", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  dir <- withr::local_tempdir()
  client <- .flow_client("http://127.0.0.1:1/v1")
  opts <- shinychat::history_options(restore_mode = "browser", title = NULL, scope = "u1",
                                     store = shinychat::FileConversationStore$new(dir = dir))
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client, history = opts)
  }, {
    state <- session$userData$srv$state
    session$flushReact()
    # browser restore: the decision waits for the browser's stored id
    expect_false(shiny::isolate(state$history_ready))
    session$setInputs(chat_history_current_id = "")
    session$flushReact()
    expect_true(shiny::isolate(state$history_ready))
  })
  # no shinychat history: never gated by it
  client2 <- .flow_client("http://127.0.0.1:1/v1")
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client2)
  }, {
    session$flushReact()
    expect_true(is.na(shiny::isolate(session$userData$srv$state$history_ready)))
  })
})

test_that("agent.js starts with the input locked until the server unlocks it", {
  js <- paste(readLines(system.file("www", "agent.js", package = "codeagent")), collapse = "\n")
  expect_match(js, "var caInputBusy = true;", fixed = TRUE)
  expect_match(js, "MutationObserver", fixed = TRUE)
  expect_match(js, "caInputBusy = !!(msg && msg.busy);", fixed = TRUE)
})
