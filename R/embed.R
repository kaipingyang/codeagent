# Embedding codeagent in a host Shiny app.
#
# codeagent_app() is a complete app. A host that already has its own page --
# its own panels, its own tools -- needs the same chat engine without the
# rest: streaming with compaction and interrupt, the approval / question bar,
# the generative UI canvas, Data Shield, and per-turn session saving. The
# pieces below expose exactly that engine; codeagent_app() is built on the
# same session core (.codeagent_session_server()).
#
# The chat input id is fixed to "chat" and the interaction bar renders into
# output "ca_interaction_ui": the server modules address both by name.

#' Chat UI for a host app that embeds codeagent
#'
#' A `shinychat::chat_ui()` configured the way [codeagent_server()] expects:
#' the input id is `"chat"`, the approval / question bar sits above the input
#' (it renders into output `ca_interaction_ui`), cancel is enabled, tool
#' calls are grouped per tool, and the chat fills the width of its container
#' (`width = "100%"`; shinychat alone caps it at 760px, so widening a sidebar
#' left the input at that width). Pass `width =` to cap it again. Place it
#' anywhere in the host page, together with [codeagent_head_assets()].
#'
#' @param ... Further arguments passed to [shinychat::chat_ui()]; they override
#'   the defaults described above (except `id`).
#' @param greeting Optional greeting (markdown or HTML string, or a
#'   [shinychat::chat_greeting()]). A string is shown as a persistent greeting.
#' @param footer Optional extra UI placed under the interaction bar.
#' @param history If `TRUE`, the chat is driven by shinychat's conversation
#'   history (history selector, Edit and Retry, restore on reload); pair it
#'   with `codeagent_server(history = shinychat::history_options(...))`, which
#'   unlocks the send box. `FALSE` (default) for no history or
#'   `history = "codeagent"`.
#' @param empty_layout `"bottom"` (default): the input sits at the bottom of the
#'   chat from the start. `"center"`: while the conversation is empty, the
#'   greeting and the input sit together in the middle of the chat (as most
#'   chat assistants open); from the first message on the input is at the
#'   bottom. Needs [codeagent_head_assets()].
#' @param empty_below Optional UI shown under the input only while the
#'   conversation is empty (e.g. starter suggestions: elements with class
#'   `suggestion` are sent when clicked, as in a greeting).
#' @param voice `TRUE` adds a microphone button to the input row. It uses the
#'   browser's own speech recognition (Web Speech API: Chrome and Edge send
#'   the audio to their vendor's recognition service); the words it hears are
#'   added to the input, not sent. Browsers without speech recognition do not
#'   show the button. Pair it with [codeagent_server()], which fills the input.
#' @return A Shiny tag.
#' @seealso [codeagent_server()], [codeagent_canvas_ui()]
#' @export
codeagent_chat_ui <- function(..., greeting = NULL, footer = NULL, history = FALSE,
                              empty_layout = c("bottom", "center"), empty_below = NULL,
                              voice = FALSE) {
  empty_layout <- match.arg(empty_layout)
  stopifnot(is.logical(voice), length(voice) == 1L, !is.na(voice))
  args <- list(
    id            = "chat",
    fill          = TRUE,
    drawer        = FALSE,
    show_history  = isTRUE(history),
    # TRUE: the send box waits until the history owner (codeagent_server(
    # history = )) announces itself; FALSE: no owner, never locked.
    history       = isTRUE(history),
    enable_cancel = TRUE,
    tool_grouping = "tool",
    width         = "100%",
    `aside-favicon` = "false",
    footer = htmltools::tagList(
      if (!is.null(empty_below)) htmltools::tags$div(class = "ca-chat-empty-below", empty_below),
      .tool_progress_ui(), .history_hint_ui(), shiny::uiOutput("ca_interaction_ui"), footer)
  )
  if (!is.null(greeting)) {
    args$greeting <- if (is.character(greeting))
      shinychat::chat_greeting(greeting, persistent = TRUE) else greeting
  }
  extra <- list(...)
  extra$id <- NULL
  # Voice: a microphone in the input row (inst/www/voice.js); the text it
  # hears goes into the input, not sent (codeagent_server() handles it).
  if (isTRUE(voice)) {
    mic <- .voice_button_ui("btn ca-voice-btn ca-dsh-voice-btn")
    extra$toolbar_input <- if (is.null(extra$toolbar_input)) bslib::toolbar(class = "ca-voice-toolbar", mic)
      else htmltools::tagList(extra$toolbar_input, mic)
  }
  ui <- do.call(shinychat::chat_ui, utils::modifyList(args, extra))
  if (identical(empty_layout, "center")) ui <- htmltools::tagAppendAttributes(ui, class = "ca-chat-center")
  ui
}

