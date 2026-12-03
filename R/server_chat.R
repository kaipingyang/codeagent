#' @title Chat Server Logic
#' @description Streaming task, ESC interrupt, tool result push.
#' @name server_chat
#' @keywords internal
NULL

# Finalize the last assistant reply after a Shiny stream closes. This is pure
# server-side work: map reason, append a static note, then run the output gate.
.finalize_server_reply <- function(chat, settings, citation_registry = NULL) {
  turn <- tryCatch(chat$last_turn(role = "assistant"), error = function(e) NULL)
  text <- tryCatch(turn@text, error = function(e) "")
  finish <- .map_finish_reason(.last_finish_reason(chat))
  text <- .append_finish_note(text, finish$note)
  if (.web_citations_enabled(settings$web_citations))
    text <- .render_turn_citations(text, citation_registry, settings, chat)
  gated <- .output_gate_guarded(text, settings, chat)
  list(text = gated$text %||% text, finish = finish)
}

# Buffered (Data Shield / citation) mode: which stream chunks may be shown
# before the reply is finalised. Tool requests and results are; model text
# and thinking are not. A tool call's arguments are model-authored, so they
# pass the output gate first and are dropped from the card if the gate would
# change anything. Returns the chunk to show, or NULL.
.buffered_display_chunk <- function(chunk, settings, chat) {
  if (S7::S7_inherits(chunk, ellmer::ContentToolRequest))
    return(.gated_tool_request(chunk, settings, chat))
  if (S7::S7_inherits(chunk, ellmer::ContentToolResult)) {
    req <- tryCatch(chunk@request, error = function(e) NULL)
    if (!is.null(req)) chunk@request <- .gated_tool_request(req, settings, chat)
    return(chunk)
  }
  NULL
}

.gated_tool_request <- function(req, settings, chat) {
  args <- req@arguments
  if (!length(args)) return(req)
  txt <- tryCatch(as.character(jsonlite::toJSON(args, auto_unbox = TRUE, force = TRUE, null = "null")),
                  error = function(e) NULL)
  gated <- if (is.null(txt)) list(action = "redact") else .output_gate_guarded(txt, settings, chat)
  if (identical(gated$action, "pass")) return(req)
  req@arguments <- list()
  req
}

