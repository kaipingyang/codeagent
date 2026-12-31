#!/usr/bin/env Rscript
# Chrome E2E gate for shinychat history driven by codeagent's own turn loop.
#
# Needs the mock model (no network): from the source tree,
#   NODE=$(ls -d ~/.nvm/versions/node/v24.*/bin/node | sort -V | tail -1)
#   MOCK_PORT=18181 $NODE tools/dsh-compare/mock-llm.mjs &
# then, from outside the source tree,
#   Rscript --vanilla /path/to/codeagent/tests/e2e/verify-shinychat-history.R
#
# Environment (all optional):
#   CODEAGENT_E2E_LIBS     library paths (":"-separated) put first in every R
#                          process, e.g. a library holding a candidate shinychat
#   CODEAGENT_E2E_SRC      a codeagent work tree to devtools::load_all() instead
#                          of the installed package
#   CODEAGENT_E2E_MOCK_URL mock base URL (default http://127.0.0.1:18181/v1)
#   CODEAGENT_E2E_LAYOUTS  layouts to check (default "classic,page_chat,dsh")
#   CODEAGENT_E2E_WORK     where app directories and logs go (default tempdir())
#
# Per layout: the send box is not locked, a reply arrives, a second message
# works, Stop ends a running reply and the next message still sends, and a
# Data Shield block (a registered protected value typed into the composer)
# ends the turn without the value coming back and the next message sends; a
# host tool that throws ends its turn (saved and restored with history, its
# message kept off the page under a shield); a failed request (HTTP error at
# the start, transport error mid-stream) is shown once, as codeagent's
# message, never also as a notification. With history the page may also be
# closed the moment a reply is shown (saved, reopened, continued), and the R
# process may die mid-reply (the turn reopens as failed with Retry) or before a
# reply was settled (the reply is shown, the conversation continues),
# and a store that cannot be written is reported by a notification without its
# cause.
# With history (dsh) a reply interrupted by the dead process shows the hint
# "The last reply did not finish..." above the composer until Retry.
# With history (dsh) additionally: the reply is saved and restored on reload,
# Edit makes a branch (sibling navigation), Stop is followed by Retry.

`%||%` <- function(x, y) if (is.null(x) || !length(x)) y else x
fail <- function(...) stop(paste0(...), call. = FALSE)
assert <- function(ok, ...) if (!isTRUE(ok)) fail(...)

libs <- Sys.getenv("CODEAGENT_E2E_LIBS", "")
libs <- if (nzchar(libs)) path.expand(strsplit(libs, ":", fixed = TRUE)[[1]]) else character()
.libPaths(c(libs, .libPaths()))
src <- Sys.getenv("CODEAGENT_E2E_SRC", "")
mock_url <- Sys.getenv("CODEAGENT_E2E_MOCK_URL", "http://127.0.0.1:18181/v1")
layouts <- strsplit(Sys.getenv("CODEAGENT_E2E_LAYOUTS", "classic,page_chat,dsh"), ",")[[1]]

for (p in c("callr", "chromote", "httpuv"))
  assert(requireNamespace(p, quietly = TRUE), "Missing package: ", p)
if (!nzchar(src)) assert(requireNamespace("codeagent", quietly = TRUE), "Missing package: codeagent")
models <- tryCatch(readLines(paste0(mock_url, "/models"), warn = FALSE), error = function(e) "")
assert(any(grepl("mock-model", models)), "The mock model is not reachable at ", mock_url)
chromote::set_chrome_args(unique(c(chromote::default_chrome_args(),
                                   "--disable-dev-shm-usage", "--disable-background-networking")))

# --- the app ------------------------------------------------------------------

