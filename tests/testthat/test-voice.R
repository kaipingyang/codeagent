test_that("codeagent_chat_ui(voice = TRUE) puts a microphone in the input row", {
  html <- as.character(codeagent_chat_ui(voice = TRUE))
  expect_match(html, 'id="ca_voice_btn"', fixed = TRUE)
  expect_match(html, "ca-voice-btn", fixed = TRUE)
  expect_false(grepl("ca_voice_btn", as.character(codeagent_chat_ui()), fixed = TRUE))
  expect_error(codeagent_chat_ui(voice = NA))
})

test_that("recognised words are added to the input, not sent", {
  expect_identical(.voice_append("Generate", " t_dm "), "Generate t_dm")
  expect_identical(.voice_append("", "Generate t_dm"), "Generate t_dm")
  expect_identical(.voice_append(NULL, "x"), "x")
  calls <- list()
  testthat::local_mocked_bindings(
    update_chat_user_input = function(id, value = NULL, ..., submit = FALSE, session) {
      calls[[length(calls) + 1L]] <<- list(id = id, value = value, submit = submit)
    }, .package = "shinychat")
  shiny::testServer(function(input, output, session) .serve_voice_text(input, session), {
    session$setInputs(chat_user_input = "Generate", ca_voice_text = list(text = "t_dm", final = FALSE, ts = 1))
    expect_length(calls, 0L)                       # interim result: nothing yet
    session$setInputs(ca_voice_text = list(text = "t_dm", final = TRUE, ts = 2))
    expect_length(calls, 1L)
    expect_identical(calls[[1]]$value, "Generate t_dm")
    expect_false(calls[[1]]$submit)
  })
})

test_that("browsers without speech recognition hide the microphone", {
  js <- paste(readLines(system.file("www", "voice.js", package = "codeagent")), collapse = "\n")
  css <- paste(readLines(system.file("www", "styles.css", package = "codeagent")), collapse = "\n")
  expect_match(js, "ca-no-voice", fixed = TRUE)
  expect_match(css, "html.ca-no-voice #ca_voice_btn { display: none !important; }", fixed = TRUE)
})