server_chat <- function(input, output, session, chat, settings,
                         state, cwd, chat_server_mod = NULL,
                         drawer_id = NULL) {

  # Tool result store (button_id -> ContentToolResult) and a source registry
  # scoped to exactly one user turn.
  tool_results <- new.env(hash = TRUE, parent = emptyenv())
  citation_registry <- .new_citation_registry()

  # Stream controller for cancellation (ESC / stop button)
  stream_ctrl <- tryCatch(ellmer::stream_controller(), error = function(e) NULL)

  # Register slash commands via shinychat's native $slash_command() API.
  # This replaces the old ca_slash_commands / agent.js dropdown.
  if (!is.null(chat_server_mod)) {
    .register_slash_commands(
      chat_server_mod, chat, settings, state, session, cwd,
      is_running = function() identical(
        tryCatch(stream_task$status(), error = function(e) ""), "running"))
  }

  # Push a tool result into the right Output panel via the typed dispatcher.
  # The right panel re-renders the PANEL view from the artifact data source
  # (extra$codeagent$artifact) on demand -- no stored right_output (plan 35 B1).
  # Returns the (possibly adapted) result so callers can store it.
  .push_output <- function(result, immediate = TRUE) {
    # A workspace (ui_layout = "dsh") decides itself what a finished tool call
    # shows; the fixed Output panel is not on the page.
    handler <- shiny::isolate(state$tool_output_handler)
    if (is.function(handler)) {
      tryCatch(handler(result), error = function(e) NULL)
      return(invisible(result))
    }
    # Canvas changes already happened in the Canvas tab; show that tab rather
    # than replacing the Output panel with a summary card.
    if (.is_genui_result(result)) {
      tryCatch(bslib::nav_select("main_tab", "canvas", session = session),
               error = function(e) NULL)
      if (!is.null(drawer_id) && nzchar(drawer_id))
        tryCatch(shinychat::chat_drawer_show(drawer_id, title = "Workspace",
                                             session = session),
                 error = function(e) NULL)
      return(invisible(result))
    }
    artifact <- tool_result_artifact(result)
    title   <- .artifact_title(artifact)
    content <- tryCatch(render_artifact(artifact, mode = "panel"), error = function(e) NULL)
    if (is.null(content)) return(invisible(result))

    # Two-phase: instant raw-HTML push before stream finishes, then renderUI.
    if (isTRUE(immediate)) {
      html <- tryCatch(
        as.character(htmltools::tags$div(class = "ca-output-content p-2", content)),
        error = function(e) NULL
      )
      if (!is.null(html))
        session$sendCustomMessage("show_ca_immediate", list(html = html))
    }
    state$main_output <- list(title = title, content = content)
    shiny::updateTabsetPanel(session, "main_tab", selected = "output")
    if (!is.null(drawer_id) && nzchar(drawer_id)) {
      tryCatch(
        shinychat::chat_drawer_show(drawer_id, title = "Workspace", session = session),
        error = function(e) NULL)
    }
    invisible(result)
  }

  # on_tool_result: fires immediately when tool completes (before stream ends)
  # Adapts any result (raw btw included) into the typed contract, then pushes.
  chat$on_tool_result(function(result) {
    result <- tryCatch(.adapt_tool_result(result), error = function(e) result)
    .citation_registry_add(
      citation_registry, .citation_sources_from_result(result))

    button_id <- tryCatch(result@extra$display$button_id, error = function(e) NULL)
    if (is.null(button_id)) {
      tool_name <- tryCatch(result@request@name %||% "tool", error = function(e) "tool")
      button_id <- paste0(tool_name, "_", format(Sys.time(), "%H%M%S"))
    }

    tool_results[[button_id]] <- result
    .push_output(result, immediate = TRUE)

    # Bind tool card click -> select this result
    session$sendCustomMessage("bind_tool_card",
                              list(button_id = button_id))
  })

  # Tool card click -> re-render stored result
  shiny::observeEvent(input$select_tool_output, {
    bid    <- input$select_tool_output
    result <- tool_results[[bid]]
    if (is.null(result)) return()
    # Re-render stored result into the Output panel (no instant push on replay).
    .push_output(result, immediate = FALSE)
  })

  # ------------------------------------------------------------------
  # ------------------------------------------------------------------
  # Streaming task (ExtendedTask + coro::async)
  # user_contents: character scalar OR list (text + ContentImage/ContentPDF)
  # ------------------------------------------------------------------
    stream_task <- shiny::ExtendedTask$new(function(user_contents) {
    .genui_begin_turn(settings)
    # Extract text for skill-prompt injection; keep full contents for LLM
    text_part <- .user_input_text(user_contents)

    parsed <- .preprocess_input(text_part, cwd)
    # For skill trigger: replace text part with skill prompt; keep attachments
    actual_input <- if (identical(parsed$type, "skill")) {
      sp <- tryCatch(load_skill_prompt(parsed$name, parsed$args, cwd, settings$skills),
                     error = function(e) text_part)
      if (is.list(user_contents) && length(user_contents) > 1)
        c(list(sp), user_contents[-1L])   # skill text + original attachments
      else sp
    } else {
      user_contents  # "normal" or anything else -> send as-is (text or contents list)
    }

    # UserPromptSubmit hooks (CC parity with agent_loop): run on the text the
    # user typed, before the Data Shield gate. A block ends the turn with the
    # hook's message; added context rides with the system-reminder.
    if (is.environment(settings$host_prompt_pending)) settings$host_prompt_pending$p <- NULL   # never a stale one
    ups <- .run_user_prompt_submit(settings, text_part)
    if (identical(ups$action, "block")) {
      tryCatch(shinychat::chat_append(
        "chat", ups$message %||% "[Blocked by UserPromptSubmit hook]", session = session),
        error = function(e) NULL)
      return(promises::promise_resolve("blocked"))
    }

    # Data Shield input gate (edge 1): scan typed text + attachments before the
    # turn reaches the model. This is the Shiny app's real stream path (the
    # standalone codeagent_stream_async() guards its own copy). No-op when no
    # shield is active; image attachments use settings$data_shield_image_scanner
    # (default NULL = blind spot). A block ends the turn with a chat message.
    ask_q <- settings$shiny_ask_question_fn
    ig <- .input_gate_guarded(actual_input, settings, chat, can_ask = is.function(ask_q))
    if (identical(ig$action, "block")) {
      msg <- ig$text %||% "[Blocked by Data Shield input gate]"
      tryCatch(shinychat::chat_append("chat", msg, session = session),
               error = function(e) NULL)
      return(promises::promise_resolve("blocked"))
    }

    # A promise the host's on_user_prompt returned (facts still being
    # prepared): wait for it, at most host_prompt_wait seconds, and add what it
    # gives to this turn's context before the first request.
    continue_after_host <- function(actual_input) {
      pending <- settings$host_prompt_pending
      p <- if (is.environment(pending)) pending$p
      if (is.null(p)) return(continue_turn(actual_input))
      pending$p <- NULL
      promises::then(.await_host_context(p, settings$host_prompt_wait %||% 30), function(txt) {
        if (length(txt) && nzchar(txt))
          ups$additional_context <<- paste(c(ups$additional_context, txt), collapse = "\n")
        continue_turn(actual_input)
      })
    }

    # The rest of the turn once the input passed the gate (directly, or after
    # the user confirmed a pasted table below).
    continue_turn <- function(actual_input) {

    # Compaction + resource management + system-reminder injection.
    # .turn_setup handles char/list input uniformly (list = text + attachments).
    # shiny::isolate needed because compaction_ctrl/resource_state live in
    # reactiveValues; .turn_setup itself is a plain function, not reactive-aware.
    ctrl <- shiny::isolate(state$compaction_ctrl)
    rs   <- shiny::isolate(state$resource_state)
    iter <- shiny::isolate(state$iteration %||% 1L)
    actual_input <- .turn_setup(chat, actual_input, iter, cwd, ctrl, rs,
                                session_id = shiny::isolate(state$session_id),
                                additional_context = ups$additional_context,
                                context_first = isTRUE(settings$host_context_first))
    # Turns before this round (after any compaction above): what the round adds
    # is appended to the history's presentation record (history_shinychat.R).
    round_start <- length(tryCatch(chat$get_turns(), error = function(e) list()))
    .presenting <- !is.null(tryCatch(attr(chat, "codeagent_presentation_chat"), error = function(e) NULL))
    if (identical(parsed$type, "skill")) {
      actual_input <- .as_skill_slash_content(
        actual_input, parsed,
        redact_user_text = identical(ig$action, "redact")
      )
    }

    # Resolve the positional turn contents ONCE, out here -- not inside the
    # coro::async body. coro rewrites `if` as control flow and cannot assign the
    # result of an `if` expression (coro `expr_info` error), so the
    # list-vs-scalar branch must live outside async. A list is spliced into
    # separate positional args (text + ContentImage/PDF); a scalar is wrapped so
    # do.call() treats it as a single positional arg.
    stream_contents <- if (is.list(actual_input)) actual_input else list(actual_input)

    # Shield and citation modes both require buffer-then-show. Citation mode must
    # never send model-authored custom-element markup or unresolved markers to
    # the browser; only the server-side deterministic bridge may build an aside.
    .shield_active <- !is.null(.input_gate_shield(settings, chat))
    .citation_active <- .web_citations_enabled(settings$web_citations)
    .buffer_output <- isTRUE(.shield_active) || isTRUE(.citation_active)

    coro::async(function() {
      # stream_controller resets automatically when passed to a new stream call
      # (ellmer 0.4.1 docs confirmed), so explicit reset() is not needed.
      # Wrap the stream so an unreachable endpoint / auth failure / mid-stream
      # error surfaces as a visible message and the task leaves the "running"
      # state (which re-enables the input) instead of leaving the user staring
      # at a stuck streaming spinner.
      finalized <- NULL
      tryCatch(
        {
          stream <- do.call(
            chat$stream_async,
            c(stream_contents, list(stream = "content", controller = stream_ctrl))
          )
          if (isTRUE(.buffer_output)) {
            # Buffer the model's text: the marker bridge and output gate run on
            # the whole reply before any of it is shown. Tool cards are not
            # held back -- their display is the host's output for the user, and
            # their arguments pass the same output gate (see
            # .buffered_display_chunk) -- so a turn that runs tools shows them
            # as it goes, and the gated text closes the same message.
            fin <- new.env(parent = emptyenv())
            shown <- coro::async_generator(function() {
              for (chunk in coro::await_each(stream)) {
                card <- .buffered_display_chunk(chunk, settings, chat)
                if (!is.null(card)) yield(card)
              }
              fin$value <- .finalize_server_reply(chat, settings, citation_registry)
              # before the stream ends: shinychat saves the record when it does
              .append_presentation(settings, chat, round_start, fin$value$text)
              if (nzchar(fin$value$text %||% "")) yield(fin$value$text)
            })
            await(shinychat::chat_append("chat", shown(), session = session))
            finalized <- fin$value
          } else if (isTRUE(.presenting)) {
            shown_live <- coro::async_generator(function() {
              for (chunk in coro::await_each(stream)) yield(chunk)
              .append_presentation(settings, chat, round_start, NULL)
              # The generator's last value reaches chat_append() like a chunk:
              # end on NULL, or the TRUE above is shown as text in the reply.
              invisible(NULL)
            })
            await(shinychat::chat_append("chat", shown_live(), session = session))
            finalized <- .finalize_server_reply(
              chat, settings, citation_registry)
            if (!is.null(finalized$finish$note))
              await(shinychat::chat_append(
                "chat", paste0("\n\n", finalized$finish$note), session = session))
          } else {
            await(shinychat::chat_append("chat", stream, session = session))
            finalized <- .finalize_server_reply(
              chat, settings, citation_registry)
            if (!is.null(finalized$finish$note))
              await(shinychat::chat_append(
                "chat", paste0("\n\n", finalized$finish$note), session = session))
          }
        },
        error = function(e) {
          # Fail-closed error message (kiro round-4 #1): when a shield is active,
          # conditionMessage(e) may embed a protected value (mid-stream error),
          # so withhold the raw error from the chat; show a fixed safe message.
          # Either way lead with the plain-words reason (busy / timeout / ...).
          friendly <- tryCatch(model_error_message(e, getOption("codeagent.notice_lang", "en")),
                               error = function(e2) "")
          emsg <- if (isTRUE(.buffer_output))
            paste0("**Request failed.** ", friendly,
                   "\n\nDetails withheld by the buffered safety renderer.")
          else
            paste0("**Request failed.** ", friendly,
                   "\n\n<details><summary>Details</summary>\n\n", conditionMessage(e),
                   "\n\n</details>")
          tryCatch(
            shinychat::chat_append("chat", emsg, session = session),
            error = function(e2) NULL
          )
        }
      )

      hooks <- tryCatch(settings$hooks_registry, error = function(e) NULL)
      if (!is.null(finalized) && !is.null(hooks)) tryCatch(
        hooks$run_assistant_message(finalized$text), error = function(e) NULL)

      # The host's next-step suggestions, as buttons under the reply
      if (is.function(settings$host_turn_end)) .host_turn_end(settings$host_turn_end, chat, round_start, text_part,
                                                               finalized$text %||% "", session)

      n_tokens <- token_count_with_estimation(chat, allow_network = FALSE)
      model_limit <- settings$model_limit %||% 200000L
      # Context-left indicator: computed in a plain helper because coro::async
      # cannot assign the result of an `if` expression inside this body.
      session$sendCustomMessage("update_budget",
        .budget_payload(n_tokens, model_limit, settings$model %||% ""))

      shiny::isolate(state$iteration <- (state$iteration %||% 0L) + 1L)

      # Auto-save every turn (session_id is always set from startup). The
      # canvas is settled first (a cancelled round ellmer dropped is rolled
      # back) and saved in the same file write as the chat.
      sid <- shiny::isolate(state$session_id)
      presentation_text <- NULL
      if (!is.null(finalized)) presentation_text <- finalized$text
      .genui_end_turn(settings, chat)
      .close_dangling_tool_requests(chat)
      tryCatch(save_session(
        chat, cwd, sid,
        assistant_text_override = presentation_text,
        genui_state = .genui_snapshot(settings, chat),
        workspace_state = shiny::isolate(state$ws_layout)),
        error = function(e) NULL)
      if (!is.null(finalized) && !is.null(hooks)) tryCatch(
        hooks$run_stop(finalized$finish$stop_reason,
          list(session_id = sid,
               finish_reason = finalized$finish$finish_reason)),
        error = function(e) NULL)
      # Signal the Sessions list to refresh (bump AFTER the save, so the newly
      # written session is on disk when session_list_ui re-renders).
      shiny::isolate(state$sessions_dirty <- (state$sessions_dirty %||% 0L) + 1L)

      "done"
    })()
    }

    # A pasted table of numbers: the user confirms in the question card first.
    if (identical(ig$action, "ask")) {
      send <- "Send it to the model"
      return(promises::then(
        ask_q(ig$question, choices = c(send, "Don't send")),
        function(answer) {
          shield <- .input_gate_shield(settings, chat)
          tryCatch(shield$record_gate(if (identical(answer, send)) "send" else "dont_send",
                                      paste0("pasted table: ", ig$table %||% "")), error = function(e) NULL)
          if (!identical(answer, send)) {
            # an assistant message ends the chat's waiting state (as a block does)
            tryCatch(shinychat::chat_append("chat", "Not sent: you chose not to send the table to the model.",
                                            session = session), error = function(e) NULL)
            return("blocked")
          }
          .gate_note(session, .input_gate_user_note(list(action = "redact", sources = ig$sources)))
          continue_after_host(ig$input %||% actual_input)
        },
        # the card went away unanswered (session closed, error): not sent, and
        # the audit log says so
        onRejected = function(e) {
          shield <- .input_gate_shield(settings, chat)
          tryCatch(shield$record_gate("dont_send", paste0("pasted table: ", ig$table %||% "",
                                                         " (no answer)")), error = function(e2) NULL)
          "blocked"
        }))
    }
    .gate_note(session, .input_gate_user_note(ig))
    continue_after_host(ig$input %||% actual_input)   # may be redacted; rest preserved
  })

  shiny::observeEvent(input$chat_user_input, {
    if (stream_task$status() == "running") return()
    if (isTRUE(shiny::isolate(state$busy))) return()   # e.g. /compact in progress
    state$interrupt <- FALSE

    # shinychat (dev, allow_attachments = TRUE) already delivers a normalized
    # value in input$chat_user_input:
    #   * allow_attachments = FALSE -> a plain character scalar
    #   * allow_attachments = TRUE  -> a contents list (text string, then one
    #     Content object per attachment)
    # Only an older/alternate build sends a raw {text, attachments} wire payload
    # that still needs user_input_contents(). Detect that shape explicitly:
    # calling user_input_contents() on an ALREADY-normalized contents list
    # wrongly returns an empty list() -> the message is silently dropped and the
    # downstream stream_task crashes in .preprocess_input (subscript out of
    # bounds). See inst/experiments/capture_input/ for the captured evidence.
    raw_input  <- input$chat_user_input
    user_contents <-
      if (is.list(raw_input) && !is.null(raw_input[["text"]])) {
        tryCatch(utils::getFromNamespace("user_input_contents", "shinychat")(raw_input),
                 error = function(e) raw_input)
      } else {
        raw_input
      }
    # Extract plain-text portion for slash-command detection
    text_part <- .user_input_text(user_contents)

    # Pre-process: local commands are handled here (not sent to LLM).
    parsed <- tryCatch(.preprocess_input(text_part, cwd),
                       error = function(e) list(type = "normal"))

    if (identical(parsed$type, "command")) {
      .handle_chat_command(parsed, chat, settings, state, session, cwd)
      return()
    }

    # Pass full contents (text + any attachments) to the stream task. Source IDs
    # are valid for this turn only.
    .citation_registry_clear(citation_registry)
    stream_task$invoke(user_contents)
  })

  # Disable the chat input while streaming OR while a local command (e.g.
  # /compact) is in progress. Reacts to the ExtendedTask status + state$busy and
  # tells the client to gate the input (see agent.js `ca_input_busy`). This
  # eliminates overlapping sends (belt-and-suspenders over the server guards).
  shiny::observe({
    busy <- identical(tryCatch(stream_task$status(), error = function(e) ""),
                      "running") || isTRUE(state$busy) || isTRUE(state$initializing)
    session$sendCustomMessage("ca_input_busy", list(busy = busy))
    # the turn is over: no tool is running any more (see codeagent_progress())
    if (!busy) .progress_clear(session)
  })

  shiny::observeEvent(input$esc, {
    if (stream_task$status() == "running") {
      state$interrupt <- TRUE
      .genui_cancel_turn(settings)
      if (!is.null(stream_ctrl)) stream_ctrl$cancel()
      # ellmer 0.4.0+ (#840) + 0.4.1+ (#643) handle orphan tool requests and
      # AssistantPartialTurn automatically -- .patch_interrupted_chat not needed.
    }
  })

  # shinychat built-in stop button (enable_cancel = TRUE) sends input$chat_cancel
  shiny::observeEvent(input$chat_cancel, {
    if (stream_task$status() == "running") {
      state$interrupt <- TRUE
      .genui_cancel_turn(settings)
      if (!is.null(stream_ctrl)) stream_ctrl$cancel()
      # See note above: ellmer handles interrupts automatically.
    }
  })

  output$main_output <- shiny::renderUI({
    val <- state$main_output
    if (is.null(val)) {
      return(htmltools::tags$p(
        style = "color:var(--bs-secondary-color, #6c757d); padding:24px; text-align:center;",
        "Tool output will appear here."
      ))
    }
    # Wrap in a bslib card(full_screen=TRUE) so the Output panel gets the same
    # expand-to-fullscreen affordance as the in-chat tool card.
    bslib::card(
      full_screen = TRUE,
      class       = "toolcard-output-card",
      bslib::card_header(
        class = "ca-output-title",
        style = "font-size:0.8rem; font-weight:600;",
        val$title
      ),
      bslib::card_body(
        class   = "ca-output-body",
        padding = 8,
        val$content
      )
    )
  })

  # /model modal confirm: fires from a plain observer (not async) -- safe.
  # Reuses the same .resolve_model_chat + .swap_provider path as Settings picker.
  shiny::observeEvent(input$ca_model_pick_confirm, {
    shiny::removeModal()
    new_spec <- input$ca_model_pick %||% ""
    if (!nzchar(new_spec)) return()
    running <- identical(tryCatch(stream_task$status(), error = function(e) ""),
                         "running")
    result <- .shiny_switch_model(chat, settings, new_spec, cwd, running)
    if (isTRUE(result$ok)) {
      settings$model <<- result$model
      settings$worker_backend <<- result$worker_backend
      state$settings_changed <- state$settings_changed + 1L
    }
    if (isTRUE(result$fatal)) {
      state$busy <- TRUE
      session$sendCustomMessage("ca_input_busy", list(busy = TRUE))
    }
    .ui_toast(result$message, result$type)
  })

  invisible(stream_task)
}