#' Generative UI canvas for a host app
#'
#' The container [codeagent_server()] mounts canvas components into, with its
#' "Refresh data" toolbar. Put it wherever the host wants the canvas (a card, a
#' tab, a sidebar) and pass the same `canvas` options to [codeagent_server()].
#' Only one canvas per page. The canvas's Content Security Policy (`csp`) applies
#' to the whole host page: if the host itself shows external images, media or
#' frames, pass `canvas_options(csp = FALSE)` or a policy string that allows them.
#'
#' @param canvas Options from [canvas_options()].
#' @return A Shiny tag.
#' @export
codeagent_canvas_ui <- function(canvas = canvas_options()) {
  if (!inherits(canvas, "codeagent_canvas_options"))
    stop("`canvas` must come from canvas_options().", call. = FALSE)
  csp <- if (isTRUE(canvas$csp)) .GENUI_CSP else
    if (is.character(canvas$csp)) canvas$csp else NULL
  htmltools::tagList(
    if (!is.null(csp)) htmltools::tags$head(htmltools::tags$meta(
      `http-equiv` = "Content-Security-Policy", content = csp)),
    # One fill column: the toolbar keeps its height and the canvas pane takes
    # the rest and scrolls, so the host never grows a second scrollbar.
    htmltools::div(
      class = "html-fill-container html-fill-item",
      style = "height:100%;min-height:0;display:flex;flex-direction:column;",
      htmltools::div(
        class = "ca-genui-toolbar",
        bslib::toolbar(
          bslib::toolbar_input_button(
            "ca_genui_refresh", "Refresh data", icon = shiny::icon("rotate"),
            show_label = TRUE,
            tooltip = "Redraw every component from the current data frames"),
          align = "right")
      ),
      htmltools::div(
        class = "html-fill-item ca-genui-pane",
        style = "flex:1 1 auto;min-height:0;overflow:auto;",
        htmltools::div(
          id = .GENUI_CANVAS_ID, class = "genui-canvas",
          `data-placeholder` = "Canvas components will appear here.")
      )
    )
  )
}

#' Browser assets for a host app that embeds codeagent
#'
#' Registers codeagent's static resource path and returns its `<head>` assets
#' (input busy state, tool-card styles, syntax highlighting). Include once in
#' the host UI, together with a [codeagent_server()] call in the server: the
#' assets keep the chat's message box locked until that server reports it
#' ready, so without it the box stays locked.
#'
#' @return A `tags$head()` tag.
#' @export
codeagent_head_assets <- function() {
  www <- system.file("www", package = "codeagent")
  if (nzchar(www)) shiny::addResourcePath("codeagent-www", www)
  head_assets()
}

#' Saved conversations for a host app that embeds codeagent
#'
#' The list of this workspace's saved conversations (newest first, by their
#' first message) with "New" and "Delete" buttons, as in [codeagent_app()]'s
#' Sessions panel. Clicking one restores it into the chat -- tool cards and the
#' canvas included. Put it wherever the host wants it (a sidebar, an
#' accordion) and pass `sessions = TRUE` to [codeagent_server()]. Only one per
#' page.
#'
#' Conversations are saved per turn under `CODEAGENT_HOME`, keyed by the
#' client's working directory (`cwd`): give each user a fixed `cwd` so the
#' list survives a restart of the app process and holds only that user's
#' conversations. A page always opens on a new conversation.
#'
#' @param title Heading above the list, or `NULL` for none.
#' @return A Shiny tag.
#' @seealso [codeagent_server()]
#' @export
codeagent_sessions_ui <- function(title = "History") {
  htmltools::div(
    class = "ca-sessions",
    if (!is.null(title)) htmltools::tags$h6(class = "mb-2", title),
    htmltools::div(
      class = "d-flex gap-2 mb-2",
      shiny::actionButton("new_session", "New",
                          class = "btn-outline-secondary btn-sm flex-fill"),
      shiny::actionButton("delete_session_btn", "Delete",
                          class = "btn-outline-danger btn-sm flex-fill")),
    shiny::uiOutput("session_list_ui"))
}