app_main <- function(port, layout, shield, libs, src, mock_url) {
  .libPaths(c(libs, .libPaths()))
  if (nzchar(src)) suppressMessages(devtools::load_all(src, quiet = TRUE))
  else library(codeagent)
  # a conversation left by a dead process counts as interrupted after this
  options(codeagent.history_stale_after = as.numeric(Sys.getenv("CODEAGENT_E2E_STALE_AFTER", "600")))
  dir.create("R", showWarnings = FALSE)
  writeLines(c("x <- 1:10", "mean(x)"), "R/demo.R")
  # One client per browser session (a Data Shield closes with its session).
  factory <- function(session) {
    chat <- ellmer::chat_openai_compatible(base_url = mock_url, model = "mock-model",
                                           credentials = function() "mock")
    sh <- NULL
    if (isTRUE(shield)) {
      sh <- DataShield$new(strategies = list(shield_egress(max_rows = 0L), shield_regex(),
                                             shield_prompt("block")))
      sh$register_data(data.frame(subject_id = sprintf("SUBJECT%03d", 1:50)), name = "d")
    }
    # A host tool that always throws (the mock calls it for "boom"); its
    # message names a protected value.
    chat$register_tool(ellmer::tool(
      function(n, `_intent` = NULL) stop("Boom exploded on SUBJECT004"),
      name = "Boom", description = "Always fails.",
      arguments = list(n = ellmer::type_integer("n"),
                       `_intent` = ellmer::type_string("why", required = FALSE))))
    codeagent_client(chat, permission_mode = "bypass", data_shield = sh, cwd = getwd())
  }
  register_tool_meta("Boom", "read")
  shiny::runApp(codeagent_app(client_factory = factory, ui_layout = layout), port = port,
                launch.browser = FALSE)
}

# `again`: restart the app of an earlier launch() on its port and directory
# (the same origin, so the browser reopens its conversation).
launch <- function(layout, shield, again = NULL) {
  root <- again$root %||% file.path(Sys.getenv("CODEAGENT_E2E_WORK", tempdir()),
                                    paste0("history-e2e-", layout, if (shield) "-shield"))
  if (is.null(again)) {
    unlink(root, recursive = TRUE)
    dir.create(file.path(root, "home"), recursive = TRUE)
  }
  log_file <- file.path(root, if (is.null(again)) "app.log" else "app-restart.log")
  port <- again$port %||% httpuv::randomPort()
  proc <- callr::r_bg(app_main,
    args = list(port = port, layout = layout, shield = shield, libs = libs,
                src = src, mock_url = mock_url),
    stdout = log_file, stderr = paste0(log_file, ".stderr"),
    env = c(callr::rcmd_safe_env(), HOME = file.path(root, "home"),
            CODEAGENT_HOME = file.path(root, "home", ".codeagent"),
            CODEAGENT_E2E_STALE_AFTER = "3"),
    supervise = TRUE, wd = root)
  deadline <- Sys.time() + 180
  repeat {
    if (!proc$is_alive())
      fail("App exited:\n", paste(tail(readLines(paste0(log_file, ".stderr"), warn = FALSE), 30),
                                  collapse = "\n"))
    con <- suppressWarnings(tryCatch(socketConnection("127.0.0.1", port = port,
      open = "r+", blocking = TRUE, timeout = 0.2), error = function(e) NULL))
    if (!is.null(con)) { close(con); break }
    if (Sys.time() > deadline) fail("Timed out waiting for the app (", layout, ")")
    Sys.sleep(0.2)
  }
  launched[[length(launched) + 1L]] <<- proc
  list(proc = proc, port = port, log = log_file, root = root)
}
launched <- list()   # every app process started, killed after each case

# --- the browser --------------------------------------------------------------

js <- function(b, expr, timeout = 10) {
  r <- b$Runtime$evaluate(expr, returnByValue = TRUE, awaitPromise = TRUE, timeout_ = timeout)
  if (!is.null(r$exceptionDetails))
    fail("JS error: ", r$exceptionDetails$exception$description %||% r$exceptionDetails$text)
  r$result$value
}
wait_for <- function(b, expr, what, timeout = 40) {
  if (nzchar(Sys.getenv("CODEAGENT_E2E_VERBOSE"))) message("  .. ", what)
  deadline <- Sys.time() + timeout
  repeat {
    if (isTRUE(tryCatch(js(b, expr), error = function(e) FALSE))) return(invisible(TRUE))
    if (Sys.time() > deadline) fail("Timed out: ", what)
    Sys.sleep(0.25)
  }
}
MSGS <- "document.querySelector('.shiny-chat-messages-content')"
n_user <- function(b) js(b, paste0("(", MSGS, "?.querySelectorAll(':scope > .shiny-chat-user-message').length) || 0"))
REPLIES <- paste0("Array.from(", MSGS,
  "?.querySelectorAll(':scope > .shiny-chat-message') || []).filter(e => e.textContent.includes('Tip: use')).length")
