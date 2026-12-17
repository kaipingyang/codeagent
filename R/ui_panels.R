#' @title UI Panel Definitions
#' @description Pure UI functions for codeagent_app(). No server logic here.
#' @name ui_panels
#' @keywords internal
NULL

# ---------------------------------------------------------------------------
# Head assets
# ---------------------------------------------------------------------------

head_assets <- function() {
  htmltools::tags$head(
    # Font-Awesome: NOT loaded from a CDN. shiny::icon() (used throughout)
    # brings the bundled {fontawesome} htmlDependency, which also styles the
    # few raw `fa fa-*` classes (tree folder/file, model icon).
    #
    # Prism.js -- syntax highlighting for code/diff tool cards. Vendored locally
    # under inst/www/vendor/prism (core + autoloader + common language grammars)
    # so there is no CDN dependency (offline-safe, CSP-friendly).
    #
    # The Prism CLASSIC THEME stylesheet is deliberately NOT loaded. It styles
    # every `code[class*="language-"]` on the page -- including the blocks
    # shinychat renders inside chat messages -- forcing pure black text, a white
    # emboss text-shadow and Consolas over shinychat's Atom One palette, which
    # is unreadable in dark mode. Token colours live in styles.css, scoped to
    # `.toolcard`; the block surface comes from shinychat's `pre:has(>code.hljs)`.
    htmltools::tags$script(src = "codeagent-www/vendor/prism/prism-core.min.js"),
    htmltools::tags$script(src = "codeagent-www/vendor/prism/prism-autoloader.min.js"),
    # Points the autoloader at the locally vendored grammars.
    htmltools::tags$script(src = "codeagent-www/prism-config.js"),
    htmltools::tags$link(rel = "stylesheet", type = "text/css",
                         href = "codeagent-www/styles.css"),
    htmltools::tags$script(src = "codeagent-www/agent.js"),
    htmltools::tags$script(src = "codeagent-www/voice.js"),
    htmltools::tags$script(src = "codeagent-www/workspace.js"),
    htmltools::tags$script(src = "codeagent-www/interaction.js")
  )
}

# ---------------------------------------------------------------------------
# Skill picker footer -- shared by both chat sidebar variants
# ---------------------------------------------------------------------------

.skill_picker_footer <- function(skill_meta, voice = TRUE) {
  # NOTE: The skill pickerInput was removed in favour of shinychat's official
  # slash-command typeahead (type "/" in the chat input; see R/server_slash.R).
  # The historical pickerInput implementation is archived under
  # inst/experiments/pickerinput_skill_selector/. This footer now only carries
  # the file-upload / voice / server-browse buttons.
  htmltools::tags$div(
    class = "ca-chat-footer-actions d-flex align-items-center gap-1 py-1",

    # NOTE: local file upload is handled by shinychat's native attachment
    # button (chat_ui(allow_attachments = TRUE)) in the input row -- the old
    # custom paperclip button (ca_upload_local_btn + ca_file_hidden) was a
    # duplicate and has been removed.
    if (isTRUE(voice)) .voice_button_ui("btn-outline-secondary btn-sm flex-shrink-0"),
    shinyFiles::shinyFilesButton(
      "ca_server_btn",
      label    = NULL,
      title    = "Browse server files",
      icon     = shiny::icon("server"),
      class    = "btn-outline-secondary btn-sm flex-shrink-0",
      multiple = FALSE),
    # Hint that slash commands live in the input now.
    htmltools::tags$span(
      class = "text-muted small ms-1",
      style = "flex:1; min-width:0;",
      "Type / for commands & skills"
    )
  )
}

# ---------------------------------------------------------------------------
# Left sidebar: Sessions + Settings (Skills panel removed -- now in footer)
# ---------------------------------------------------------------------------

