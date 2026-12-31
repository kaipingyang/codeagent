# Embedding codeagent in a host Shiny app (R/embed.R).

.embed_client <- function(...) {
  chat <- ellmer::chat_openai_compatible(
    base_url = "http://127.0.0.1:1", model = "m", credentials = function() "k")
  codeagent_client(chat, register_tools = FALSE, cwd = withr::local_tempdir(.local_envir = parent.frame(2)), ...)
}

test_that("codeagent_chat_ui is the chat the server modules address", {
  html <- as.character(codeagent_chat_ui(greeting = "Hello host", placeholder = "Ask"))
  expect_match(html, 'id="chat"')
  expect_match(html, "ca_interaction_ui")
  expect_match(html, "Hello host")
  expect_match(html, "Ask")
  expect_match(as.character(codeagent_chat_ui(id = "other")), 'id="chat"')  # id is fixed
  # fills its container (shinychat alone caps it at 760px); a host can cap it again
  expect_match(html, "--_chat-width:100%", fixed = TRUE)
  expect_match(as.character(codeagent_chat_ui(width = "760px")), "--_chat-width:760px", fixed = TRUE)
})

test_that("codeagent_canvas_ui holds the canvas container and refresh button", {
  html <- as.character(codeagent_canvas_ui())
  expect_match(html, .GENUI_CANVAS_ID, fixed = TRUE)
  expect_match(html, "ca_genui_refresh")
  expect_error(codeagent_canvas_ui(list()), "canvas_options")
})

test_that("codeagent_head_assets returns codeagent's head tags", {
  html <- htmltools::renderTags(codeagent_head_assets())$head
  expect_match(html, "codeagent-www/agent.js", fixed = TRUE)
})

test_that("host tools need a declared capability", {
  t <- ellmer::tool(function() "x", name = "HostPing", description = "d", arguments = list())
  expect_error(.check_host_tools(list(t), list()), "HostPing")
  expect_error(.check_host_tools(list("nope"), list()), "ellmer::tool")
  expect_true(.check_host_tools(list(t), list(HostPing = "read")))
})

test_that("codeagent_server registers selected built-ins and host tools after the first flush", {
  host <- ellmer::tool(function() ellmer::ContentToolResult(value = list(a = 1, b = "x")),
                       name = "HostInfo", description = "d", arguments = list())
  client <- .embed_client(tools = c("Read", "AskUserQuestion", "AskUserForm"), permission_mode = "plan")
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client,
                                             tools = list(host), tool_meta = list(HostInfo = "read"))
  }, {
    srv <- session$userData$srv
    expect_true(shiny::isolate(srv$state$initializing))
    session$flushReact()
    expect_false(shiny::isolate(srv$state$initializing))
    tools <- names(client$chat$get_tools())
    expect_setequal(tools, c("Read", "AskUserQuestion", "AskUserForm", "HostInfo"))
    expect_s3_class(srv$stream_task, "ExtendedTask")
    expect_true(is.function(srv$settings$shiny_ask_form_fn))
    out <- S7::S7_data(client$chat$get_tools()$HostInfo)()
    expect_type(out@value, "character")      # normalized for the provider
  })
})

test_that("codeagent_server validates its inputs", {
  client <- .embed_client()
  expect_error(codeagent_server(NULL, NULL, NULL, list()), "CodeagentClient")
  expect_error(codeagent_server(NULL, NULL, NULL, client, canvas = list()), "canvas_options")
})