#' Permission mode switch for a host app
#'
#' A small radio group the user switches the session's permission mode with,
#' for example between asking before every change and running without asking.
#' Pass the same `modes` to [codeagent_server()]. Only one per page.
#'
#' @param modes Named character vector: label -> mode. Modes: `"default"` (ask
#'   before tools that change something), `"accept_edits"` (file edits run,
#'   other changes ask), `"bypass"` (nothing asks), `"dont_ask"` (what would
#'   ask is refused).
#' @param selected The mode selected at start (default: the first).
#' @param label Optional label shown before the choices.
#' @return A Shiny tag.
#' @seealso [codeagent_server()]
#' @export
codeagent_mode_ui <- function(modes = c("Ask before changes" = "default",
                                        "Run without asking" = "bypass"),
                              selected = NULL, label = NULL) {
  .check_host_modes(modes)
  htmltools::div(class = "ca-mode-switch small",
    shiny::radioButtons("ca_perm_mode", label, choices = modes,
                        selected = selected %||% unname(modes[[1L]]), inline = TRUE))
}

.HOST_MODES <- c("default", "accept_edits", "bypass", "dont_ask")

.check_host_modes <- function(modes) {
  if (!is.character(modes) || !length(modes) || is.null(names(modes)) ||
      any(!nzchar(names(modes))) || any(!modes %in% .HOST_MODES))
    stop("`modes` must be a named character vector of ",
         paste0('"', .HOST_MODES, '"', collapse = ", "), ".", call. = FALSE)
  invisible(TRUE)
}

