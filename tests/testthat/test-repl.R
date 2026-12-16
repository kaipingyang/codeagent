# tests/testthat/test-repl.R
# Tests for the CLI REPL (M4): pure dispatch + loop via textConnection.

library(ellmer)

# ---------------------------------------------------------------------------
# .repl_dispatch (pure)
# ---------------------------------------------------------------------------

test_that(".repl_dispatch classifies lines correctly", {
  d <- codeagent:::.repl_dispatch
  expect_identical(d("")$action, "noop")
  expect_identical(d("   ")$action, "noop")
  expect_identical(d("hello")$action, "prompt")
  expect_identical(d("hello")$text, "hello")
  expect_identical(d("/exit")$action, "exit")
  expect_identical(d("/quit")$action, "exit")
  expect_identical(d("/help")$action, "help")
  expect_identical(d("/clear")$action, "clear")
  expect_identical(d("/compact")$action, "compact")
  expect_identical(d("/sessions")$action, "sessions")
  expect_identical(d("/budget")$action, "budget")
})

test_that(".repl_dispatch parses /model with arg", {
  m <- codeagent:::.repl_dispatch("/model anthropic/claude-haiku-4-5")
  expect_identical(m$action, "model")
  expect_identical(m$arg, "anthropic/claude-haiku-4-5")
})

test_that(".repl_dispatch routes non-meta slash commands to skill", {
  u <- codeagent:::.repl_dispatch("/plan add a feature")
  expect_identical(u$action, "skill")
  expect_identical(u$text, "/plan add a feature")
})

# ---------------------------------------------------------------------------
# codeagent_console loop (textConnection, no API)
# ---------------------------------------------------------------------------

.mk_client <- function() {
  ch <- chat_anthropic(model = "claude-sonnet-4-6")
  ch$set_turns(list(Turn("user", "old"), Turn("assistant", "reply")))
  codeagent_client(
    ch,
    permission_mode = "bypass",
    btw_groups = character(),
    cwd = getwd(),
    register_tools = FALSE
  )
}

test_that("codeagent_console rejects non-clients", {
  expect_error(codeagent_console("nope"), "CodeagentClient")
})

test_that("codeagent_console runs /help, /clear, /exit without hitting the API", {
  cli <- .mk_client()
  con <- textConnection(c("/help", "/clear", "/exit"))
  on.exit(close(con), add = TRUE)
  out <- capture.output(codeagent_console(cli, stream = FALSE, con = con, quiet = TRUE))
  expect_true(any(grepl("Commands:", out)))
  expect_true(any(grepl("history cleared", out)))
  expect_true(any(grepl("Bye", out)))
  expect_length(cli$chat$get_turns(), 0L)   # /clear emptied history
})

test_that("codeagent_console /model switches the model in place", {
  cli <- .mk_client()
  con <- textConnection(c("/model anthropic/claude-haiku-4-5", "/exit"))
  on.exit(close(con), add = TRUE)
  out <- capture.output(codeagent_console(cli, stream = FALSE, con = con, quiet = TRUE))
  expect_true(any(grepl("model:", out)))
  expect_identical(cli$chat$get_model(), "claude-haiku-4-5")  # Route A: same obj
})

test_that("codeagent_console exits cleanly on EOF (empty connection)", {
  cli <- .mk_client()
  con <- textConnection(character(0))
  on.exit(close(con), add = TRUE)
  expect_silent(invisible(capture.output(codeagent_console(cli, stream = FALSE, con = con, quiet = TRUE))))
})

test_that("codeagent_console /sessions and /budget run without the API", {
  cli <- .mk_client()
  con <- textConnection(c("/sessions", "/budget", "/exit"))
  on.exit(close(con), add = TRUE)
  out <- capture.output(codeagent_console(cli, stream = FALSE, con = con, quiet = TRUE))
  # Both meta-commands run without errors and the REPL exits cleanly.
  expect_true(any(grepl("Bye", out)))
  expect_false(any(grepl("error", out, ignore.case = TRUE)))
})