test_that("setting_sources = \"project\" keeps user-level files out of the prompt", {
  home <- withr::local_tempdir()
  dir.create(file.path(home, ".claude"))
  writeLines("PERSONAL_MARKER", file.path(home, ".claude", "CLAUDE.md"))
  cwd <- withr::local_tempdir()
  writeLines("HOST_MARKER", file.path(cwd, "CLAUDE.md"))
  withr::local_envvar(HOME = home)
  expect_match(load_settings(cwd)$claude_md, "PERSONAL_MARKER")
  s <- load_settings(cwd, setting_sources = "project")
  expect_false(grepl("PERSONAL_MARKER", s$claude_md))
  expect_match(s$claude_md, "HOST_MARKER")
  chat <- ellmer::chat_openai_compatible(base_url = "http://127.0.0.1:1", model = "m", credentials = function() "k")
  client <- codeagent_client(chat, cwd = cwd, register_tools = FALSE, setting_sources = "project")
  expect_false(grepl("PERSONAL_MARKER", client$chat$get_system_prompt()))
  expect_error(codeagent_client(chat, cwd = cwd, register_tools = FALSE, setting_sources = "local"), "setting_sources")
  expect_null(load_settings(cwd, setting_sources = character(0))$claude_md)
  # a user settings.json is skipped too
  withr::local_envvar(CODEAGENT_HOME = file.path(home, "cahome"))
  dir.create(file.path(home, "cahome"))
  writeLines('{"max_turns": 7}', file.path(home, "cahome", "settings.json"))
  expect_equal(load_settings(cwd)$max_turns, 7)
  expect_false(identical(load_settings(cwd, setting_sources = "project")$max_turns, 7))
})

test_that("a canvas with a tools= selection that leaves out genui warns", {
  expect_true(.tool_spec_allows_genui(NULL))
  client <- .embed_client(tools = c("Read"))
  expect_false(.tool_spec_allows_genui(client$settings$tools_spec))
  client2 <- .embed_client(tools = c("Read", "genui"))
  expect_true(.tool_spec_allows_genui(client2$settings$tools_spec))
  expect_warning(
    shiny::testServer(function(input, output, session) {
      codeagent_server(input, output, session, client, canvas = canvas_options())
    }, {}),
    "genui")
})

test_that("tool_meta values and host tool names are validated up front", {
  t <- ellmer::tool(function() "x", name = "HostPing", description = "d", arguments = list())
  expect_error(.check_host_tools(list(t), list(HostPing = "readonly")), "invalid for: HostPing")
  expect_error(.check_host_tools(list(t), list(HostPing = c("read", "write"))), "invalid")
  clash <- ellmer::tool(function() "x", name = "Read", description = "d", arguments = list())
  expect_error(.check_host_tools(list(clash), list(Read = "read")), "clash")
})

test_that("host tools go through the normal setup: disallowed_tools can remove them", {
  host <- ellmer::tool(function() "x", name = "HostDrop", description = "d", arguments = list())
  client <- .embed_client(tools = c("Read"), disallowed_tools = "HostDrop")
  shiny::testServer(function(input, output, session) {
    codeagent_server(input, output, session, client,
                     tools = list(host), tool_meta = list(HostDrop = "read"))
  }, {
    session$flushReact()
    expect_false("HostDrop" %in% names(client$chat$get_tools()))
    expect_true("Read" %in% names(client$chat$get_tools()))
  })
})

test_that("a tool-setup failure fails closed", {
  client <- .embed_client(tools = c("Read"))
  testthat::local_mocked_bindings(.register_all_tools = function(...) stop("boom"))
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client)
  }, {
    session$flushReact()
    expect_length(client$chat$get_tools(), 0)
    expect_true(shiny::isolate(session$userData$srv$state$initializing))
    expect_match(shiny::isolate(session$userData$srv$state$init_step), "boom")
  })
})

test_that("a client serving an open session cannot be bound to a second one", {
  client <- .embed_client()
  attr(client$chat, "codeagent_server_session") <- list(isClosed = function() FALSE)
  expect_error(
    shiny::testServer(function(input, output, session) {
      codeagent_server(input, output, session, client)
    }, {}),
    "already serving another open Shiny session")
  attr(client$chat, "codeagent_server_session") <- list(isClosed = function() TRUE)
  expect_no_error(shiny::testServer(function(input, output, session) {
    codeagent_server(input, output, session, client)
  }, {}))
})

test_that("codeagent_sessions_ui holds the session list and its buttons", {
  html <- as.character(codeagent_sessions_ui())
  expect_match(html, "session_list_ui")
  expect_match(html, "new_session")
  expect_match(html, "delete_session_btn")
  expect_match(html, "History")
  expect_false(grepl("<h6", as.character(codeagent_sessions_ui(title = NULL))))
})

