#' @title Skills Server Logic
#' @name server_skills
#' @keywords internal
NULL

server_skills <- function(input, output, session, cwd, pinned_skills) {


  # Server file browser
  roots <- c(home = path.expand("~"), cwd = cwd)
  shinyFiles::shinyFileChoose(input, "ca_server_btn", roots = roots, session = session)
  shiny::observe({
    shiny::req(input$ca_server_btn)
    fi <- shinyFiles::parseFilePaths(roots, input$ca_server_btn)
    shiny::req(nrow(fi) > 0)
    current <- shiny::isolate(input$chat_user_input) %||% ""
    shinychat::update_chat_user_input(
      "chat",
      value   = paste0("[attached: ", fi$name[[1]], "] ", current),
      focus   = TRUE,
      submit  = FALSE,
      session = session
    )
  })

  # Skill selection is now handled by shinychat's official slash-command
  # typeahead (type "/" in the chat input; see R/server_slash.R). The old
  # pickerInput-based selector was removed -- archived under
  # inst/experiments/pickerinput_skill_selector/.

  .serve_voice_text(input, session)
}

# Voice (inst/www/voice.js -> input$ca_voice_text): the recognised words are
# added to the chat input, never sent (the user sends, through the input gate).
.serve_voice_text <- function(input, session) {
  shiny::observeEvent(input$ca_voice_text, {
    v <- input$ca_voice_text
    shiny::req(isTRUE(v$final), is.character(v$text), nzchar(trimws(v$text)))
    current <- shiny::isolate(input$chat_user_input)
    current <- if (is.character(current) && length(current) == 1L) current else ""
    shinychat::update_chat_user_input(
      "chat",
      value   = .voice_append(current, v$text),
      focus   = TRUE,
      submit  = FALSE,
      session = session
    )
  })
}

.voice_append <- function(current, heard) trimws(paste(trimws(current %||% ""), trimws(heard)))