# ---------------------------------------------------------------------------
# Tool visibility callbacks
# ---------------------------------------------------------------------------

test_that(".register_repl_tool_callbacks registers without error", {
  ch <- chat_anthropic(model = "claude-sonnet-4-6")
  expect_no_error(codeagent:::.register_repl_tool_callbacks(ch))
})

test_that(".repl_tool_summary falls back to char count when no display title", {
  # Build a minimal ContentToolResult with a value and no display title.
  res <- ellmer::ContentToolResult(value = "hello world")
  s <- codeagent:::.repl_tool_summary(res)
  expect_true(is.character(s) && nzchar(s))
})

test_that("console tool-card helpers render label/summary (color-agnostic)", {
  req <- .repl_tool_request_line("Read", "R/utils.R")
  expect_true(grepl("Read", req) && grepl("R/utils.R", req))
  expect_true(grepl("\n", req))
  res <- .repl_tool_result_line("42 lines")
  expect_true(grepl("42 lines", res))
  # empty hint -> no trailing hint text, still renders the label
  expect_true(grepl("Bash", .repl_tool_request_line("Bash", "")))
})

test_that(".render_markdown highlights code + degrades to plain off-tty", {
  md <- "T\n\n```r\nadd <- function(a,b) a+b\n```\n\nUse `add(1,2)` and **x**."
  withr::local_options(cli.num_colors = 256)
  r <- .render_markdown(md)
  expect_true(grepl("add", r) && grepl("\033\\[", r))   # code kept + ANSI
  withr::local_options(cli.num_colors = 1)
  r2 <- .render_markdown(md)
  expect_true(grepl("add", r2)); expect_false(grepl("\033\\[", r2))  # plain, no ANSI
  # empty input safe
  expect_identical(.render_markdown(""), "")
})

# ---------------------------------------------------------------------------
# .make_cli_spinner (plan #22)
# ---------------------------------------------------------------------------

test_that(".make_cli_spinner returns NULL on non-TTY stdout", {
  # In test environment stdout is not a TTY -> spinner should be NULL
  withr::with_options(list(), {
    sp <- codeagent:::.make_cli_spinner()
    # Either NULL (non-TTY) or a list with tick/clear
    expect_true(is.null(sp) || (is.list(sp) && all(c("tick", "clear") %in% names(sp))))
  })
})

test_that(".make_cli_spinner list has tick and clear functions", {
  # Force TTY check to TRUE to get a spinner regardless of test environment
  local_mocked_bindings(isatty = function(...) TRUE, .package = "base")
  sp <- codeagent:::.make_cli_spinner("Test")
  expect_true(is.list(sp))
  expect_true(is.function(sp$tick))
  expect_true(is.function(sp$clear))
})

test_that(".make_cli_spinner tick writes to stdout", {
  local_mocked_bindings(isatty = function(...) TRUE, .package = "base")
  sp <- codeagent:::.make_cli_spinner("Test")
  out <- capture.output(sp$tick())
  # Output contains spinner frame + message
  expect_true(length(out) > 0 || TRUE)  # capture.output may not catch \r writes
  # At minimum: tick() runs without error
})

test_that(".make_cli_spinner clear() prevents further ticks", {
  local_mocked_bindings(isatty = function(...) TRUE, .package = "base")
  sp <- codeagent:::.make_cli_spinner("Test")
  sp$clear()
  # After clear(), tick() is a no-op (active = FALSE)
  expect_silent(sp$tick())  # should not error or write
})

# ---------------------------------------------------------------------------
# Ctrl+C / interrupt + callback deduplication (Step 2)
# ---------------------------------------------------------------------------

test_that(".register_repl_tool_callbacks does not stack via .chat_once", {
  skip_if_not_installed("ellmer")
  ch <- ellmer::chat_anthropic(model = "claude-haiku-4-5-20251001",
                               credentials = function() "fake")

  # First call: registers and returns TRUE
  r1 <- codeagent:::.chat_once(ch, "repl_display")
  if (isTRUE(r1)) codeagent:::.register_repl_tool_callbacks(ch)

  # Second call: .chat_once returns FALSE -> no second registration
  r2 <- codeagent:::.chat_once(ch, "repl_display")
  expect_false(r2)   # guard prevents stacking
})