test_that("codeagent_server(sessions = TRUE) lists, restores and starts conversations", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  client <- .embed_client(permission_mode = "plan")
  cwd <- client$settings$cwd
  # an earlier conversation of this workspace
  old <- ellmer::chat_openai_compatible(base_url = "http://127.0.0.1:1", model = "m", credentials = function() "k")
  old$set_turns(list(ellmer::Turn("user", "earlier question"), ellmer::Turn("assistant", "earlier answer")))
  sid <- save_session(old, cwd = cwd)
  expect_error(shiny::testServer(function(input, output, session)
    codeagent_server(input, output, session, client, sessions = NA), {}), "sessions")
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client, sessions = TRUE)
  }, {
    srv <- session$userData$srv
    session$flushReact()
    expect_match(output$session_list_ui$html, "earlier question")
    expect_match(output$session_list_ui$html, sid, fixed = TRUE)
    expect_length(client$chat$get_turns(), 0L)               # a page opens on a new conversation
    session$setInputs(ca_load_session = sid)
    expect_length(client$chat$get_turns(), 2L)
    expect_identical(shiny::isolate(srv$state$session_id), sid)
    session$setInputs(new_session = 1)
    expect_length(client$chat$get_turns(), 0L)
    expect_false(identical(shiny::isolate(srv$state$session_id), sid))
    session$setInputs(ca_load_session = "../../etc/passwd")  # not a session id
    expect_length(client$chat$get_turns(), 0L)
  })
})

test_that("codeagent_server without sessions serves no session list", {
  client <- .embed_client()
  shiny::testServer(function(input, output, session) codeagent_server(input, output, session, client), {
    session$flushReact()
    expect_error(output$session_list_ui)
  })
})

test_that("a host tool's own card survives save and restore (replay keeps extra$display)", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  cwd <- withr::local_tempdir()
  ch <- ellmer::chat_openai_compatible(base_url = "http://127.0.0.1:1", model = "m", credentials = function() "k")
  req <- ellmer::ContentToolRequest(id = "c1", name = "HostTFL", arguments = list(key = "t_dm"))
  res <- ellmer::ContentToolResult(value = "{\"key\":\"t_dm\"}", request = req,
    extra = list(display = list(title = "t_dm: Demographics",
                                html = htmltools::div(htmltools::tags$iframe(src = "out/t_dm.html")))))
  ch$set_turns(list(ellmer::Turn("user", "go"), ellmer::Turn("assistant", list(req)),
                    ellmer::Turn("user", list(res)), ellmer::Turn("assistant", "done")))
  sid <- save_session(ch, cwd = cwd)
  ch2 <- ellmer::chat_openai_compatible(base_url = "http://127.0.0.1:1", model = "m", credentials = function() "k")
  restore_session_into_chat(ch2, session_id = sid, cwd = cwd)
  restored <- ch2$get_turns()[[3]]@contents[[1]]
  adapted <- .adapt_tool_result(restored)
  html <- paste(as.character(adapted@extra$display$html), collapse = "")
  expect_match(html, "out/t_dm.html", fixed = TRUE)
  expect_match(as.character(adapted@extra$display$title), "t_dm: Demographics")
  # a result without a host card still gets codeagent's own presentation
  plain <- .adapt_tool_result(ellmer::ContentToolResult(value = "hello", request = req))
  expect_false(grepl("iframe", paste(as.character(plain@extra$display$html), collapse = "")))
})

# shinychat history backend ----------------------------------------------------
# codeagent's own turn loop drives shinychat's history owner
# (R/history_shinychat.R); the internals are pinned in test-shinychat-contract.R.

.hist_opts <- function(store_dir, ...) {
  shinychat::history_options(restore_mode = "none", title = NULL, scope = "u1",
                             store = shinychat::FileConversationStore$new(dir = store_dir), ...)
}

# Admit an input as the browser's composer does, then deliver it to the app.
.hist_send <- function(session, owner, text) {
  val <- owner$admit_wire_input(list(text = text, client_message_id = paste0("m", sample.int(1e6, 1))),
                                function(attachments) list(text))
  session$setInputs(chat_user_input = val)
  .hist_pump(session)
  invisible(val)
}
.hist_pump <- function(session, n = 80) {
  wait_until(flush = session$flushReact, timeout = max(2, n * 0.02), step = 0.02)
}
.hist_leaf <- function(owner) owner$record@nodes[[owner$record@active_leaf]]

