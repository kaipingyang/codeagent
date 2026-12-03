fake_model_err <- function(cls, msg = "x") {
  structure(class = c(cls, "error", "condition"), list(message = msg, call = NULL))
}

test_that(".model_error_kind classifies httr2 and plain errors", {
  k <- codeagent:::.model_error_kind
  expect_equal(k(fake_model_err(c("httr2_http_429", "httr2_http"))), "busy")
  expect_equal(k(fake_model_err(c("httr2_http_503", "httr2_http"))), "busy")
  expect_equal(k(fake_model_err(c("httr2_http_504", "httr2_http"))), "busy")
  expect_equal(k(fake_model_err(c("httr2_http_500", "httr2_http"))), "server")
  expect_equal(k(fake_model_err(c("httr2_http_403", "httr2_http"))), "auth")
  expect_equal(k(fake_model_err("httr2_failure", "Timeout was reached after 3000 ms")), "timeout")
  expect_equal(k(fake_model_err("simpleError", "Too many requests, please slow down")), "busy")
  expect_equal(k(fake_model_err("simpleError", "Could not resolve host")), "network")
  expect_equal(k(fake_model_err("simpleError", "boom")), "other")
})

test_that("model_error_message speaks English or Chinese", {
  e <- fake_model_err(c("httr2_http_429", "httr2_http"))
  expect_match(model_error_message(e), "busy")
  expect_match(model_error_message(e, "zh"), "排队")
  expect_match(model_error_message(e, function() "zh"), "排队")
})

test_that("a real 429 / timeout from an endpoint is classified", {
  skip_on_cran()
  skip_if_not_installed("webfakes")
  app <- webfakes::new_app()
  app$post("/busy/chat/completions", function(req, res) res$set_status(429L)$send_json(list(error = "x")))
  app$post("/slow/chat/completions", function(req, res) { Sys.sleep(3); res$send_json(list()) })
  web <- webfakes::local_app_process(app)
  withr::local_options(ellmer_timeout_s = 1, ellmer_max_tries = 1)
  ask <- function(path) {
    ch <- ellmer::chat_openai_compatible(base_url = web$url(path), model = "x",
                                         credentials = function() "x", echo = "none")
    tryCatch({ ch$chat("hi"); NULL }, error = identity)
  }
  expect_equal(codeagent:::.model_error_kind(ask("/busy")), "busy")
  expect_equal(codeagent:::.model_error_kind(ask("/slow")), "timeout")
})

test_that("codeagent_chat_notices appends the message for a failed reply", {
  appended <- NULL
  local_mocked_bindings(chat_append = function(id, response, ...) appended <<- response,
                        .package = "shinychat")
  err <- shiny::reactiveVal(NULL)
  status <- shiny::reactiveVal("idle")
  fake_chat <- list(last_error = err, status = status)
  shiny::testServer(function(input, output, session) {
    codeagent_chat_notices(fake_chat, lang = "zh", slow_after = NULL, session = session)
  }, {
    session$flushReact()
    err(fake_model_err(c("httr2_http_503", "httr2_http")))
    session$flushReact()
    expect_match(appended, "排队")
  })
})

test_that("the slow-notice script targets the chat and its message handler", {
  js <- codeagent:::.slow_notice_js("mod-chat", "ca-slow-notice-mod-chat", 60, "Slow!")
  expect_match(js, '"Slow!"', fixed = TRUE)
  expect_match(js, '"mod-chat"', fixed = TRUE)
  expect_match(js, '"ca-slow-notice-mod-chat"', fixed = TRUE)
  expect_match(js, "60 * 1000", fixed = TRUE)
  expect_match(js, ".shiny-chat-input.disabled", fixed = TRUE)
})