# Sidebar pieces. left_sidebar_ui() assembles them for classic and page_chat;
# ui_layout = "dsh" places the same pieces (same input ids) in the composer row
# and the settings dialog.
.model_picker_ui <- function(model_choices = NULL, current_model = NULL) {
  # Active model as a toolbar select -- switch model in one click. Reuses the
  # "model_select" input id, so the existing server observer handles it.
  if (length(model_choices) > 0L) {
    # Guard: `selected` MUST be one of the choice VALUES or toolbar_input_select
    # aborts ("`selected` value ... is not in `choices`"). current_model may be a
    # raw model name while choices are "provider/model" specs, so map it: exact
    # value -> model-component match -> first choice.
    sel <- if (!is.null(current_model) && current_model %in% model_choices) {
      current_model
    } else {
      hit <- match(current_model %||% "", sub("^[^/]+/", "", model_choices))
      if (!is.na(hit)) unname(model_choices[[hit]]) else unname(model_choices[[1L]])
    }
    bslib::toolbar(
      class = "ca-model-toolbar mb-2",
      bslib::toolbar_input_select(
        "model_select", label = "Model",
        choices = model_choices, selected = sel,
        show_label = FALSE, icon = shiny::icon("robot"),
        tooltip = "Switch model -- history preserved"
      )
    )
  } else {
    htmltools::tags$div(
      class = "ca-model-badge text-muted mb-2",
      style = "font-size:.8rem;",
      htmltools::tags$i(class = "fa fa-robot me-1"),
      "Model: ",
      htmltools::tags$span(id = "ca-current-model", current_model %||% "(auto)")
    )
  }
}

# Token budget bar
.budget_ui <- function() {
  htmltools::tags$div(
    class = "ca-budget-wrap",
    htmltools::tags$div(
      class = "ca-budget-label",
      htmltools::tags$span("Context"),
      htmltools::tags$span(id = "token-budget-text", "0 tokens")
    ),
    htmltools::tags$div(
      class = "token-budget-bar",
      htmltools::tags$div(class = "token-budget-bar-fill", style = "width:0%")
    )
  )
}

.customizations_ui <- function() {
  htmltools::tags$div(
    customization_row_ui("ca_open_agents",       "robot",        "Agents"),
    customization_row_ui("ca_open_skills",       "bolt",         "Skills"),
    customization_row_ui("ca_open_instructions", "file-lines",   "Instructions"),
    customization_row_ui("ca_open_hooks",        "plug",         "Hooks"),
    customization_row_ui("ca_open_mcp",          "server",       "MCP Servers"),
    customization_row_ui("ca_open_plugins",      "puzzle-piece", "Plugins")
  )
}

.permission_select_ui <- function(permission_mode) {
  shiny::selectInput("perm_mode", NULL,
    choices  = unlist(PermissionMode),
    selected = permission_mode,
    width    = "100%")
}

.settings_panel_ui <- function(permission_mode, btw_available_groups,
                               btw_groups_selected, show_permission = TRUE) {
  htmltools::tags$div(
    class = "ca-settings",
    if (isTRUE(show_permission)) htmltools::tagList(
      htmltools::tags$span("Permission mode", class = "ca-settings-label"),
      .permission_select_ui(permission_mode)),
    if (length(btw_available_groups) > 0L) {
      htmltools::tagList(
        htmltools::tags$span("btw tools", class = "ca-settings-label"),
        shiny::checkboxGroupInput(
          "btw_groups_input", NULL,
          choices  = btw_available_groups,
          selected = btw_groups_selected %||% btw_available_groups,
          inline   = FALSE)
      )
    }
  )
}

left_sidebar_ui <- function(permission_mode, btw_available_groups,
                             btw_groups_selected,
                             model_choices = NULL, current_model = NULL,
                             show_dark_mode = TRUE) {
  htmltools::tagList(
    # Classic keeps this in the sidebar. page_chat mounts the same unique input
    # in toolbar_global so it persists across pages and mobile app-menu moves.
    if (isTRUE(show_dark_mode)) htmltools::tags$div(
      class = "d-flex justify-content-end mb-1",
      bslib::input_dark_mode(id = "ca_dark_mode")
    ),
    .model_picker_ui(model_choices, current_model),
    .budget_ui(),

    bslib::accordion(
      id       = "ca_left_accordion",
      class    = "ca-sidebar-accordion",
      multiple = TRUE,
      open     = "Sessions",

      bslib::accordion_panel(
        title = "Sessions",
        value = "Sessions",
        htmltools::tags$div(
          class = "d-flex gap-2 mb-2",
          shiny::actionButton("new_session", "New",
            class = "btn-outline-secondary btn-sm flex-fill"),
          shiny::actionButton("delete_session_btn", "Delete",
            class = "btn-outline-danger btn-sm flex-fill")
        ),
        shiny::uiOutput("session_list_ui")
      ),

      bslib::accordion_panel(
        title = "Customizations",
        value = "Customizations",
        .customizations_ui()
      ),

      bslib::accordion_panel(
        title = "Settings",
        value = "Settings",
        .settings_panel_ui(permission_mode, btw_available_groups,
                           btw_groups_selected)
      )
    ),

    htmltools::tags$div(
      class = "ca-footer mt-auto",
      "codeagent v0.1.0 - ESC to interrupt"
    )
  )
}