test_that("codeagent_server validates history; the chat UI locks only for a history owner", {
  client <- .embed_client()
  expect_error(shiny::testServer(function(input, output, session)
    codeagent_server(input, output, session, client, history = "yes"), {}), "history")
  expect_match(as.character(codeagent_chat_ui()), "show-history=\"false\"", fixed = TRUE)
  expect_false(grepl("data-shinychat-history", as.character(codeagent_chat_ui()), fixed = TRUE))
  html <- as.character(codeagent_chat_ui(history = TRUE))
  expect_false(grepl("show-history", html, fixed = TRUE))
  expect_true(grepl("data-shinychat-history", html, fixed = TRUE))
})

test_that("shinychat history: a blocked turn concludes its exchange and saves codeagent's values", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  store_dir <- withr::local_tempdir()
  client <- .embed_client(permission_mode = "plan")
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(
      input, output, session, client, history = .hist_opts(store_dir),
      on_user_prompt = function(text) list(action = "block", message = "Stopped by the host."))
  }, {
    srv <- session$userData$srv
    session$flushReact()
    owner <- .sc_owner(session)
    expect_true(inherits(owner, "HistoryOwnerV2"))
    expect_identical(owner$get_client(), client$chat)     # the real Chat, no copy
    sid <- shiny::isolate(srv$state$session_id)
    .hist_send(session, owner, "hello")
    leaf <- .hist_leaf(owner)
    expect_identical(leaf@status, "ok")                    # concluded, not pending
    files <- list.files(store_dir, recursive = TRUE, full.names = TRUE)
    txt <- paste(unlist(lapply(files, readLines, warn = FALSE)), collapse = "\n")
    expect_true(grepl("Stopped by the host.", txt, fixed = TRUE))   # the shown message
    expect_true(grepl(sid, txt, fixed = TRUE))                       # codeagent session id
    expect_true(grepl("codeagent_history", txt, fixed = TRUE))
    # a second message is admitted (the exchange left a valid checkpoint)
    .hist_send(session, owner, "again")
    expect_identical(.hist_leaf(owner)@status, "ok")
    expect_length(Filter(function(n) !is.null(n@input), owner$record@nodes), 2L)
  })
})

test_that("shinychat history: a failed request is recorded as failed (Retry offered)", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  store_dir <- withr::local_tempdir()
  client <- .embed_client(permission_mode = "plan")     # its endpoint is unreachable
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client,
                                             history = .hist_opts(store_dir))
  }, {
    session$flushReact()
    owner <- .sc_owner(session)
    suppressWarnings(.hist_send(session, owner, "hello"))
    wait_until(function() !identical(.hist_leaf(owner)@status, "pending") &&
                 !.stream_is_running(session$userData$srv$stream_task),
               flush = session$flushReact, timeout = 15, step = 0.05)
    expect_identical(.hist_leaf(owner)@status, "error")   # Retry is offered
    expect_false(.stream_is_running(session$userData$srv$stream_task))
  })
})

test_that("history restore follows the node's values: session id, legacy records from the log", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  client <- .embed_client(permission_mode = "plan")
  chat <- client$chat; cwd <- client$settings$cwd
  state <- shiny::reactiveValues(session_id = "x")
  old <- ellmer::chat_anthropic(model = "claude-sonnet-4-6")
  old$set_turns(list(ellmer::Turn("user", "q <system-reminder>r</system-reminder>"),
                     ellmer::Turn("assistant", "raw answer")))
  sid <- save_session(old, cwd)
  # an earlier (presentation-copy) record: the model continues from the log
  chat$set_turns(list(ellmer::Turn("user", "q"), ellmer::Turn("assistant", "shown answer")))
  .history_restore_values(list(codeagent_session_id = sid), chat, client$settings, state, cwd)
  expect_identical(shiny::isolate(state$session_id), sid)
  expect_identical(chat$get_turns()[[2]]@text, "raw answer")
  # a current record: the owner's turns stay; a bad id gets a fresh session
  chat$set_turns(list(ellmer::Turn("user", "q"), ellmer::Turn("assistant", "owner answer")))
  .history_restore_values(list(codeagent_history = 2L, codeagent_session_id = "../x"),
                          chat, client$settings, state, cwd)
  expect_identical(chat$get_turns()[[2]]@text, "owner answer")
  expect_false(is.null(.validate_uuid(shiny::isolate(state$session_id))))
  expect_false(identical(shiny::isolate(state$session_id), sid))
})