#' Run codeagent's chat engine inside a host Shiny app
#'
#' Wires the same server side that [codeagent_app()] uses -- streaming with
#' per-turn compaction, stop / ESC interrupt, `/skill` commands, hooks, token
#' budget and per-turn session saving; the approval and question bar
#' (`AskUserQuestion`); the generative UI canvas; and Data Shield -- to a
#' client the host built for this Shiny session. Pair it with
#' [codeagent_chat_ui()] and [codeagent_head_assets()], and with
#' [codeagent_canvas_ui()] when `canvas` is given.
#'
#' Build the client per session with `codeagent_client(..., register_tools =
#' FALSE)`; tools are registered once the UI has flushed, after the Shiny
#' approval / question callbacks exist, so the interactive tools are created
#' in their UI-gated form. Select built-in tools with the client's `tools=`.
#'
#' @param input,output,session The Shiny server arguments.
#' @param client A [codeagent_client()] built for this session.
#' @param tools Host tools (a list of `ellmer::tool()` definitions). Each must
#'   have a capability in `tool_meta`. They are registered after the built-in
#'   tools, with codeagent's result normalization, behind the permission gate
#'   and Data Shield.
#' @param tool_meta Named list or character vector: host tool name ->
#'   capability (`"read"`, `"write"`, `"exec"` or `"net"`).
#' @param canvas `NULL` (no canvas) or [canvas_options()] to enable the
#'   generative UI canvas; place [codeagent_canvas_ui()] in the page. With a
#'   `tools=` selection on the client, include `"genui"` in it.
#' @param history Conversation history: `NULL` (default, none);
#'   [shinychat::history_options()] for shinychat's history (list, switch, new,
#'   rename, delete, Edit and Retry branches, restore on reload -- set
#'   `codeagent_chat_ui(history = TRUE)`); or `"codeagent"` for codeagent's own
#'   list ([codeagent_sessions_ui()]). With shinychat's history the browser is
#'   sent only what the user saw (Data Shield output gate applied, no injected
#'   context), but the store keeps the model's context too, as codeagent's own
#'   session log ([save_session()]) does: the model's turns as sent and
#'   received (raw text before the output gate, thinking, the injected
#'   `<system-reminder>` blocks with working directory, memories and
#'   `on_user_prompt` context, tool results) and the system prompt, plus each
#'   message exactly as the user typed or attached it (also a message the
#'   input gate then blocked or redacted). That is what lets opening, editing
#'   or retrying continue from the right context. Put the store where the
#'   session log may live (server-side, per user). codeagent's session id and
#'   the canvas are saved with each exchange. With a Data Shield,
#'   `title = "auto"` is turned off (a model-written title is shown ungated)
#'   and the title is the first user message. A host title
#'   `function(recorded_turns)` is kept, with or without a shield; it receives
#'   the turns without the injected `<system-reminder>` blocks, so the user
#'   turns carry only the user's words. Under a shield the title it returns
#'   passes the output gate; if the gate would change it, the title is the
#'   first user message. Without a shield, an `"auto"` title is
#'   written by the model from the first exchange as recorded,
#'   `<system-reminder>` included. A chat UI
#'   built with `history = TRUE` is released when `history` is not a
#'   [shinychat::history_options()].
#' @param greeting With `history`: the greeting shown again on a new
#'   conversation (the one given to [codeagent_chat_ui()]).
#' @param modes `NULL` (the client's permission mode, fixed) or the named
#'   modes of [codeagent_mode_ui()] (place it in the page): the user switches the
#'   session's permission mode between them; not while a reply is running.
#' @param on_restore Optional `function(chat)` called after a saved
#'   conversation is opened from the history (either backend), with the Chat
#'   holding the restored context -- e.g. to show its last result in the host's
#'   own panels.
#' @param on_tool_open Optional `function(result)` called when the user opens
#'   (expands) a tool card in the chat -- live or in a restored conversation --
#'   with that card's `ellmer::ContentToolResult`, e.g. to show the result in
#'   the host's own panel. Only results with an HTML display
#'   (`extra$display$html`) are reported.
#' @param on_user_prompt Optional `function(text)` called with what the user
#'   typed before each turn reaches the model -- the host side of Claude Code's
#'   `UserPromptSubmit` hook. Return `NULL` to proceed unchanged, a character
#'   string to add it as context to this turn (the user's text is never
#'   changed), or `list(action = "block", message = )` to stop the turn.
#'   Typical use: facts the host knows that save the model a tool call (e.g.
#'   what a project contains), sent once with the first turn. It may also
#'   return a promise of such a string when the facts are still being prepared:
#'   the turn's first model request waits for it, at most `prompt_wait`
#'   seconds (the turn then goes on without it). A promise can only add
#'   context; to block the turn, return the block list directly.
#' @param prompt_wait Seconds a promise returned by `on_user_prompt` is waited
#'   for (default 30).
#' @param context_first Logical. `FALSE` (default): the model gets the user's
#'   text, then the per-turn system-reminder (date and time, ...) and the
#'   context `on_user_prompt` added, as a separate text part of the same user
#'   message. `TRUE`: that part (the context first, then the reminder) before
#'   the user's text. Use it when the context is the same in
#'   every conversation (e.g. what a project contains): it then becomes part
#'   of the prompt prefix the provider caches across conversations, which the
#'   user's words and the minute-stamped reminder in front of it prevent.
#'   What the user sees, titles and the history are the same either way.
#' @param on_turn_end Optional `function(info)` called when a turn has
#'   finished, to offer the user next steps. `info` is a list: `prompt` (what
#'   the user typed), `text` (the reply's text) and `tools` (one list per tool
#'   call of the turn: `name`, `arguments`, `value`, `error` (logical),
#'   `extra`). Return `NULL` for nothing, or a character vector of up to 4
#'   suggestions -- each value is the message sent when the user clicks it, its
#'   name (optional) the button's label. They are shown as buttons under the
#'   reply (shinychat suggestions); they are not sent to the model.
#' @param workspace `NULL` (no workspace tabs) or [workspace_options()]: place
#'   [codeagent_workspace_ui()] in the page. Each opened tool result, file or
#'   host content gets its own tab; open tabs with the returned `ws`. Without an
#'   `on_tool_open`, opening a tool card in the chat opens its result tab.
#' @param form_widgets How AskUserForm fields are drawn: `NULL` (Shiny's own
#'   controls), preset names in priority order (`"shiny.element"`,
#'   `"shinyWidgets"`), or a list mixing presets, your own presets (a named list
#'   of field type -> `function(id, label, value, choices, field)`) and named
#'   per-type widgets, e.g. `list("shiny.element", date = my_date)`. For each
#'   field type: a named entry, then the presets in order, then Shiny's control.
#'   A widget's value must come back as `input[[id]]` in the shape of Shiny's
#'   control for that type. A preset whose package is not installed is skipped
#'   with a warning. Types: text, textarea, number, select, multiselect,
#'   checkbox, date (grouping is always drawn by codeagent).
#' @param sessions Deprecated: `TRUE` is `history = "codeagent"`.
#' @param themes `NULL` (the page keeps its theme) or a named list, theme
#'   name -> a bslib theme or a [codeagent_theme()] style name (e.g.
#'   `list(default = bslib::bs_theme(version = 5), dsh = "dsh")`); place
#'   [codeagent_theme_ui()] with the same names in the page. The user switches
#'   the page's theme while the session runs; the page structure, chat and tabs
#'   stay. The page must be built with a bslib theme.
#' @param on_theme Optional `function(name)` called after the user switched
#'   the theme, e.g. to remember the choice for their next visit.
#' @return Invisibly, a list with `state` (the session `reactiveValues`),
#'   `stream_task` (the `ExtendedTask`), `chat`, `settings` and, with
#'   `workspace`, `ws`: `ws$open(kind, content_id, title = NULL, reveal = TRUE)`,
#'   `ws$close(tab)`, `ws$focus(tab)`, `ws$pin(tab, pinned = TRUE)`, `ws$retitle(tab, title)`, and the
#'   reactive reads `ws$active()` and `ws$tabs()`.
#' @seealso [codeagent_chat_ui()], [codeagent_canvas_ui()],
#'   [codeagent_sessions_ui()], [codeagent_app()]
#' @export
codeagent_server <- function(input, output, session, client, tools = list(),
                             tool_meta = list(), canvas = NULL,
                             history = NULL, greeting = NULL,
                             modes = NULL, on_restore = NULL,
                             on_tool_open = NULL, on_user_prompt = NULL, workspace = NULL,
                             sessions = FALSE, themes = NULL, on_theme = NULL,
                             form_widgets = NULL, prompt_wait = 30, on_turn_end = NULL,
                             context_first = FALSE) {
  .form_widgets_resolve(form_widgets)   # fail early on a bad spec
  if (!is.numeric(prompt_wait) || length(prompt_wait) != 1L || is.na(prompt_wait) || prompt_wait < 0)
    stop("`prompt_wait` must be a non-negative number of seconds.", call. = FALSE)
  if (!is.logical(context_first) || length(context_first) != 1L || is.na(context_first))
    stop("`context_first` must be TRUE or FALSE.", call. = FALSE)
  if (!inherits(client, "CodeagentClient"))
    stop("`client` must be a CodeagentClient (see codeagent_client()).", call. = FALSE)
  if (!is.null(canvas) && !inherits(canvas, "codeagent_canvas_options"))
    stop("`canvas` must be NULL or come from canvas_options().", call. = FALSE)
  if (!is.logical(sessions) || length(sessions) != 1L || is.na(sessions))
    stop("`sessions` must be TRUE or FALSE.", call. = FALSE)
  if (!is.null(modes)) .check_host_modes(modes)
  if (!is.null(themes)) .check_host_themes(themes)
  if (!is.null(on_theme) && !is.function(on_theme))
    stop("`on_theme` must be NULL or a function(name).", call. = FALSE)
  if (!is.null(on_restore) && !is.function(on_restore))
    stop("`on_restore` must be NULL or a function(chat).", call. = FALSE)
  if (!is.null(on_turn_end) && !is.function(on_turn_end))
    stop("`on_turn_end` must be NULL or a function(info).", call. = FALSE)
  if (!is.null(on_tool_open) && !is.function(on_tool_open))
    stop("`on_tool_open` must be NULL or a function(result).", call. = FALSE)
  if (!is.null(workspace) && !inherits(workspace, "codeagent_workspace_options"))
    stop("`workspace` must be NULL or come from workspace_options().", call. = FALSE)
  if (isTRUE(sessions) && is.null(history)) history <- "codeagent"
  if (!is.null(history) && !identical(history, "codeagent") &&
      !inherits(history, "chat_history_config"))
    stop("`history` must be NULL, \"codeagent\" or shinychat::history_options().",
         call. = FALSE)
  .check_host_tools(tools, tool_meta)
  # One live browser session per client: a second session on the same Chat
  # would rebind the approval / question / form callbacks and the canvas to
  # itself, so prompts meant for one user would show in another's page. A
  # reload (the previous session closed) may take the client over.
  prev <- attr(client$chat, "codeagent_server_session")
  if (!is.null(prev) && !identical(prev, session) &&
      !isTRUE(tryCatch(prev$isClosed(), error = function(e) TRUE)))
    stop("This client is already serving another open Shiny session. Build one ",
         "client per session (inside the server function).", call. = FALSE)
  attr(client$chat, "codeagent_server_session") <- session
  if (!is.null(canvas) && !.tool_spec_allows_genui(client$settings$tools_spec))
    warning("[codeagent] `canvas` was given but the client's `tools=` selection ",
            "leaves out the canvas tools, so the model cannot draw. Add \"genui\" ",
            "to `tools=`.", call. = FALSE)
  host_pending <- new.env(parent = emptyenv())   # a promise on_user_prompt returned
  if (!is.null(on_user_prompt)) {
    if (!is.function(on_user_prompt))
      stop("`on_user_prompt` must be NULL or a function(text).", call. = FALSE)
    client$settings$hooks_registry <- .host_prompt_hook(client$settings$hooks_registry, on_user_prompt, host_pending)
  }
  core <- .codeagent_session_server(
    input, output, session, client,
    canvas = canvas, canvas_explicit = !is.null(canvas), per_session = TRUE,
    tools_ready = FALSE, host_tools = tools, tool_meta = tool_meta,
    settings_overrides = list(form_widgets = form_widgets, host_prompt_pending = host_pending,
                              host_prompt_wait = prompt_wait, host_turn_end = on_turn_end,
                              host_context_first = context_first))
  # shinychat slash-command typeahead for skills and local commands ("/").
  server_slash(input, session, cwd = core$settings$cwd %||% getwd(),
               stream_task = core$stream_task, chat = client$chat,
               settings = core$settings, state = core$state,
               start_turn = core$start_turn)
  if (identical(history, "codeagent"))
    server_sessions(input, output, session, chat = client$chat,
                    cwd = core$settings$cwd %||% getwd(), state = core$state,
                    stream_task = core$stream_task, settings = core$settings,
                    default_greeting = FALSE, on_restore = on_restore)
  if (inherits(history, "chat_history_config"))
    .enable_shinychat_history(input, session, client$chat, core, history,
                              greeting = greeting, on_restore = on_restore)
  else .history_release_composer(session)
  if (!is.null(modes))
    .serve_host_modes(input, client$chat, core, modes)
  if (!is.null(themes)) .serve_host_themes(input, session, themes, on_theme)
  .serve_voice_text(input, session)   # codeagent_chat_ui(voice = TRUE)
  ws <- NULL
  if (!is.null(workspace))
    ws <- .workspace_server(input, output, session, core$state, workspace,
                            chat = client$chat, cwd = core$settings$cwd %||% getwd())
  if (is.function(on_tool_open))
    shiny::observeEvent(input$ca_tool_open, {
      res <- .find_tool_result(client$chat$get_turns(), input$ca_tool_open$id)
      if (!is.null(res)) tryCatch(on_tool_open(res), error = function(e)
        .ui_toast(paste0("Showing the tool result failed: ", conditionMessage(e)), "warning"))
    }, ignoreInit = TRUE)
  else if (!is.null(ws))
    shiny::observeEvent(input$ca_tool_open, {
      id <- input$ca_tool_open$id
      res <- .find_tool_result(client$chat$get_turns(), id)
      if (!is.null(res)) ws$open("result", id, title = .ws_result_title(res))
    }, ignoreInit = TRUE)
  # codeagent_chat_ui(empty_below =): a clicked starter (class suggestion,
  # outside shinychat's messages, so shinychat does not handle it) is sent
  shiny::observeEvent(input$ca_starter, {
    txt <- as.character(input$ca_starter$text %||% "")[1]
    if (!is.na(txt) && nzchar(trimws(txt)))
      shinychat::update_chat_user_input("chat", value = txt, submit = TRUE, session = session)
  })
  session$onFlushed(function() core$ready(), once = TRUE)
  invisible(list(state = core$state, stream_task = core$stream_task,
                 chat = client$chat, settings = core$settings, ws = ws))
}