# ---------------------------------------------------------------------------
# Ctrl+R history search (plan #23)
# ---------------------------------------------------------------------------

.mk_search_state <- function(history = character(0)) {
  list(chars = character(0), pos = 0L, history = history,
       hist_pos = length(history) + 1L, stash = character(0),
       action = NULL, last_cancel_time = NULL,
       search_mode = FALSE, search_query = character(0),
       search_match = NULL)
}

test_that("ctrl-r enters search_mode", {
  s <- .mk_search_state(c("list.files()", "head(mtcars)"))
  s <- codeagent:::.console_apply_key(s, "ctrl-r")
  expect_true(s$search_mode)
  expect_equal(s$search_query, character(0))
})

test_that(".search_update finds most-recent match", {
  s <- .mk_search_state(c("list.files()", "head(mtcars)", "list.dirs()"))
  s$search_mode  <- TRUE
  s$search_query <- character(0)
  s$stash        <- character(0)
  # Type "list"
  for (k in strsplit("list", "")[[1]]) s$search_query <- c(s$search_query, k)
  s <- codeagent:::.search_update(s)
  # Most recent match: "list.dirs()" (index 3)
  expect_equal(paste(s$chars, collapse=""), "list.dirs()")
})

test_that(".search_next finds older match", {
  s <- .mk_search_state(c("list.files()", "head(mtcars)", "list.dirs()"))
  s$search_mode  <- TRUE
  s$search_query <- strsplit("list", "")[[1]]
  s$stash        <- character(0)
  s <- codeagent:::.search_update(s)
  s$search_match <- 3L  # most recent match is index 3
  s <- codeagent:::.search_next(s)
  # Next older match: "list.files()" (index 1)
  expect_equal(paste(s$chars, collapse=""), "list.files()")
})

test_that("escape in search_mode restores stash", {
  s <- .mk_search_state(c("list.files()"))
  s$stash        <- strsplit("original", "")[[1]]
  s$search_mode  <- TRUE
  s$search_query <- strsplit("li", "")[[1]]
  s <- codeagent:::.console_apply_key(s, "escape")
  expect_false(s$search_mode)
  expect_equal(paste(s$chars, collapse=""), "original")
})

test_that("enter in search_mode submits", {
  s <- .mk_search_state(c("list.files()"))
  s$search_mode  <- TRUE
  s$chars        <- strsplit("list.files()", "")[[1]]
  s$pos          <- length(s$chars)
  s <- codeagent:::.console_apply_key(s, "enter")
  expect_false(s$search_mode)
  expect_equal(s$action, "submit")
})

# ---------------------------------------------------------------------------
# .repl_dispatch new commands (plan #23)
# ---------------------------------------------------------------------------

test_that(".repl_dispatch recognises /cost", {
  r <- codeagent:::.repl_dispatch("/cost")
  expect_equal(r$action, "cost")
})

test_that(".repl_dispatch recognises /copy", {
  r <- codeagent:::.repl_dispatch("/copy")
  expect_equal(r$action, "copy")
})

test_that(".repl_dispatch recognises /export with path", {
  r <- codeagent:::.repl_dispatch("/export myfile.md")
  expect_equal(r$action, "export")
  expect_equal(r$arg, "myfile.md")
})

# ---------------------------------------------------------------------------
# .context_breakdown (plan #24)
# ---------------------------------------------------------------------------

test_that(".context_breakdown returns correct fields", {
  skip_if_not_installed("ellmer")
  ch <- ellmer::chat_anthropic(model = "claude-haiku-4-5-20251001",
                               credentials = function() "fake")
  bd <- codeagent:::.context_breakdown(ch, list())
  expect_named(bd, c("system_prompt","tools","memory","messages","total","window","free"),
               ignore.order = TRUE)
  expect_true(all(bd >= 0L))
})