# ---------------------------------------------------------------------------
# Local command handler (Shiny equivalent of REPL meta-commands)
# ---------------------------------------------------------------------------

# Execute a local command parsed by .preprocess_input(type="command").
# Mirrors the REPL's built-in command switch so both UIs behave identically.
# THIN INTERPRETER: gathers read-only facts, calls the pure
# `.chat_command_result()` (chat_commands.R) for the decision, then applies the
# side effects (append / clear / rewind / modal / model switch / compact).
.handle_chat_command <- function(parsed, chat, settings, state, session, cwd) {
  name <- parsed$name %||% ""
  args <- parsed$args %||% ""

  # Read-only facts the pure decision needs (gathered lazily -- only compute the
  # expensive token estimate for /budget).
  n_turns  <- length(tryCatch(chat$get_turns(), error = function(e) list()))
  request_ids_before <- .chat_request_ids(chat)
  n_tokens <- if (identical(name, "budget"))
    tryCatch(estimate_tokens(chat), error = function(e) 0L) else 0L
  sessions <- if (identical(name, "sessions"))
    tryCatch(list_sessions(cwd, limit = 10L), error = function(e) list()) else list()

  res <- .chat_command_result(
    name, args,
    n_tokens    = n_tokens,
    model_limit = settings$model_limit %||% 200000L,
    n_turns     = n_turns,
    sessions    = sessions,
    data_shield = settings$data_shield_engine,
    security_context = .worker_security_context_from_settings(settings, chat)
  )
  feedback <- res$feedback

  switch(res$action %||% "append",

    modal_model = {
      cur   <- tryCatch(chat$get_model(), error = function(e) settings$model %||% "?")
      tiers <- settings$tier_models %||% list()
      choices <- if (length(tiers)) {
        stats::setNames(unlist(tiers),
          vapply(names(tiers), function(nm)
            sprintf("%s  (%s)", nm, tiers[[nm]]), character(1)))
      } else stats::setNames(cur, cur)
      shiny::showModal(shiny::modalDialog(
        title = "Switch model",
        shiny::radioButtons("ca_model_pick", NULL,
          choices  = choices,
          selected = if (cur %in% unlist(tiers)) cur else unlist(tiers)[1L] %||% cur),
        footer = shiny::tagList(
          shiny::modalButton("Cancel"),
          shiny::actionButton("ca_model_pick_confirm", "Switch",
                              class = "btn-primary")
        ),
        easyClose = TRUE
      ))
      # shinychat disables the input on submit; a "message" action re-enables it.
      feedback <- "**/model** -- pick a model in the popup to switch."
    },

    model_switch = {
      result <- .shiny_switch_model(
        chat, settings, res$args, cwd,
        running = isTRUE(tryCatch(state$busy, error = function(e) FALSE)))
      if (isTRUE(result$ok)) {
        settings$model <- result$model
        settings$worker_backend <- result$worker_backend
        state$settings_changed <- state$settings_changed + 1L
        feedback <- paste0("OK Switched to `", result$model, "`")
      } else {
        if (isTRUE(result$fatal)) {
          state$busy <- TRUE
          session$sendCustomMessage("ca_input_busy", list(busy = TRUE))
        }
        feedback <- paste0("ERR ", result$message)
      }
    },

    compact = {
      # Show an immediate progress indicator, then run the (blocking) compaction
      # on the next event-loop tick so the indicator renders first. state$busy
      # ignores input submits until compaction finishes. Appends its own result.
      instr <- res$args %||% ""
      cm    <- .resolve_compact_model(chat, settings)
      if (!is.null(state)) shiny::isolate(state$busy <- TRUE)
      tryCatch(shiny::showNotification(
        "\U0001F5DC Compacting context\u2026 (a few seconds)",
        id = "ca_compact_progress", duration = NULL, type = "message",
        session = session), error = function(e) NULL)
      later::later(function() {
        ok <- tryCatch({
          full_compact(chat, model = cm,
                       instructions = if (nzchar(instr)) instr else NULL)
          TRUE
        }, error = function(e) FALSE)
        if (ok) .session_sync_context(chat, cwd, shiny::isolate(state$session_id), "compact")
        tryCatch(shiny::removeNotification("ca_compact_progress", session = session),
                 error = function(e) NULL)
        tryCatch(shinychat::chat_append("chat",
          if (ok) "\u2705 Context compacted." else "\u274C Compact failed.",
          role = "assistant", session = session), error = function(e) NULL)
        if (!is.null(state)) shiny::isolate(state$busy <- FALSE)
      }, delay = 0.15)
      return(invisible(NULL))   # feedback appended from the deferred callback
    },

    clear = tryCatch(chat$set_turns(list()), error = function(e) NULL),

    rewind = tryCatch(truncate_chat_turns(chat, res$keep), error = function(e) NULL),

    # "append": nothing to do here; feedback appended below.
    NULL
  )

  if (isTRUE(res$action %in% c("clear", "rewind"))) {
    .session_sync_context(chat, cwd, shiny::isolate(state$session_id), res$action)
    .genui_after_history_change(settings, chat, request_ids_before, cwd,
                                shiny::isolate(state$session_id))
  }

  # Append feedback to chat (NULL means the command handled its own UI, e.g. modal
  # returned early). Use the string + role form (NOT a Turn object): shinychat's
  # React build renders a plain string reliably.
  if (!is.null(feedback) && nzchar(feedback)) {
    tryCatch(
      shinychat::chat_append("chat", feedback, role = "assistant",
                             session = session),
      error = function(e) NULL)
  }

  invisible(NULL)
}