# A promise from the host's on_user_prompt, as the text to add (NULL when it
# fails or takes longer than `secs`: the turn goes on without it).
.await_host_context <- function(p, secs = 30) {
  promises::promise(function(resolve, reject) {
    done <- FALSE
    finish <- function(v) if (!done) { done <<- TRUE; resolve(v) }
    later::later(function() finish(NULL), secs)
    promises::then(p, function(v) {
      txt <- if (is.character(v)) paste(v[!is.na(v)], collapse = "\n") else if (is.list(v)) v$additional_context
      finish(if (length(txt) && nzchar(txt)) txt else NULL)
    }, onRejected = function(e) finish(NULL))
  })
}

# The host's on_user_prompt as a UserPromptSubmit hook, added to the client's
# hook registry (one is made when settings declared none).
.host_prompt_hook <- function(registry, fn, pending = NULL) {
  reg <- registry %||% HookRegistry$new()
  reg$register(HookEvent$USER_PROMPT_SUBMIT, function(message) {
    out <- fn(message)
    if (is.null(out)) return(NULL)
    # still being prepared: the turn waits for it before its first request
    # (.await_host_context(), server_chat.R)
    if (promises::is.promise(out)) {
      if (is.environment(pending)) pending$p <- out
      return(NULL)
    }
    if (is.list(out)) return(out)
    txt <- paste(as.character(out), collapse = "\n")
    if (nzchar(txt)) list(action = "add_context", additional_context = txt)
  }, timeout_ms = 5000L)
  reg
}