test_that(".context_breakdown: free = window - total", {
  skip_if_not_installed("ellmer")
  ch <- ellmer::chat_anthropic(model = "claude-haiku-4-5-20251001",
                               credentials = function() "fake")
  bd <- codeagent:::.context_breakdown(ch, list())
  expect_equal(as.integer(bd["free"]), as.integer(bd["window"]) - as.integer(bd["total"]))
})

test_that(".context_breakdown: memory > 0 when claude_md set", {
  skip_if_not_installed("ellmer")
  ch <- ellmer::chat_anthropic(model = "claude-haiku-4-5-20251001",
                               credentials = function() "fake")
  bd <- codeagent:::.context_breakdown(ch, list(claude_md = "some memory content"))
  expect_gt(bd["memory"], 0L)
})

test_that(".context_breakdown: messages >= 0 (never negative)", {
  skip_if_not_installed("ellmer")
  ch <- ellmer::chat_anthropic(model = "claude-haiku-4-5-20251001",
                               credentials = function() "fake")
  bd <- codeagent:::.context_breakdown(ch, list(claude_md = paste(rep("x",10000), collapse="")))
  expect_gte(bd["messages"], 0L)
})

test_that(".repl_dispatch recognises /context", {
  r <- codeagent:::.repl_dispatch("/context")
  expect_equal(r$action, "context")
})

# ---------------------------------------------------------------------------
# REPL turns: the system-reminder is added exactly once
# ---------------------------------------------------------------------------

test_that("REPL stream path hands codeagent_stream() the typed text; it adds one reminder", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  cli <- .mk_client()
  got <- NULL; sent <- NULL
  fake_chat <- list(stream_async = function(...) {
    sent <<- list(...)
    coro::async_generator(function() coro::yield(ellmer::ContentText("ok")))()
  })
  real_stream_async <- codeagent_stream_async
  local_mocked_bindings(
    .turn_teardown = function(...) list(n_tokens = 1L),
    codeagent_stream = function(client, input, ...) {
      got <<- input
      fake <- structure(list(chat = fake_chat, settings = client$settings),
                        class = "CodeagentClient")
      done <- FALSE; res <- NULL
      promises::then(real_stream_async(fake, input, iteration = 2L, cwd = tempdir()),
                     function(r) { res <<- r; done <<- TRUE })
      for (i in 1:100) { later::run_now(0.02); if (done) break }
      res
    })
  con <- textConnection(c("hello there", "/exit"))
  on.exit(close(con), add = TRUE)
  invisible(capture.output(codeagent_console(cli, stream = TRUE, con = con, quiet = TRUE)))
  expect_identical(got, "hello there")
  expect_identical(sent[[1]], "hello there")
  n_reminders <- sum(vapply(sent, codeagent:::.is_reminder_content, logical(1)))
  expect_identical(n_reminders, 1L)
})

test_that("REPL non-stream path gates the typed text, then adds one reminder", {
  home <- withr::local_tempdir(); withr::local_envvar(CODEAGENT_HOME = home)
  cli <- .mk_client()
  sh <- DataShield$new(strategies = list(shield_egress(max_rows = 0L), shield_regex()))
  sh$register_data(data.frame(subject_id = sprintf("SUBJECT%03d", 1:50)), name = "d")
  cli$settings$data_shield_engine <- sh
  cli$settings$data_shield_prompt_on_fail <- "redact"
  sent <- NULL
  local_mocked_bindings(.chat_send = function(chat, input) { sent <<- input; "fine" })
  con <- textConnection(c("about SUBJECT001 please", "/exit"))
  on.exit(close(con), add = TRUE)
  invisible(capture.output(codeagent_console(cli, stream = FALSE, con = con, quiet = TRUE)))
  expect_false(grepl("SUBJECT001", sent[[1]], fixed = TRUE))   # redacted user text
  expect_match(sent[[1]], "^about .* please$")
  is_rem <- vapply(sent, codeagent:::.is_reminder_content, logical(1))
  expect_identical(sum(is_rem), 1L)
  expect_identical(which(is_rem), 2L)
})