left_sidebar_ui_default <- left_sidebar_ui


# ---------------------------------------------------------------------------
# Chat sidebar -- chat_ui with skill picker + file/voice footer
# ---------------------------------------------------------------------------

.codeagent_chat_greeting <- function() {
  shinychat::chat_greeting(
    paste0(
      "**codeagent** -- an R-native coding agent on ellmer + btw. ",
      "Ask anything about this project, or start here:\n\n",
      "- <span class=\"suggestion\">List the R files in the R/ directory</span>\n",
      "- <span class=\"suggestion\">Read DESCRIPTION and summarize this package</span>\n",
      "- <span class=\"suggestion\">Run the test suite and report failures</span>\n",
      "- <span class=\"suggestion\" title=\"Plan\">/plan add a new feature</span>\n"
    ),
    persistent = TRUE
  )
}

# `history`: TRUE only where a shinychat history owner drives the chat
# (ui_layout = "dsh"); otherwise the send box must never wait for one.
.codeagent_chat_args <- function(skill_meta, submit_key = "enter", history = FALSE) {
  list(
    history = isTRUE(history),
    enable_cancel = TRUE,
    submit_key = submit_key,
    tool_grouping = "tool",
    placeholder = "Ask codeagent... (/ for skills, ESC to interrupt)",
    allow_attachments = TRUE,
    `aside-favicon` = "false",
    greeting = .codeagent_chat_greeting(),
    footer = htmltools::tagList(
      .tool_progress_ui(),
      .history_hint_ui(),
      shiny::uiOutput("ca_interaction_ui"),
      .skill_picker_footer(skill_meta)
    )
  )
}

chat_codeagent_ui <- function(skill_meta, submit_key = "enter") {
  do.call(
    shinychat::chat_ui,
    c(list(
      id = "chat", fill = TRUE,
      drawer = FALSE, show_history = FALSE
    ), .codeagent_chat_args(skill_meta, submit_key))
  )
}


# ---------------------------------------------------------------------------
# Main output panel (right, largest area)
# ---------------------------------------------------------------------------

# The two large reading surfaces. Both opt out of shinyglass's refraction lens
# (data-glass-no-refract, its per-element switch): bending the backdrop of a
# workspace-sized card reads as a grey wash over text. Other themes ignore it.
.codeagent_workspace_card <- function(canvas = FALSE, canvas_opts = NULL) {
  htmltools::tagAppendAttributes(
    bslib::card(fill = TRUE, output_panel_ui(canvas = canvas, canvas_opts = canvas_opts)),
    `data-glass-no-refract` = NA)
}

.codeagent_chat_card <- function(skill_meta, submit_key = "enter") {
  htmltools::tagAppendAttributes(
    bslib::card(fill = TRUE, chat_codeagent_ui(skill_meta, submit_key = submit_key)),
    `data-glass-no-refract` = NA)
}

# Content Security Policy for apps that may show a generative UI canvas. Canvas
# text is model-authored; even though components render it as text, the page
# must not be able to fetch a model-chosen image, media file, frame or plugin
# from another origin. The policy covers the whole page, not just the canvas:
# frames from the app itself stay allowed, so a host that shows its own output
# in an iframe (a rendered report, a table preview) keeps working.
# Scripts and styles are untouched (Shiny, bslib and shinychat need inline ones).
.GENUI_CSP <- paste(
  "img-src 'self' data: blob:;",
  "media-src 'self' data: blob:;",
  "frame-src 'self';",
  "object-src 'none'")

# The static Canvas tab: one persistent container the GenUI executor inserts
# into. Present only when this app may run a canvas; the server hides it again
# in a session that turns out not to have one.
.genui_canvas_panel <- function(options = canvas_options()) {
  bslib::nav_panel(title = "Canvas", value = "canvas", codeagent_canvas_ui(options))
}