.check_host_tools <- function(tools, tool_meta) {
  if (!is.list(tools) || (length(tools) &&
      !all(vapply(tools, function(t) inherits(t, "ellmer::ToolDef"), logical(1L)))))
    stop("`tools` must be a list of ellmer::tool() definitions.", call. = FALSE)
  names_ <- vapply(tools, function(t) t@name, character(1L))
  meta <- as.list(tool_meta)
  missing <- setdiff(names_, names(meta))
  if (length(missing))
    stop("Declare a capability in `tool_meta` for host tool(s): ",
         paste(missing, collapse = ", "),
         " (\"read\", \"write\", \"exec\" or \"net\").", call. = FALSE)
  caps <- c("read", "write", "exec", "net")
  bad <- names(meta)[!vapply(meta, function(m)
    is.character(m) && length(m) == 1L && !is.na(m) && m %in% caps, logical(1L))]
  if (length(bad))
    stop("`tool_meta` must map each tool to one of \"read\", \"write\", \"exec\", ",
         "\"net\"; invalid for: ", paste(bad, collapse = ", "), ".", call. = FALSE)
  builtin <- intersect(names_, names(.TOOL_META))
  if (length(builtin))
    stop("Host tool name(s) clash with codeagent built-in tools: ",
         paste(builtin, collapse = ", "), ". Rename them.", call. = FALSE)
  invisible(TRUE)
}