n_replies <- function(b) js(b, REPLIES)
page_text <- function(b) js(b, paste0("(", MSGS, "?.textContent) || ''"))
composer_ready <- "(() => { const e = document.querySelector('.shiny-chat-composer .ProseMirror'); return !!e && e.getAttribute('contenteditable') === 'true' && !document.querySelector('[aria-label=\"Stop generating\"]') })()"
# The page's first message is typed the moment the composer becomes editable
# (open_page()) and sent once (send()): it must be admitted.

press_enter <- function(b) {
  b$Input$dispatchKeyEvent(type = "keyDown", key = "Enter", code = "Enter",
                           windowsVirtualKeyCode = 13, text = "\r")
  b$Input$dispatchKeyEvent(type = "keyUp", key = "Enter", code = "Enter",
                           windowsVirtualKeyCode = 13)
}
type_into <- function(b, selector, text) {
  js(b, sprintf("(() => { const e = document.querySelector(%s); e.focus(); document.execCommand('selectAll'); return true })()",
                encodeString(selector, quote = "'")))
  b$Input$insertText(text = text)
  Sys.sleep(0.3)
  press_enter(b)
}
# Type and send once, as a user does: the message must be admitted (the
# composer empties). No resending -- a page whose composer is editable before
# it can admit input (deferred setup, shinychat's history decision) keeps the
# message for good, and this must catch it.
send <- function(b, text) {
  wait_for(b, composer_ready, "composer ready")
  type_into(b, ".shiny-chat-composer .ProseMirror", text)
  deadline <- Sys.time() + 30
  repeat {
    Sys.sleep(0.3)
    held <- js(b, "document.querySelector('.shiny-chat-composer .ProseMirror').textContent")
    if (!nzchar(held)) return(invisible(TRUE))
    if (Sys.time() > deadline) fail("The composer kept the message (not admitted): ", text)
  }
}
send_and_wait <- function(b, text, what) {
  before <- n_replies(b)
  send(b, text)
  wait_for(b, sprintf("(%s) > %d", REPLIES, before), what)
  wait_for(b, composer_ready, paste(what, "(composer ready again)"))
}
click <- function(b, selector, nth = "last") {
  js(b, sprintf("(() => { const all = document.querySelectorAll(%s); const e = all[%s]; if (!e) return false; e.click(); return true })()",
                encodeString(selector, quote = "'"),
                if (identical(nth, "last")) "all.length - 1" else as.character(nth)))
}

open_page <- function(app) {
  b <- chromote::ChromoteSession$new(width = 1400, height = 900)
  invisible(b$Page$navigate(sprintf("http://127.0.0.1:%d", app$port), wait_ = FALSE))
  wait_for(b, "!!document.querySelector('.shiny-chat-composer .ProseMirror')", "chat UI", 90)
  # The first moment the composer is editable, as a user would type: it must
  # then admit a message (no waiting for the overlay or the history list).
  wait_for(b, composer_ready, "composer unlocked", 120)
  b
}

# --- the checks ---------------------------------------------------------------

check_basic <- function(b, layout) {
  send_and_wait(b, "hello, please summarize", paste(layout, "first reply"))
  send_and_wait(b, "and once more", paste(layout, "second reply"))
  # Stop a slow reply; the next message still sends.
  send(b, "tell me slowly")
  wait_for(b, "!!document.querySelector('[aria-label=\"Stop generating\"]')", paste(layout, "stop button"))
  Sys.sleep(1.5)
  assert(click(b, "[aria-label=\"Stop generating\"]", 0), layout, ": Stop not clickable")
  wait_for(b, composer_ready, paste(layout, "composer after Stop"))
  send_and_wait(b, "after the stop", paste(layout, "reply after Stop"))
}