# ---------------------------------------------------------------------------
# Slash command registration (shinychat native API)
# ---------------------------------------------------------------------------

# Register all slash commands on a chat_server() module via $slash_command().
# Called once from server_chat() when chat_server_mod is available.
# Replaces the old ca_slash_commands sendCustomMessage + agent.js dropdown.
.register_slash_commands <- function(mod, chat, settings, state, session, cwd,
                                     is_running = function() FALSE) {
  force(mod); force(chat); force(settings); force(state); force(session); force(cwd)
  force(is_running)

  # /model -- open model picker modal (no args) or switch directly (with args)
  mod$slash_command("model", "Switch model", function(content) {
    args <- if (missing(content)) "" else trimws(content@user_text)
    cur  <- tryCatch(chat$get_model(), error = function(e) settings$model %||% "?")
    if (!nzchar(args)) {
      tiers <- settings$tier_models %||% list()
      choices <- if (length(tiers)) {
        stats::setNames(unlist(tiers),
          vapply(names(tiers), function(nm)
            sprintf("%s  (%s)", nm, tiers[[nm]]), character(1)))
      } else stats::setNames(cur, cur)
      shiny::showModal(shiny::modalDialog(
        title = "Switch model",
        shiny::radioButtons("ca_model_pick", NULL,
          choices  = choices,
          selected = if (cur %in% unlist(tiers)) cur else unlist(tiers)[1L] %||% cur),
        footer = shiny::tagList(
          shiny::modalButton("Cancel"),
          shiny::actionButton("ca_model_pick_confirm", "Switch", class = "btn-primary")
        ),
        easyClose = TRUE
      ))
      mod$append(sprintf("**/model** -- pick a model in the popup to switch."),
                 role = "assistant")
    } else {
      result <- .shiny_switch_model(
        chat, settings, args, cwd,
        running = isTRUE(tryCatch(is_running(), error = function(e) FALSE)))
      if (isTRUE(result$ok)) {
        settings$model <- result$model
        settings$worker_backend <- result$worker_backend
        state$settings_changed <- state$settings_changed + 1L
        mod$append(paste0("OK Switched to `", result$model, "`"), role = "assistant")
      } else {
        if (isTRUE(result$fatal)) {
          state$busy <- TRUE
          session$sendCustomMessage("ca_input_busy", list(busy = TRUE))
        }
        mod$append(paste0("ERR ", result$message), role = "assistant")
      }
    }
  })

  # /compact [instructions] -- compact context, optional focus instructions
  mod$slash_command("compact", "Compact the context", function(content) {
    instr <- tryCatch(trimws(content@user_text %||% ""), error = function(e) "")
    tryCatch({
      full_compact(chat, model = .resolve_compact_model(chat, settings),
                   instructions = if (nzchar(instr)) instr else NULL)
      .session_sync_context(chat, cwd, shiny::isolate(state$session_id), "compact")
      mod$append("OK Context compacted.", role = "assistant")
    }, error = function(e)
      mod$append(paste0("ERR Compact failed: ", conditionMessage(e)), role = "assistant"))
  })

  # /clear -- clear UI + client history
  mod$slash_command("clear", "Clear chat history", function() {
    tryCatch(chat$set_turns(list()), error = function(e) NULL)
    .session_sync_context(chat, cwd, shiny::isolate(state$session_id), "clear")
    mod$clear(
      messages       = list(list(role = "assistant", content = "OK History cleared.")),
      client_history = "keep"   # already cleared above
    )
  })

  # /rewind [N] -- rewind N exchanges
  mod$slash_command("rewind", "Rewind N exchanges", function(content) {
    args   <- trimws(content@user_text)
    n_back <- suppressWarnings(as.integer(args))
    if (is.na(n_back) || n_back < 1L) n_back <- 1L
    cur    <- length(tryCatch(chat$get_turns(), error = function(e) list()))
    keep   <- max(0L, cur - 2L * n_back)
    kept   <- tryCatch(truncate_chat_turns(chat, keep), error = function(e) cur)
    .session_sync_context(chat, cwd, shiny::isolate(state$session_id), "rewind")
    mod$append(sprintf("<<< Rewound %d exchange(s); %d turns kept.", n_back, kept),
               role = "assistant")
  })

  # Skills -- register each installed skill as a slash command
  tryCatch({
    metas <- list_skills_meta(cwd, settings$skills)
    for (nm in names(metas)) {
      local({
        skill_name <- nm
        skill_desc <- metas[[nm]]$description %||% ""
        has_args   <- nzchar(metas[[nm]]$argument_hint %||% "")
        if (has_args) {
          mod$slash_command(skill_name, skill_desc, function(content) {
            args   <- trimws(content@user_text)
            prompt <- tryCatch(load_skill_prompt(skill_name, args, cwd, settings$skills),
                               error = function(e) paste0("/", skill_name, " ", args))
            # Inject skill prompt directly into the chat (as a user turn)
            tryCatch(chat$chat(prompt), error = function(e) NULL)
          })
        } else {
          mod$slash_command(skill_name, skill_desc, function() {
            prompt <- tryCatch(load_skill_prompt(skill_name, "", cwd, settings$skills),
                               error = function(e) paste0("/", skill_name))
            tryCatch(chat$chat(prompt), error = function(e) NULL)
          })
        }
      })
    }
  }, error = function(e) NULL)

  invisible(NULL)
}