# Host tools: declared capability, then registration. Called from
# .register_all_tools() (settings$host_tools), so result normalization, input
# hooks, disallowed_tools, the gate and the shield cover them like built-ins.
.register_host_tools <- function(chat, tools, tool_meta) {
  if (!length(tools)) return(invisible(chat))
  meta <- as.list(tool_meta)
  for (tool in tools) {
    register_tool_meta(tool@name, meta[[tool@name]])
    chat$register_tool(tool)
  }
  invisible(chat)
}

# The per-session engine shared by codeagent_app() and codeagent_server().
# Returns the session state, the stream task, the (updated) settings, and
# ready(): the deferred initialization to run once the UI has flushed. It
# returns TRUE when this session got a live canvas.
.codeagent_session_server <- function(input, output, session, client,
                                      canvas = NULL, canvas_explicit = FALSE,
                                      per_session = TRUE, tools_ready = FALSE,
                                      host_tools = list(), tool_meta = list(),
                                      drawer_id = NULL, settings_overrides = list()) {
  chat <- client$chat
  settings <- client$settings
  for (nm in names(settings_overrides)) settings[[nm]] <- settings_overrides[[nm]]
  settings$host_tools     <- host_tools
  settings$host_tool_meta <- tool_meta
  cwd <- settings$cwd %||% getwd()

  # Generative UI canvas: an adapter per Chat, created cheaply here and
  # prepared in ready(). A shared pre-built client keeps one adapter on its
  # Chat, so a second browser session poisons it instead of silently taking
  # over the first session's canvas.
  if (!is.null(canvas) && .genui_wanted(settings, per_session = per_session,
                                        options = canvas, explicit = canvas_explicit)) {
    adapter <- attr(chat, "codeagent_genui") %||%
      GenUIAdapter$new(prepare = FALSE, options = canvas)
    attr(chat, "codeagent_genui") <- adapter
    settings$genui <- adapter
  }

  # SessionEnd hook (CC parity) and filesystem-watch hooks; release the Data
  # Shield's sensitive state at teardown (close() is idempotent).
  local({
    sess_hooks <- tryCatch(settings$hooks_registry, error = function(e) NULL)
    watch_handle <- tryCatch(.start_hook_watchers(sess_hooks, cwd = cwd),
                             error = function(e) NULL)
    session$onSessionEnded(function() {
      if (!is.null(watch_handle)) tryCatch(watch_handle$stop(), error = function(e) NULL)
      if (!is.null(sess_hooks))
        tryCatch(sess_hooks$run_session_end("other", list()),
                 error = function(e) NULL)
      sh <- tryCatch(settings$data_shield_engine, error = function(e) NULL)
      if (inherits(sh, "DataShield")) tryCatch(sh$close(), error = function(e) NULL)
    })
  })

  state <- shiny::reactiveValues(
    session_id      = tryCatch(.generate_uuid_v4(), error = function(e) "default"),
    initializing    = TRUE,       # deferred tool registration in progress -> gate input
    history_ready   = NA,         # FALSE: shinychat history not decided yet -> gate input
    init_step       = "Loading tools & skills\u2026",
    iteration       = 0L,
    interrupt       = FALSE,
    main_output     = NULL,
    ws_layout       = NULL,       # workspace tabs (codeagent_workspace_ui)
    ws_epoch        = 0L,
    tool_output_handler = NULL,   # set by a workspace layout (dsh)
    settings_changed = 0L,
    sessions_dirty  = 0L,
    pending_interaction = NULL,   # approval / question / form shown now
    interaction_queue = NULL,     # requests waiting behind it
    compaction_ctrl = CompactionController$new(),
    budget_tracker  = BudgetTracker$new(),
    resource_state  = ContentReplacementState$new()
  )

  # Interaction bar + promise-returning ask callbacks, stashed in settings
  # BEFORE ready() registers tools, so the interactive tools (Write/Edit/Bash/
  # RunR + AskUserQuestion) are built in their async, UI-gated form.
  interaction <- server_interaction(input, output, session, state,
                                    form_widgets = settings$form_widgets)
  settings$shiny_ask_fn          <- interaction$ask_fn
  settings$shiny_ask_question_fn <- interaction$ask_question_fn
  settings$shiny_ask_form_fn     <- interaction$ask_form_fn
  # host tools ask forms through codeagent_ask_form() (R/host_ask_form.R)
  session$userData$codeagent_ask_form_fn <- interaction$ask_form_fn
  if (inherits(client$data_shield, "DataShield"))
    client$data_shield$set_egress_ask(interaction$egress_ask_fn)

  turns <- server_chat(input, output, session,
                       chat = chat, settings = settings, state = state,
                       cwd = cwd, drawer_id = drawer_id)
  stream_task <- turns$stream_task
  .genui_server(input, session, settings, stream_task)

  ready <- function() {
    genui_on <- .genui_attach(settings, session)
    if (!isTRUE(tools_ready) || isTRUE(genui_on) || length(host_tools)) {
      err <- tryCatch({ .register_all_tools(chat, settings); NULL },
                      error = function(e) conditionMessage(e))
      if (!is.null(err)) {
        # Fail closed: a partial registration may hold tools built for an
        # ungated chat. Drop them all and keep the input disabled.
        tryCatch(chat$set_tools(list()), error = function(e) NULL)
        state$init_step <- paste0("Tool setup failed: ", err)
        .ui_toast(paste0("codeagent could not set up its tools: ", err), "error")
        return(FALSE)
      }
    }
    if (isTRUE(genui_on))
      tryCatch(.sync_genui_prompt(chat, settings), error = function(e) NULL)
    # Tools attach lazily; (re)install the shield so they capture this session.
    if (inherits(client$data_shield, "DataShield"))
      tryCatch(client$data_shield$install(chat), error = function(e) NULL)
    state$initializing <- FALSE
    isTRUE(genui_on)
  }

  list(state = state, stream_task = stream_task, settings = settings, ready = ready,
       start_turn = turns$start_turn, busy = turns$busy)
}

# Does a `tools=` selection keep the canvas tools? NULL / "everything" does.
.tool_spec_allows_genui <- function(spec) {
  is.null(spec) || isTRUE(spec$all) || any(.genui_tool_names() %in% spec$native)
}

# The session's permission mode follows the host's mode switch. The gate reads
# its mode from the live context, so no tools are re-registered.
.serve_host_modes <- function(input, chat, core, modes) {
  shiny::observeEvent(input$ca_perm_mode, {
    new <- input$ca_perm_mode
    if (!is.character(new) || length(new) != 1L || !new %in% modes) return()
    if (.stream_is_running(core$stream_task)) {
      .ui_toast("The mode changes after the current reply.", "warning")
      return()
    }
    ctx <- tryCatch(.gate_ctx_for(chat), error = function(e) NULL)
    if (is.null(ctx)) return()
    ctx$mode_env$mode <- new
    ctx$mode_env$plan_exit_allowed <- FALSE
  })
}