check_history <- function(b, layout) {
  users <- n_user(b); replies <- n_replies(b)
  invisible(b$Page$reload())
  wait_for(b, sprintf("(%s?.querySelectorAll(':scope > .shiny-chat-user-message').length || 0) >= %d",
                      MSGS, users), paste(layout, "reload restores the conversation"), 60)
  assert(n_replies(b) >= replies, layout, ": restored replies missing")
  wait_for(b, composer_ready, paste(layout, "composer after reload"))
  send_and_wait(b, "after the reload", paste(layout, "reply after reload"))

  # Edit the last user message: a new branch with sibling navigation.
  assert(click(b, ".shiny-chat-user-message .shiny-chat-edit-btn"), layout, ": no Edit button")
  wait_for(b, "!!document.querySelector('.shiny-chat-edit-box .ProseMirror')", paste(layout, "edit box"))
  before <- n_replies(b)
  type_into(b, ".shiny-chat-edit-box .ProseMirror", "edited message")
  wait_for(b, "!!document.querySelector('.shiny-chat-sibling-nav')", paste(layout, "Edit branch (sibling nav)"))
  wait_for(b, composer_ready, paste(layout, "composer after Edit"))
  assert(grepl("edited message", page_text(b), fixed = TRUE), layout, ": edited text not shown")
  assert(click(b, "[aria-label=\"Previous version\"]"), layout, ": no Previous version button")
  wait_for(b, sprintf("%s.textContent.includes('after the reload')", MSGS),
           paste(layout, "switch back to the first branch"))

  # Stop, then Retry the cancelled exchange.
  send(b, "tell me slowly please")
  wait_for(b, "!!document.querySelector('[aria-label=\"Stop generating\"]')", paste(layout, "stop button"))
  Sys.sleep(1.5)
  click(b, "[aria-label=\"Stop generating\"]", 0)
  wait_for(b, "!!document.querySelector('.shiny-chat-retry-btn')", paste(layout, "Retry offered after Stop"))
  wait_for(b, composer_ready, paste(layout, "composer after Stop"))
  click(b, ".shiny-chat-retry-btn")
  wait_for(b, "!!document.querySelector('[aria-label=\"Stop generating\"]')", paste(layout, "Retry started"))
  wait_for(b, composer_ready, paste(layout, "Retry finished"), 60)
  assert(js(b, "document.querySelectorAll('.shiny-chat-sibling-nav').length") >= 1L,
         layout, ": Retry did not make a sibling")

  # A local slash command is an exchange too; the next message still sends.
  # A slash command takes two Enters, as for a user: the first picks it in
  # the typeahead, the second sends it.
  wait_for(b, composer_ready, "composer ready")
  type_into(b, ".shiny-chat-composer .ProseMirror", "/help")
  Sys.sleep(0.5)
  js(b, "document.querySelector('.shiny-chat-composer .ProseMirror').focus()")
  press_enter(b)
  wait_for(b, "!(document.querySelector('.shiny-chat-composer .ProseMirror')?.textContent || '').trim()",
           paste(layout, "/help admitted"), 30)
  wait_for(b, sprintf("%s.textContent.includes('Slash commands')", MSGS), paste(layout, "/help answer"))
  wait_for(b, composer_ready, paste(layout, "composer after /help"))
  send_and_wait(b, "after help", paste(layout, "reply after /help"))
}

check_shield <- function(b, layout) {
  send(b, "look up SUBJECT002 for me")
  wait_for(b, sprintf("%s.textContent.includes('not sent') || %s.textContent.includes('blocked')", MSGS, MSGS),
           paste(layout, "Data Shield block message"))
  wait_for(b, composer_ready, paste(layout, "composer after block"))
  # The value never comes back from the server (the user bubble shows what was typed).
  replies <- js(b, paste0("Array.from(", MSGS, ".querySelectorAll(':scope > .shiny-chat-message')).map(e => e.textContent).join('\\n')"))
  assert(!grepl("SUBJECT002", replies, fixed = TRUE), layout, ": protected value in a reply")
  send_and_wait(b, "hello after the block", paste(layout, "reply after block"))
}