output_panel_ui <- function(canvas = FALSE, canvas_opts = NULL) {
  bslib::navset_tab(
      id       = "main_tab",
      selected = "output",
      bslib::nav_panel(
        title = "Output",
        value = "output",
        htmltools::tags$div(
          class = "ca-output-panel",
          htmltools::tags$div(
            id    = "ca_immediate_area",
            style = "display:none;"
          ),
          shiny::uiOutput("main_output")
        )
      ),
      bslib::nav_panel(
        title = "Files",
        value = "files",
        # Fill the panel instead of a fixed viewport calc, so the tree tracks
        # the resizable output sidebar's height.
        htmltools::div(
          class = "html-fill-container html-fill-item",
          style = "height:100%;min-height:0;overflow:auto;",
          jsTreeR::treeNavigatorUI("file_tree", height = "100%")
        )
      ),
      # A single STATIC "File" viewer tab. Clicking a file in the tree renders
      # its preview into `ca_file_view` (server_right) and selects this tab.
      # This replaces the old per-file `nav_insert()` design: a dynamically
      # inserted card landed OUTSIDE the navset tab-content (bslib fill quirk)
      # and covered the tab strip. A static nav_panel mirrors the working
      # "Files" tab's fill chain, so the preview stays contained + scrollable.
      bslib::nav_panel(
        title = "File",
        value = "file_view",
        htmltools::div(
          class = "html-fill-container html-fill-item",
          style = "height:100%;min-height:0;",
          shiny::uiOutput(
            "ca_file_view",
            class = "html-fill-container html-fill-item",
            style = "height:100%;min-height:0;"
          )
        )
      ),
      if (isTRUE(canvas)) .genui_canvas_panel(canvas_opts %||% canvas_options())
    )
}

# ---------------------------------------------------------------------------
# ui_layout = "dsh": DeepSeek-Harness-like page structure on shinychat's
# page_chat(). Same inputs and ids as the other layouts, placed differently:
# conversation history in the left column, model and permission in the
# composer row, customizations and tool groups in a settings dialog.
# ---------------------------------------------------------------------------

# Voice input (inst/www/voice.js binds #ca_voice_btn).
.voice_button_ui <- function(class) {
  shiny::actionButton("ca_voice_btn", NULL,
    icon  = shiny::icon("microphone"),
    class = class,
    title = "Voice input")
}

.dsh_sidebar_ui <- function() {
  chat_sidebar <- .shinychat_export("chat_sidebar")
  do.call(chat_sidebar, list(
    htmltools::tags$div(
      class = "ca-dsh-sidebar-footer",
      htmltools::tags$button(
        type = "button", class = "btn ca-dsh-sidebar-link",
        `data-ca-dialog` = "ca_settings_dialog",
        shiny::icon("gear"), htmltools::tags$span("Settings"))),
    history = TRUE, width = 280, open = "open", resizable = TRUE))
}

.dsh_composer_toolbar_ui <- function(permission_mode, model_choices = NULL,
                                     current_model = NULL) {
  modes <- unlist(PermissionMode)
  bslib::toolbar(
    class = "ca-dsh-composer-toolbar",
    bslib::toolbar_input_select(
      "perm_mode", label = "Permission mode",
      choices = stats::setNames(modes, modes),
      selected = if (permission_mode %in% modes) permission_mode else modes[[1L]],
      show_label = FALSE, icon = shiny::icon("shield-halved"),
      tooltip = "Permission mode"),
    if (length(model_choices) > 0L) {
      sel <- if (!is.null(current_model) && current_model %in% model_choices) {
        current_model
      } else {
        hit <- match(current_model %||% "", sub("^[^/]+/", "", model_choices))
        if (!is.na(hit)) unname(model_choices[[hit]]) else unname(model_choices[[1L]])
      }
      bslib::toolbar_input_select(
        "model_select", label = "Model",
        choices = model_choices, selected = sel,
        show_label = FALSE, icon = shiny::icon("robot"),
        tooltip = "Switch model -- history preserved")
    },
    .voice_button_ui("btn ca-dsh-voice-btn")
  )
}

.dsh_settings_dialog_ui <- function(btw_available_groups, btw_groups_selected) {
  section <- function(title, ...) htmltools::tags$section(
    class = "ca-dialog-section",
    htmltools::tags$h3(class = "ca-dialog-section-title", title), ...)
  htmltools::tags$dialog(
    id = "ca_settings_dialog", class = "ca-dialog",
    `aria-labelledby` = "ca_settings_dialog_title",
    htmltools::tags$div(
      class = "ca-dialog-header",
      htmltools::tags$h2(id = "ca_settings_dialog_title", "Settings"),
      htmltools::tags$button(
        type = "button", class = "btn ca-dialog-close",
        `data-ca-dialog-close` = "", `aria-label` = "Close",
        shiny::icon("xmark"))),
    htmltools::tags$div(
      class = "ca-dialog-body",
      section("Context", .budget_ui()),
      section("Customizations", .customizations_ui()),
      section("Tools", .settings_panel_ui(NULL, btw_available_groups,
                                          btw_groups_selected,
                                          show_permission = FALSE)),
      htmltools::tags$p(class = "ca-footer", "codeagent - ESC to interrupt")))
}