test_that("a stopped turn loses its system-reminder so shinychat can continue from it", {
  chat <- ellmer::chat_anthropic(model = "claude-sonnet-4-6")
  chat$set_turns(list(ellmer::Turn("user", "go\n<system-reminder>ctx</system-reminder>"),
                      ellmer::Turn("assistant", "partial")))
  expect_true(.history_unremind_stopped_turn(chat))
  expect_identical(chat$get_turns()[[1]]@text, "go")
  expect_false(isTRUE(.history_unremind_stopped_turn(chat)))   # nothing left to remove
})

test_that("a stopped turn loses its system-reminder block (current form)", {
  chat <- ellmer::chat_anthropic(model = "claude-sonnet-4-6")
  chat$set_turns(list(
    ellmer::Turn("user", list(ellmer::ContentText("go"),
                              ellmer::ContentText("<system-reminder>ctx</system-reminder>"))),
    ellmer::Turn("assistant", "partial")))
  expect_true(.history_unremind_stopped_turn(chat))
  expect_identical(chat$get_turns()[[1]]@text, "go")
  expect_length(chat$get_turns()[[1]]@contents, 1L)
  expect_false(isTRUE(.history_unremind_stopped_turn(chat)))
})

test_that("a Data Shield turns an automatic model title off", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  sh <- DataShield$new(strategies = list(shield_egress()))
  client <- .embed_client(permission_mode = "plan", data_shield = sh)
  opts <- shinychat::history_options(restore_mode = "none", scope = "u1", store = "memory")
  expect_identical(opts$title, "auto")
  shiny::testServer(function(input, output, session)
    codeagent_server(input, output, session, client, history = opts), {
    session$flushReact()
    owner <- .sc_owner(session)
    expect_null(owner$.__enclos_env__$private$title_option)
  })
})

# Always allow / mode switch / on_restore ---------------------------------------

test_that("'Always allow this tool' approves now, the queued same-tool requests, and later ones", {
  client <- .embed_client(permission_mode = "default")
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client)
  }, {
    srv <- session$userData$srv
    session$flushReact()
    ask <- srv$settings$shiny_ask_fn
    got <- list()
    keep <- function(tag) function(v) got[[tag]] <<- v
    promises::then(ask("HostWrite", list(a = 1)), keep("first"))
    promises::then(ask("HostWrite", list(a = 2)), keep("queued"))
    promises::then(ask("OtherTool", list()), keep("other"))
    session$flushReact()
    expect_match(paste(output$ca_interaction_ui$html, collapse = ""), "ca_tool_allow_always")
    session$setInputs(ca_tool_allow_always = 1)
    wait_until(timeout = 2, step = 0.01)
    expect_true(isTRUE(got$first)); expect_true(isTRUE(got$queued))
    expect_null(got$other)                                   # another tool still asks
    expect_identical(shiny::isolate(srv$state$pending_interaction$payload$tool_name), "OtherTool")
    promises::then(ask("HostWrite", list(a = 3)), keep("later"))
    wait_until(timeout = 2, step = 0.01)
    expect_true(isTRUE(got$later))                           # no bar for it any more
  })
})

test_that("codeagent_mode_ui + codeagent_server(modes =) switch the session's permission mode", {
  modes <- c("Ask before changes" = "default", "Run without asking" = "bypass")
  html <- as.character(codeagent_mode_ui(modes))
  expect_match(html, "ca_perm_mode"); expect_match(html, "Run without asking")
  expect_error(codeagent_mode_ui(c(x = "plan")), "modes")
  client <- .embed_client(permission_mode = "default")
  shiny::testServer(function(input, output, session) codeagent_server(input, output, session, client, modes = modes), {
    session$flushReact()
    ctx <- .gate_ctx_for(client$chat)
    expect_identical(ctx$mode_env$mode, "default")
    session$setInputs(ca_perm_mode = "bypass")
    expect_identical(ctx$mode_env$mode, "bypass")
    session$setInputs(ca_perm_mode = "plan")                 # not offered: ignored
    expect_identical(ctx$mode_env$mode, "bypass")
    session$setInputs(ca_perm_mode = "default")
    expect_identical(ctx$mode_env$mode, "default")
  })
  expect_error(shiny::testServer(function(input, output, session)
    codeagent_server(input, output, session, .embed_client(), on_restore = "x"), {}), "on_restore")
})