# Every exchange of every saved conversation left a valid checkpoint.
checkpoints_valid <- function(app) {
  files <- list.files(file.path(app$root, "home"), pattern = "^record\\.json$",
                      recursive = TRUE, full.names = TRUE, all.files = TRUE)
  if (!length(files)) return(FALSE)
  all(vapply(files, function(f) {
    r <- jsonlite::fromJSON(f, simplifyVector = FALSE)
    all(vapply(Filter(function(n) !is.null(n$input), r$nodes),
               function(n) identical(n$checkpoint, "valid"), logical(1L)))
  }, logical(1L)))
}
# codeagent's hint above the composer: the last reply did not finish, so a
# typed message is refused (Retry / Edit continue).
hint_shown <- function(b)
  isTRUE(js(b, "(() => { const h = document.getElementById('ca_history_hint'); return !!h && !h.hidden && h.offsetParent !== null })()"))

notifications <- function(b)
  js(b, "document.querySelectorAll('#shiny-notification-panel .shiny-notification').length")

# A tool that throws: the turn ends with the model's reply, the next message
# sends, nothing of the error reaches the page under a Data Shield; with
# history the conversation is saved and restored.
check_tool_error <- function(b, layout, shield, app) {
  send_and_wait(b, "please boom", paste(layout, "reply after a throwing tool"))
  if (shield) assert(!isTRUE(js(b, "document.body.innerHTML.includes('SUBJECT004')")),
                     layout, ": the tool error reached the page under a Data Shield")
  send_and_wait(b, "after the boom", paste(layout, "next message after a throwing tool"))
  if (identical(layout, "dsh")) {
    # Settled as the stream drained: no later flush needed.
    deadline <- Sys.time() + 5
    while (!checkpoints_valid(app) && Sys.time() < deadline) Sys.sleep(0.1)
    assert(checkpoints_valid(app), layout, ": an exchange without a valid checkpoint")
    invisible(b$Page$reload())
    wait_for(b, sprintf("%s?.textContent.includes('please boom') && %s.textContent.includes('after the boom')",
                        MSGS, MSGS), paste(layout, "reload restores the tool-error turn"), 60)
    if (shield) assert(!isTRUE(js(b, "document.body.innerHTML.includes('SUBJECT004')")),
                       layout, ": the tool error came back on reload")
    wait_for(b, composer_ready, paste(layout, "composer after reload"))
  }
}

# The page closes the moment the reply is shown: the last exchange is still
# saved as a valid checkpoint (with codeagent's values), and a fresh browser
# session reopens and continues it. Returns the new browser session.
check_close_after_reply <- function(b, app, layout) {
  before <- n_replies(b)
  send(b, "close right after this reply")
  shown <- js(b, sprintf(paste0(
    "new Promise(res => { const t = setInterval(() => { if ((%s) > %d) { clearInterval(t); res(true) } }, 20);",
    " setTimeout(() => { clearInterval(t); res(false) }, 60000) })"), REPLIES, before), timeout = 70)
  assert(isTRUE(shown), layout, ": no reply before closing")
  b$close()
  # No page is connected now, so nothing can trigger a flush: the server
  # itself must conclude and settle the exchange (a long conversation takes a
  # few seconds to capture).
  deadline <- Sys.time() + 30
  while (!checkpoints_valid(app) && Sys.time() < deadline) Sys.sleep(0.5)
  assert(checkpoints_valid(app), layout, ": closing right after the reply left a candidate checkpoint")
  values_ok <- all(vapply(list.files(file.path(app$root, "home"), pattern = "^record\\.json$",
                                     recursive = TRUE, full.names = TRUE, all.files = TRUE), function(f) {
    txt <- paste(readLines(f, warn = FALSE), collapse = "")
    grepl("codeagent_session_id", txt, fixed = TRUE)
  }, logical(1L)))
  assert(values_ok, layout, ": codeagent's values missing from the saved conversation")
  b <- open_page(app)
  wait_for(b, sprintf("%s?.textContent.includes('close right after this reply')", MSGS),
           paste(layout, "fresh session reopens the closed conversation"), 60)
  wait_for(b, composer_ready, paste(layout, "composer in the fresh session"))
  send_and_wait(b, "continue after the close", paste(layout, "continue the reopened conversation"))
  b
}

