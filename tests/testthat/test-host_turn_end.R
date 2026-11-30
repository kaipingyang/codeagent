# codeagent_server(on_turn_end =): the host gets the turn and offers next steps
# as shinychat suggestion buttons under the reply.

test_that("the turn info lists the user's text, the reply and the turn's tool calls", {
  req <- ellmer::ContentToolRequest(id = "c1", name = "make_table", arguments = list(key = "t_dm"))
  res <- ellmer::ContentToolResult(value = list(ok = TRUE), request = req, extra = list(meta = list(type = "tfl")))
  old <- ellmer::UserTurn(list(ellmer::ContentText("earlier")))
  turns <- list(old,
                ellmer::UserTurn(list(ellmer::ContentText("make t_dm"))),
                ellmer::AssistantTurn(list(req)),
                ellmer::UserTurn(list(res)),
                ellmer::AssistantTurn(list(ellmer::ContentText("Done."))))
  chat <- list(get_turns = function() turns)
  info <- .host_turn_info(chat, 1L, "make t_dm", "Done.")
  expect_identical(info$prompt, "make t_dm")
  expect_identical(info$text, "Done.")
  expect_length(info$tools, 1L)
  expect_identical(info$tools[[1]]$name, "make_table")
  expect_identical(info$tools[[1]]$arguments, list(key = "t_dm"))
  expect_false(info$tools[[1]]$error)
  expect_identical(info$tools[[1]]$extra$meta$type, "tfl")
  expect_length(.host_turn_info(chat, 5L, "x", "y")$tools, 0L)
})

test_that("suggestions become at most four submit buttons; names are labels", {
  ui <- .suggestions_ui(c("Generate t_dm", `By dose` = "Group t_dm by dose level", "", NA, "a", "b", "c"))
  html <- as.character(ui)
  expect_identical(lengths(regmatches(html, gregexpr("class=\"suggestion submit ca-suggestion\"", html))), 4L)
  expect_match(html, 'data-suggestion="Group t_dm by dose level"[^>]*>By dose<', perl = TRUE)
  expect_match(html, 'data-suggestion="Generate t_dm"[^>]*>Generate t_dm<', perl = TRUE)
  expect_null(.suggestions_ui(NULL))
  expect_null(.suggestions_ui(character()))
  expect_null(.suggestions_ui(c("", NA)))
})

test_that("a failing host shows nothing; the buttons go to the chat", {
  sent <- NULL
  local_mocked_bindings(chat_append = function(id, response, role, session) { sent <<- response; NULL }, .package = "shinychat")
  chat <- list(get_turns = function() list())
  expect_null(suppressMessages(.host_turn_end(function(info) stop("boom"), chat, 0L, "q", "a", NULL)))
  expect_null(sent)
  .host_turn_end(function(info) c(Next = paste("after", info$prompt)), chat, 0L, "q", "a", NULL)
  expect_match(as.character(sent), 'data-suggestion="after q"')
})

test_that("codeagent_server checks on_turn_end", {
  expect_true("on_turn_end" %in% names(formals(codeagent_server)))
})