test_that("on_restore runs after a conversation is opened from codeagent's list", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  client <- .embed_client(permission_mode = "plan")
  old <- ellmer::chat_openai_compatible(base_url = "http://127.0.0.1:1", model = "m", credentials = function() "k")
  old$set_turns(list(ellmer::Turn("user", "q"), ellmer::Turn("assistant", "a")))
  sid <- save_session(old, cwd = client$settings$cwd)
  seen <- NULL
  shiny::testServer(function(input, output, session)
    codeagent_server(input, output, session, client, history = "codeagent",
                     on_restore = function(chat) seen <<- length(chat$get_turns())), {
    session$flushReact()
    session$setInputs(ca_load_session = sid)
    expect_identical(seen, 2L)
  })
})

test_that("codeagent_server(on_user_prompt =) adds host context to a turn, or blocks it", {
  client <- .embed_client(tools = "Read")
  seen <- character()
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client, on_user_prompt = function(text) {
      seen <<- c(seen, text)
      if (identical(text, "stop")) list(action = "block", message = "Not now")
      else if (length(seen) == 1L) "Study keys: t_dm, t_ae"   # first turn only
    })
  }, {
    reg <- session$userData$srv$settings$hooks_registry
    expect_identical(reg$run_user_prompt_submit("demographics")$additional_context, "Study keys: t_dm, t_ae")
    expect_null(reg$run_user_prompt_submit("again")$additional_context)
    expect_identical(reg$run_user_prompt_submit("stop")$action, "block")
  })
  expect_identical(seen, c("demographics", "again", "stop"))
  expect_error(shiny::testServer(function(input, output, session)
    codeagent_server(input, output, session, .embed_client(), on_user_prompt = "x"), {}), "on_user_prompt")
})

test_that("codeagent_server(workspace =): a tool card opened in the chat opens its result tab", {
  client <- .embed_client()
  chat <- client$chat
  req <- ellmer::ContentToolRequest(id = "c1", name = "HostT", arguments = list(k = "v"))
  res <- ellmer::ContentToolResult(value = "{}", request = req,
    extra = list(display = list(title = "Card", html = htmltools::div("card")),
                 codeagent = list(result_id = "res_c1")))
  chat$set_turns(list(ellmer::Turn("user", "go"), ellmer::Turn("assistant", list(req)),
                      ellmer::Turn("user", list(res))))
  expect_error(shiny::testServer(function(input, output, session)
    codeagent_server(input, output, session, .embed_client(), workspace = list()), {}), "workspace")
  shiny::testServer(function(input, output, session) {
    session$userData$srv <- codeagent_server(input, output, session, client,
                                             workspace = workspace_options())
  }, {
    ws <- session$userData$srv$ws
    expect_s3_class(ws, "codeagent_workspace")
    session$setInputs(ca_tool_open = list(id = "res_c1", nonce = 1))
    session$setInputs(ca_tool_open = list(id = "res_c1", nonce = 2))
    expect_length(ws$tabs(), 1L)
    expect_identical(ws$tabs()[[1]]$kind, "result")
    expect_identical(ws$tabs()[[1]]$content_id, "res_c1")
    session$setInputs(ca_tool_open = list(id = "res_missing", nonce = 3))
    expect_length(ws$tabs(), 1L)
  })
})

test_that("empty_layout = 'center' marks the chat; empty_below goes under the input", {
  ui <- as.character(codeagent_chat_ui(empty_layout = "center", empty_below = htmltools::span(class = "suggestion", "Start")))
  expect_match(ui, "ca-chat-center", fixed = TRUE)
  expect_match(ui, '<div class="ca-chat-empty-below">\\s*<span class="suggestion">Start</span>')
  plain <- as.character(codeagent_chat_ui())
  expect_false(grepl("ca-chat-center", plain, fixed = TRUE))
  expect_false(grepl("ca-chat-empty-below", plain, fixed = TRUE))
  expect_error(codeagent_chat_ui(empty_layout = "middle"))
})