# The R process dies (a) while a reply streams, (b) after a reply but before
# it was settled. The app restarts on the same origin, with the stale-tail
# threshold at 3 seconds. (a): the interrupted turn opens as failed with
# Retry; Retry answers it and the conversation continues. (b): the reply is
# shown and the next message sends. Returns the restarted app and a page.
check_crash_recovery <- function(b, app, layout, shield) {
  restart <- function(app, b) {
    try(b$close(), silent = TRUE)
    app <- launch(layout, shield, again = app)
    list(app = app, b = open_page(app))
  }
  # (a) mid-reply
  send(b, "now tell me slowly")
  wait_for(b, "!!document.querySelector('[aria-label=\"Stop generating\"]')",
           paste(layout, "slow reply streaming"))
  Sys.sleep(1)
  app$proc$kill()
  x <- restart(app, b); app <- x$app; b <- x$b
  wait_for(b, sprintf("%s?.textContent.includes('now tell me slowly') && !!document.querySelector('.shiny-chat-retry-btn')", MSGS),
           paste(layout, "interrupted reply opens as failed with Retry"), 60)
  assert(!grepl("can be viewed but not continued", js(b, "document.querySelector('shiny-chat-container')?.innerText || ''"),
                fixed = TRUE), layout, ": the interrupted conversation opened read-only")
  wait_for(b, "(() => { const h = document.getElementById('ca_history_hint'); return !!h && !h.hidden && h.offsetParent !== null && h.textContent.includes('did not finish') })()",
           paste(layout, "hint: the last reply did not finish"), 30)
  before <- n_replies(b)
  assert(click(b, ".shiny-chat-retry-btn"), layout, ": Retry not clickable")
  wait_for(b, sprintf("(%s) > %d", REPLIES, before), paste(layout, "Retry answers the interrupted turn"), 90)
  wait_for(b, composer_ready, paste(layout, "composer after Retry"))
  wait_for(b, "document.getElementById('ca_history_hint')?.hidden === true",
           paste(layout, "hint hidden after Retry"), 30)
  send_and_wait(b, "continue after the crash", paste(layout, "conversation continues after the crash"))

  # (b) after the reply, before it was settled: killed, then the last
  # exchange is put back to the state such a crash leaves (candidate)
  app$proc$kill()
  f <- list.files(file.path(app$root, "home"), pattern = "^record\\.json$", recursive = TRUE,
                  full.names = TRUE, all.files = TRUE)
  f <- f[which.max(file.mtime(f))]
  r <- jsonlite::fromJSON(f, simplifyVector = FALSE)
  r$nodes[[r$active_leaf]]$checkpoint <- "candidate"
  jsonlite::write_json(r, f, auto_unbox = TRUE, null = "null", digits = NA)
  x <- restart(app, b); app <- x$app; b <- x$b
  wait_for(b, sprintf("%s?.textContent.includes('continue after the crash')", MSGS),
           paste(layout, "an unsettled reply opens with the reply shown"), 60)
  assert(!grepl("can be viewed but not continued", js(b, "document.querySelector('shiny-chat-container')?.innerText || ''"),
                fixed = TRUE), layout, ": the unsettled conversation opened read-only")
  wait_for(b, composer_ready, paste(layout, "composer after reopening"))
  send_and_wait(b, "after the unsettled reply", paste(layout, "next message after an unsettled reply"))
  list(app = app, b = b)
}

# The history store cannot be written (made read-only): the open page gets
# shinychat's error notification with its fixed text, never the cause (a
# path; under a Data Shield possibly a protected value); the reply still shows.
check_store_failure <- function(b, app, layout) {
  dirs <- unique(dirname(list.files(file.path(app$root, "home"), pattern = "^record\\.json$",
                                    recursive = TRUE, full.names = TRUE, all.files = TRUE)))
  files <- list.files(dirs, full.names = TRUE)
  Sys.chmod(c(dirs, files), "555")
  on.exit(Sys.chmod(c(dirs, files), "755"), add = TRUE)
  send_and_wait(b, "this one cannot be saved", paste(layout, "reply while the store is read-only"))
  wait_for(b, "[...document.querySelectorAll('#shiny-notification-panel .shiny-notification')].some(e => /Could not (save|settle) conversation/.test(e.textContent))",
           paste(layout, "save failure notification"))
  page <- js(b, "document.body.innerText")
  assert(!grepl("Permission denied|cannot open|record\\.json|/home/", page), layout,
         ": the save failure's cause reached the page")
}

# A failed request (HTTP error at the start, transport error mid-stream) is
# shown once: codeagent's message, no notification; raw details only without
# a Data Shield; with history Retry is offered. The next message sends.
check_request_failure <- function(b, layout, shield) {
  for (what in c("fail the request", "fail midway")) {
    before <- js(b, sprintf("(%s?.textContent.match(/Request failed/g) || []).length", MSGS))
    send(b, what)
    wait_for(b, sprintf("(%s?.textContent.match(/Request failed/g) || []).length > %d", MSGS, before),
             paste(layout, what, "message"), 60)
    wait_for(b, composer_ready, paste(layout, what, "composer ready"))
    Sys.sleep(1)
    assert(identical(as.integer(notifications(b)), 0L), layout, ": ", what,
           " also showed a notification")
    if (shield) assert(!isTRUE(js(b, "document.body.innerHTML.includes('MOCKSECRET') || document.body.innerHTML.includes('partial file')")),
                       layout, ": raw error details under a Data Shield")
    if (identical(layout, "dsh")) {
      assert(isTRUE(js(b, "!!document.querySelector('.shiny-chat-retry-btn')")), layout, ": no Retry after ", what)
      # a failed request keeps a valid checkpoint: typed follow-ups are
      # accepted, so no hint
      assert(!hint_shown(b), layout, ": the unfinished-reply hint after ", what)
    }
    send_and_wait(b, "and now a normal message", paste(layout, "reply after", what))
  }
}

results <- list()
for (layout in layouts) {
  for (shield in c(FALSE, TRUE)) {
    label <- paste0(layout, if (shield) " + Data Shield" else "")
    app <- launch(layout, shield)
    b <- NULL
    res <- tryCatch({
      b <- open_page(app)
      if (shield) check_shield(b, layout) else {
        check_basic(b, layout)
        if (identical(layout, "dsh")) check_history(b, layout)
      }
      check_tool_error(b, layout, shield, app)
      check_request_failure(b, layout, shield)
      if (identical(layout, "dsh")) {
        b <- check_close_after_reply(b, app, layout)
        crashed <- check_crash_recovery(b, app, layout, shield)
        app <- crashed$app; b <- crashed$b
        check_store_failure(b, app, layout)
      }
      "ok"
    }, error = function(e) conditionMessage(e))
    if (!is.null(b)) try(b$close(), silent = TRUE)
    logs <- list.files(app$root, pattern = "\\.log\\.stderr$", full.names = TRUE)
    lines <- unlist(lapply(logs, function(f) {
      x <- readLines(f, warn = FALSE)
      # the read-only store step (check_store_failure) fails on purpose
      if (grepl("restart", f)) {
        x <- x[!grepl("Could not (save|settle) conversation|codeagent\\] history:", x)]
      }
      x
    }))
    errs <- grep("Could not save|Could not capture|Error in |Warning: Error|Unhandled",
                 lines, value = TRUE)
    for (p in launched) if (p$is_alive()) p$kill()
    launched <- list()
    if (identical(res, "ok") && length(errs)) res <- paste("server errors:", paste(head(errs, 5), collapse = " | "))
    results[[label]] <- res
    cat(sprintf("%-28s %s\n", label, res))
  }
}
if (!all(vapply(results, identical, logical(1L), "ok"))) quit(status = 1L)
cat("All shinychat history checks passed.\n")
