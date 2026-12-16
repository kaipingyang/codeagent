#' @title Typed Tool-Result Display Contract + Render Dispatcher
#' @description Rich, interactive tool-card rendering for both the in-chat bubble
#'   and the right Output panel. Defines a typed artifact contract stored under
#'   `extra$codeagent$artifact` (a namespaced key ellmer transports without
#'   coupling other UIs to shinychat), a render dispatcher that branches on the
#'   artifact kind (code/image/table/diff/text/error), and a generalized adapter
#'   that normalizes any native `ContentToolResult` -- raw `btw::btw_tools()`
#'   results included -- into the typed contract.
#'
#'   Design: the artifact lives on `extra$codeagent`, never under `extra$display`,
#'   so `display` carries ONLY shinychat-official fields (title/icon/markdown/
#'   html/full_screen/open). The in-chat card keeps
#'   rendering natively while codeagent owns the right-panel rendering.
#' @name tool_display
#' @keywords internal
NULL

# ---------------------------------------------------------------------------
# Per-tool icon lookup (bsicons names). Used for in-chat card icon + adapter.
# ---------------------------------------------------------------------------

.TOOL_ICONS <- list(
  Bash      = "terminal",
  Read      = "file-text",
  Write     = "file-earmark-plus",
  Edit      = "pencil",
  MultiEdit = "pencil-square",
  Glob      = "search",
  Grep      = "search",
  LS        = "folder",
  RunR      = "play-circle"
)

# btw tool-name prefix -> icon
.BTW_ICON_PREFIXES <- list(
  "btw_tool_docs_"        = "book",
  "btw_tool_git_"         = "git",
  "btw_tool_env_"         = "table",
  "btw_tool_files_"       = "file-earmark",
  "btw_tool_pkg_"         = "box-seam",
  "btw_tool_web_"         = "globe",
  "btw_tool_cran_"        = "box",
  "btw_tool_ide_"         = "window",
  "btw_tool_sessioninfo_" = "info-circle",
  "btw_tool_agent_"       = "robot"
)

.icon_for_tool <- function(tool_name) {
  if (is.null(tool_name) || !nzchar(tool_name)) return("wrench")
  if (!is.null(.TOOL_ICONS[[tool_name]])) return(.TOOL_ICONS[[tool_name]])
  for (p in names(.BTW_ICON_PREFIXES)) {
    if (startsWith(tool_name, p)) return(.BTW_ICON_PREFIXES[[p]])
  }
  "wrench"
}

# Build an icon tag: bsicons when available, FontAwesome fallback (already
# loaded via head_assets()). Returns NULL on total failure (shinychat tolerates).
.icon_tag <- function(name) {
  if (is.null(name) || !nzchar(name)) return(NULL)
  tryCatch(
    bsicons::bs_icon(name),
    error = function(e) htmltools::tags$i(class = paste0("fa fa-", name))
  )
}


.shinychat_tool_result_constructor <- function() {
  .shinychat_export("tool_result_display")
}

.tool_display_preview <- function(value, max_chars = 160L) {
  value <- paste(as.character(value %||% ""), collapse = " ")
  value <- gsub("<[^>]+>", "", value)
  value <- gsub("[[:space:]]+", " ", value)
  value <- trimws(value)
  if (nchar(value) > max_chars)
    paste0(substr(value, 1L, max_chars - 3L), "...") else value
}

.safe_markdown_source <- function(text) {
  as.character(htmltools::htmlEscape(as.character(text %||% "")))
}

.safe_markdown_html <- function(text) {
  source <- .safe_markdown_source(text)
  tryCatch(
    commonmark::markdown_html(source),
    error = function(e) as.character(htmltools::tags$pre(source))
  )
}

.new_tool_result_display <- function(title = NULL, icon = NULL, html = NULL,
                                     markdown = NULL, text = NULL,
                                     show_request = TRUE, open = FALSE,
                                     full_screen = FALSE, footer = NULL,
                                     label = NULL, value_preview = NULL,
                                     open_style = c("minimal", "framed")) {
  open_style <- match.arg(open_style)
  args <- list(
    title = title, icon = icon, html = html, markdown = markdown, text = text,
    show_request = isTRUE(show_request), open = isTRUE(open),
    full_screen = isTRUE(full_screen), footer = footer,
    label = label, value_preview = value_preview, open_style = open_style)
  constructor <- .shinychat_tool_result_constructor()
  if (is.function(constructor)) {
    # The constructor predates open_style in the 0.2.0 release baseline. Omit the
    # new argument there rather than making old installed packages fail.
    constructor_args <- args
    if (!.shinychat_framed_tool_results_available())
      constructor_args$open_style <- NULL
    return(do.call(constructor, constructor_args))
  }

  # Compatibility fallback for an installed shinychat version predating the
  # constructor. Keep only its documented fields and validate scalar flags.
  args$open_style <- NULL
  args <- args[!vapply(args, is.null, logical(1L))]
  args$show_request <- isTRUE(args$show_request)
  args$open <- isTRUE(args$open)
  args$full_screen <- isTRUE(args$full_screen)
  args
}

# ---------------------------------------------------------------------------

.safe_tool_display_title <- function(title) {
  if (is.null(title)) return(NULL)
  if (inherits(title, c("html", "shiny.tag", "shiny.tag.list"))) return(title)
  htmltools::htmlEscape(as.character(title)[1L])
}

.safe_tool_display_html <- function(html) {
  if (is.null(html)) return(NULL)
  if (inherits(html, c("html", "shiny.tag", "shiny.tag.list"))) return(html)
  htmltools::tags$pre(paste(as.character(html), collapse = "\n"))
}

.official_tool_display <- function(display = list(), text = "", title = NULL) {
  display <- display %||% list()
  safe_html <- .safe_tool_display_html(display$html)
  .new_tool_result_display(
    title = .safe_tool_display_title(display$title %||% title),
    icon = display$icon,
    html = safe_html,
    markdown = if (!is.null(display$markdown))
      .safe_markdown_source(display$markdown) else NULL,
    text = display$text,
    show_request = display$show_request %||% TRUE,
    open = display$open %||% FALSE,
    full_screen = display$full_screen %||% !is.null(safe_html),
    footer = display$footer,
    # No label by default: shinychat falls back to the call's own title or
    # its arguments. Filling it with the title showed the title twice.
    label = display$label,
    value_preview = display$value_preview %||% .tool_display_preview(text, 160L),
    open_style = display$open_style %||%
      if (!is.null(safe_html)) "framed" else "minimal")
}

.safe_official_tool_display <- function(display, text, title, artifact) {
  tryCatch(
    .official_tool_display(display, text, title),
    error = function(e) .tool_artifact_shinychat_display(
      artifact, text, display_title = artifact$title)
  )
}

# Versioned, UI-neutral artifact contract
# ---------------------------------------------------------------------------

.TOOL_ARTIFACT_SCHEMA <- "codeagent.tool-artifact"
.TOOL_ARTIFACT_VERSION <- 1L

.valid_artifact_versions <- function(version) {
  is.numeric(version) && length(version) > 0L &&
    all(is.finite(version)) && all(version > 0) &&
    all(version == floor(version))
}

.new_tool_artifact <- function(kind, status = "success", icon = NULL,
                               title = NULL, payload = list()) {
  if (!is.list(payload))
    stop("`payload` must be a list.", call. = FALSE)
  kind <- as.character(kind)[1L]
  status <- as.character(status)[1L]
  if (identical(kind, "error")) status <- "error"
  structure(
    list(
      schema = .TOOL_ARTIFACT_SCHEMA,
      version = .TOOL_ARTIFACT_VERSION,
      kind = kind,
      status = status,
      icon = icon,
      title = if (!is.null(title))
        gsub("<[^>]+>", "", as.character(title)[1L]) else NULL,
      payload = payload
    ),
    class = c("codeagent_tool_artifact", "list")
  )
}

.upgrade_tool_artifact <- function(artifact) {
  tryCatch({
    if (!is.list(artifact)) return(NULL)
    if (is.null(artifact$schema) && is.null(artifact$version) &&
        !is.null(artifact$kind) && is.list(artifact$payload)) {
      return(.new_tool_artifact(
        artifact$kind,
        status = artifact$status %||% "success",
        icon = artifact$icon,
        title = artifact$title,
        payload = artifact$payload
      ))
    }
    if (identical(artifact$schema, .TOOL_ARTIFACT_SCHEMA) &&
        .valid_artifact_versions(artifact$version) &&
        length(artifact$version) == 1L &&
        artifact$version == .TOOL_ARTIFACT_VERSION) {
      if (identical(artifact$kind, "error")) artifact$status <- "error"
      if (!inherits(artifact, "codeagent_tool_artifact"))
        class(artifact) <- unique(c("codeagent_tool_artifact", class(artifact)))
    }
    artifact
  }, error = function(e) NULL)
}

.valid_optional_artifact_text <- function(value) {
  is.null(value) ||
    (is.character(value) && length(value) == 1L && !is.na(value))
}

.valid_tool_artifact <- function(artifact) {
  is.list(artifact) &&
    identical(artifact$schema, .TOOL_ARTIFACT_SCHEMA) &&
    length(artifact$version) == 1L &&
    .valid_artifact_versions(artifact$version) &&
    is.character(artifact$kind) && length(artifact$kind) == 1L &&
    !is.na(artifact$kind) && nzchar(artifact$kind) &&
    is.character(artifact$status) && length(artifact$status) == 1L &&
    !is.na(artifact$status) && nzchar(artifact$status) &&
    .valid_optional_artifact_text(artifact$icon) &&
    .valid_optional_artifact_text(artifact$title) &&
    !(artifact$version == .TOOL_ARTIFACT_VERSION &&
      identical(artifact$kind, "error") &&
      !identical(artifact$status, "error")) &&
    is.list(artifact$payload)
}

#' Extract a versioned tool artifact
#'
#' Returns codeagent's UI-neutral structured artifact from an
#' [ellmer::ContentToolResult], an `on_tool_result` event, or an artifact itself.
#' A renderer should consume supported artifacts first and fall back to
#' [tool_result_value()] when this function returns `NULL`. The shinychat
#' `extra$display` object is an optional presentation adapter, not the portable
#' data contract.
#'
#' @param result An [ellmer::ContentToolResult], `on_tool_result` event list, or
#'   artifact list.
#' @param version Supported artifact version(s). Defaults to version 1. Use
#'   `NULL` to inspect a structurally valid artifact of any version.
#' @return A `codeagent_tool_artifact`-style list, or `NULL` when absent,
#'   malformed, or unsupported.
#' @export
#' @examples
#' result <- tool_result(
#'   "2 rows", kind = "table",
#'   payload = list(columns = c("id", "value"), rows = 2L))
#' artifact <- tool_result_artifact(result)
#' artifact$kind
#' artifact$version
#' tool_result_value(result)
#'
#' # Generic UI fallback pattern:
#' if (is.null(tool_result_artifact(result))) tool_result_value(result)
tool_result_artifact <- function(result, version = 1L) {
  artifact <- if (inherits(result, "ellmer::ContentToolResult")) {
    tryCatch(result@extra$codeagent$artifact, error = function(e) NULL)
  } else if (is.list(result) && !is.null(result$artifact)) {
    result$artifact
  } else if (is.list(result) &&
             identical(result$schema, .TOOL_ARTIFACT_SCHEMA)) {
    result
  } else {
    NULL
  }
  if (is.list(artifact) &&
      identical(artifact$schema, .TOOL_ARTIFACT_SCHEMA))
    artifact <- .upgrade_tool_artifact(artifact) %||% artifact
  if (!.valid_tool_artifact(artifact)) return(NULL)
  if (!is.null(version)) {
    if (!.valid_artifact_versions(version))
      stop("`version` must contain finite positive whole numbers.", call. = FALSE)
    if (!artifact$version %in% version) return(NULL)
  }
  artifact
}

#' Extract the portable text fallback from a tool result
#'
#' Works with an [ellmer::ContentToolResult], an `on_tool_result` event, or a
#' character value. Third-party UIs should display this value whenever they do
#' not support the result's artifact schema/version/kind.
#'
#' @param result An [ellmer::ContentToolResult], `on_tool_result` event list, or
#'   character value.
#' @param default Character fallback used when no value can be extracted.
#' @return A character scalar.
#' @export
#' @seealso [tool_result_artifact()], [tool_result()]
tool_result_value <- function(result, default = "") {
  value <- if (inherits(result, "ellmer::ContentToolResult")) {
    tryCatch(result@value, error = function(e) NULL)
  } else if (is.list(result) && !is.null(result$value)) {
    result$value
  } else if (is.character(result)) {
    result
  } else {
    NULL
  }
  if (is.null(value) || !length(value)) return(as.character(default)[1L])
  paste(as.character(value), collapse = "\n")
}

# Convert the portable artifact into shinychat's official presentation object.
# Other UI hosts ignore this adapter and render the artifact natively.
.tool_artifact_shinychat_display <- function(
    artifact, value, display_title = NULL, markdown = NULL, footer = NULL,
    label = NULL, value_preview = NULL) {
  rich <- artifact$kind %in% c("code", "image", "table", "diff", "error")
  rendered <- if (rich) tryCatch(
    render_artifact(artifact, mode = "bubble"), error = function(e) NULL) else NULL
  title <- .safe_tool_display_title(display_title)
  .new_tool_result_display(
    title = title,
    icon = if (!is.null(artifact$icon)) .icon_tag(artifact$icon) else NULL,
    html = rendered,
    markdown = if (!is.null(markdown)) .safe_markdown_source(markdown) else NULL,
    text = if (is.null(rendered) && is.null(markdown)) value else NULL,
    show_request = TRUE,
    # Long successful outputs are routine for Read, Grep, and use_skill; their
    # length must not turn the default collapsed presentation into always-open.
    open = identical(artifact$status, "error"),
    full_screen = !is.null(rendered),
    footer = footer,
    label = label,
    value_preview = value_preview %||% .tool_display_preview(value, 160L),
    open_style = if (!is.null(rendered)) "framed" else "minimal"
  )
}

# Primary internal constructor: portable artifact first, UI adapter second.
.artifact_tool_result <- function(
    text, kind = "text", status = "success", icon = NULL, title = NULL,
    payload = list(), markdown = NULL, footer = NULL, label = NULL,
    value_preview = NULL) {
  if (identical(kind, "error")) status <- "error"
  artifact <- .new_tool_artifact(
    kind, status = status, icon = icon, title = title, payload = payload)
  display <- .tool_artifact_shinychat_display(
    artifact, text, display_title = title, markdown = markdown,
    footer = footer, label = label, value_preview = value_preview)
  ellmer::ContentToolResult(
    value = text,
    extra = list(
      display = display,
      codeagent = list(artifact = artifact)
    )
  )
}

#' Build a typed ContentToolResult
#'
#' Compatibility name for codeagent's original typed-result constructor. New
#' internal code uses `.artifact_tool_result()`; this forwards without creating
#' a second display protocol.
#'
#' @param text Character. LLM-facing value.
#' @param kind One of `"code"`, `"image"`, `"table"`, `"diff"`, `"text"`,
#'   `"error"`.
#' @param status One of `"success"`, `"error"`, `"denied"`.
#' @param icon Icon name used by UI adapters.
#' @param title Character or HTML display title.
#' @param payload List of kind-specific artifact data.
#' @param markdown Optional shinychat markdown body.
#' @param footer Optional shinychat footer content.
#' @param label Optional compact activity label.
#' @param value_preview Optional compact result preview.
#' @return An `ellmer::ContentToolResult`.
#' @keywords internal
.tool_result2 <- function(text, kind = "text", status = "success",
                          icon = NULL, title = NULL, payload = list(),
                          markdown = NULL, footer = NULL,
                          label = NULL, value_preview = NULL) {
  .artifact_tool_result(
    text, kind = kind, status = status, icon = icon, title = title,
    payload = payload, markdown = markdown, footer = footer,
    label = label, value_preview = value_preview)
}

#' Build a versioned cross-UI tool result
#'
#' @description
#' Construct an [ellmer::ContentToolResult] with three independent channels:
#' `value` is portable model-facing text; `extra$codeagent$artifact` is the
#' versioned, UI-neutral structured result; and `extra$display` is shinychat's
#' official presentation adapter. Return the result from your tool function.
#'
#' Non-shinychat hosts should read the artifact with
#' [tool_result_artifact()], render supported `kind`/`payload` combinations
#' natively, and use [tool_result_value()] as the fallback. They never need to
#' parse shinychat HTML. The streaming `on_tool_result` event exposes the same
#' `artifact`, `display`, and `value` channels.
#'
#' @param value Character(1). Text summary returned to the model.
#' @param kind One of `"text"`, `"table"`, `"image"`, `"code"`, `"diff"`,
#'   `"error"`.
#' @param payload Named list holding the artifact, keyed by `kind`:
#'   * `table`: `list(df = <data.frame>)`
#'   * `image`: `list(images = list(list(mime = "image/png", b64 = <string>)), output = <text>)`
#'   * `code` : `list(text = <code>, lang = , filename = , output = )`
#'   * `error`: `list(message = , detail = )`
#'   * `text` : `list(text = )`
#' @param title,icon Optional card title / icon name.
#' @param status One of `"success"`, `"error"` (forced to `"error"` when
#'   `kind = "error"`).
#' @param markdown Optional markdown string attached to the display.
#' @return An [ellmer::ContentToolResult]; return it from your tool function.
#' @examples
#' \dontrun{
#' summarise <- ellmer::tool(
#'   function(data_name) {
#'     df <- summary_frame(data_name)
#'     tool_result(sprintf("%d x %d summary", nrow(df), ncol(df)),
#'                 kind = "table", payload = list(df = df),
#'                 title = "Summary")
#'   },
#'   name = "Summarise", description = "...", arguments = list(...))
#' chat$register_tool(summarise)
#' register_tool_meta("Summarise", "read")
#' }
#' @seealso [codeagent_stream()], [register_tool_meta()]
#' @export
tool_result <- function(value,
                        kind    = c("text", "table", "image", "code", "diff", "error"),
                        payload = list(),
                        title   = NULL,
                        icon    = NULL,
                        status  = c("success", "error"),
                        markdown = NULL) {
  kind   <- match.arg(kind)
  status <- match.arg(status)
  if (identical(kind, "error")) status <- "error"
  if (!is.character(value) || length(value) != 1L)
    stop("`value` must be a character(1).", call. = FALSE)
  if (!is.list(payload))
    stop("`payload` must be a named list.", call. = FALSE)
  .artifact_tool_result(value, kind = kind, status = status, icon = icon,
                title = title, payload = payload, markdown = markdown)
}

# ---------------------------------------------------------------------------
# Render dispatcher
# ---------------------------------------------------------------------------

# Extract a plain-text Output-panel card title from an artifact (or a display).
# PURE: strips HTML, falls back title -> artifact$title -> "Output". Used by
# server_chat's .push_output; kept unit-testable.
.artifact_title <- function(artifact) {
  tryCatch(
    gsub("<[^>]+>", "",
         as.character(artifact$title %||% artifact$toolcard$title %||%
                      artifact$payload$title %||% "Output")),
    error = function(e) "Output"
  )
}

#' Render an artifact (typed tool-result data source) into an htmltools tag
#'
#' Branches on `artifact$kind` (code/image/table/diff/text/error). This is the
#' single renderer both the in-chat bubble and the right Output panel use.
#'
#' @param artifact The structured data source: `list(kind, status, icon, title,
#'   payload)` from `extra$codeagent$artifact`. (Also tolerates being handed a
#'   whole `display` list carrying a legacy `$toolcard`, for backward-compat.)
#' @param mode `"bubble"` (compact, in-chat) or `"panel"` (full, right Output).
#'   `bubble` drops the card header and chrome that the surrounding shinychat
#'   tool card already provides, keeping only the copy action; `panel` renders
#'   the full standalone card for the Output workspace. Both share the same
#'   per-kind renderers and the same official code-block surface.
#' @return An htmltools tag.
#' @keywords internal
render_artifact <- function(artifact, mode = c("panel", "bubble")) {
  mode <- match.arg(mode)
  # Backward-compat: accept a legacy `display` list (has $toolcard) or a raw
  # artifact. Resolve to the artifact.
  if (is.list(artifact) && !is.null(artifact$toolcard))
    artifact <- artifact$toolcard

  if (is.null(artifact) || is.null(artifact$kind)) {
    # Fallback: markdown -> <pre>.
    md <- tryCatch(artifact$markdown %||% artifact$payload$markdown, error = function(e) NULL)
    if (!is.null(md) && nzchar(md))
      return(htmltools::HTML(.safe_markdown_html(md)))
    return(htmltools::tags$pre("(no output)"))
  }

  body <- switch(
    artifact$kind,
    code  = .render_code(artifact$payload, mode = mode),
    image = .render_image(artifact$payload, mode = mode),
    table = .render_table(artifact$payload, mode = mode),
    diff  = .render_diff(artifact$payload, mode = mode),
    error = .render_error(artifact$payload, mode = mode),
    text  = .render_text(artifact$payload, mode = mode),
    .render_text(artifact$payload, mode = mode)  # default
  )

  status_class <- paste0("toolcard-status-", artifact$status %||% "success")
  mode_class <- paste0("toolcard-mode-", mode)
  htmltools::tags$div(
    class            = paste("toolcard", status_class, mode_class),
    `data-toolcard-kind`   = artifact$kind,
    `data-toolcard-status` = artifact$status %||% "success",
    body
  )
}

# ---------------------------------------------------------------------------
# Per-kind renderers
# ---------------------------------------------------------------------------

# Code / output block.
#
# Emits shinychat's own `<pre><code class="hljs ...">` shape so the block
# inherits the official Atom One surface (`pre:has(>code.hljs)`) in both light
# and dark mode instead of codeagent re-declaring background, foreground, font
# and padding. A `language-*` class is added only when the text should be
# syntax-highlighted; plain console output stays unhighlighted but still gets
# the same official surface.
.code_block <- function(text, lang = NULL, id = NULL, class = NULL) {
  code_class <- if (!is.null(lang) && nzchar(lang)) {
    paste0("hljs language-", lang)
  } else {
    "hljs"
  }
  # `.noWS` matters here: htmltools pretty-prints children on their own lines,
  # and inside `<pre>` (white-space: pre) that indentation becomes REAL blank
  # lines, padding every block with phantom rows. Collapse the whitespace around
  # the <code> so the rendered height matches the content.
  htmltools::tags$pre(
    class = paste(c("toolcard-pre", class), collapse = " "),
    htmltools::tags$code(id = id, class = code_class, text %||% "",
                         .noWS = "outside"),
    .noWS = c("after-begin", "before-end")
  )
}

# Header row: icon + title + copy button (copies from target pre).
#
# In `bubble` mode the surrounding shinychat tool card already shows the icon,
# title, argument preview and the expand chevron, so repeating them would give
# the reader two headers for one result. Bubble mode therefore keeps only the
# copy action, positioned like shinychat's own `.code-copy-button`.
.card_header <- function(icon, title, copy_target = NULL, lang = NULL,
                         extra_actions = NULL, mode = "panel") {
  if (identical(mode, "bubble")) {
    if (is.null(copy_target) && is.null(extra_actions)) return(NULL)
    return(htmltools::tags$div(
      class = "toolcard-header toolcard-header-bubble",
      htmltools::tags$span(class = "toolcard-spacer"),
      extra_actions,
      if (!is.null(copy_target))
        htmltools::tags$button(
          type  = "button",
          class = "toolcard-copy-btn",
          `data-toolcard-copy` = copy_target,
          title = "Copy",
          .icon_tag("clipboard")
        )
    ))
  }
  .card_header_panel(icon, title, copy_target, lang, extra_actions)
}

.card_header_panel <- function(icon, title, copy_target = NULL, lang = NULL,
                               extra_actions = NULL) {
  htmltools::tags$div(
    class = "toolcard-header",
    if (!is.null(icon)) .icon_tag(icon),
    htmltools::tags$span(class = "toolcard-title", title %||% ""),
    if (!is.null(lang))
      htmltools::tags$span(class = "toolcard-lang-badge", lang),
    htmltools::tags$span(class = "toolcard-spacer"),
    extra_actions,
    if (!is.null(copy_target))
      htmltools::tags$button(
        type             = "button",
        class            = "toolcard-copy-btn",
        `data-toolcard-copy`   = copy_target,
        title            = "Copy",
        .icon_tag("clipboard")
      )
  )
}

.render_code <- function(p, mode = "panel") {
  lang     <- p$lang %||% "text"
  cid      <- paste0("tccode_", .rand_id())
  htmltools::tagList(
    .card_header(p$icon %||% "file-text", p$filename %||% "Code",
                 copy_target = paste0("#", cid), lang = lang, mode = mode),
    .code_block(p$text %||% "", lang = lang, id = cid),
    if (!is.null(p$output) && nzchar(p$output))
      .code_block(p$output, class = "toolcard-pre-output")
  )
}

.render_text <- function(p, mode = "panel") {
  lang <- p$lang %||% NULL
  tid  <- paste0("tctext_", .rand_id())
  # With a language hint -> syntax-highlighted <pre><code>.
  # Without -> render as markdown so rich content (tables, bold, links)
  # displays properly rather than appearing as raw markup in a <pre>.
  content <- if (!is.null(lang)) {
    .code_block(p$text %||% "", lang = lang, id = tid)
  } else {
    htmltools::div(
      id = tid, class = "toolcard-md",
      htmltools::HTML(.safe_markdown_html(p$text %||% "")))
  }
  htmltools::tagList(
    .card_header(p$icon %||% "text-left", p$title %||% "Output",
                 copy_target = paste0("#", tid), mode = mode),
    content
  )
}

.render_error <- function(p, mode = "panel") {
  htmltools::tagList(
    .card_header(p$icon %||% "exclamation-triangle", p$title %||% "Error",
                 mode = mode),
    htmltools::tags$div(
      class = "toolcard-error-box",
      htmltools::tags$div(class = "toolcard-error-msg", p$message %||% "Error"),
      if (!is.null(p$detail) && nzchar(p$detail))
        .code_block(p$detail, class = "toolcard-pre-output")
    )
  )
}

.render_image <- function(p, mode = "panel") {
  images <- p$images %||% list()
  frames <- lapply(images, function(im) {
    src <- paste0("data:", im$mime %||% "image/png", ";base64,", im$b64 %||% "")
    htmltools::tags$div(
      class = "toolcard-img-frame",
      htmltools::tags$div(
        class = "toolcard-zoom-toolbar",
        htmltools::tags$button(class = "toolcard-icon-btn", `data-toolcard-zoom` = "out",
                               title = "Zoom out", .icon_tag("zoom-out")),
        htmltools::tags$button(class = "toolcard-icon-btn", `data-toolcard-zoom` = "fit",
                               title = "Fit", .icon_tag("aspect-ratio")),
        htmltools::tags$button(class = "toolcard-icon-btn", `data-toolcard-zoom` = "in",
                               title = "Zoom in", .icon_tag("zoom-in")),
        htmltools::tags$button(class = "toolcard-icon-btn", `data-toolcard-fullscreen` = "1",
                               title = "Fullscreen", .icon_tag("arrows-fullscreen")),
        htmltools::tags$button(class = "toolcard-icon-btn", `data-toolcard-download` = "1",
                               `data-toolcard-src` = src,
                               title = "Download", .icon_tag("download"))
      ),
      htmltools::tags$div(
        class = "toolcard-img-scroll",
        htmltools::tags$img(class = "toolcard-zoomable", src = src)
      )
    )
  })
  htmltools::tagList(
    .card_header(p$icon %||% "image", p$title %||% "Plot", mode = mode),
    if (!is.null(p$code) && nzchar(p$code))
      .code_block(p$code, lang = "r"),
    frames,
    if (!is.null(p$output) && nzchar(p$output))
      .code_block(p$output, class = "toolcard-pre-output")
  )
}

.render_table <- function(p, mode = "panel") {
  df   <- p$df %||% NULL
  html <- p$html %||% NULL
  body <- if (!is.null(df) && is.data.frame(df) &&
              requireNamespace("reactable", quietly = TRUE)) {
    tryCatch(
      reactable::reactable(df, compact = TRUE, striped = TRUE,
                           searchable = TRUE, bordered = TRUE,
                           defaultPageSize = 15, highlight = TRUE),
      error = function(e) .html_table(df)
    )
  } else if (!is.null(html)) {
    if (inherits(html, c("html", "shiny.tag", "shiny.tag.list")))
      html else htmltools::tags$pre(as.character(html))
  } else if (!is.null(df) && is.data.frame(df)) {
    .html_table(df)
  } else {
    .code_block(p$text %||% "(no table)")
  }
  htmltools::tagList(
    .card_header(p$icon %||% "table", p$title %||% "Table", mode = mode),
    htmltools::tags$div(class = "toolcard-table-wrap", body)
  )
}

.render_diff <- function(p, mode = "panel") {
  path <- p$path %||% ""
  verb <- p$verb %||% "Edited"
  old  <- p$old %||% NULL
  new  <- p$new %||% NULL

  if (!is.null(old) || !is.null(new)) {
    lines <- .line_diff(old %||% "", new %||% "")
    rows  <- lapply(lines, function(ln) {
      cls <- switch(ln$type,
                    add = "toolcard-diff-add", del = "toolcard-diff-del", "toolcard-diff-ctx")
      sign <- switch(ln$type, add = "+", del = "-", " ")
      htmltools::tags$div(class = paste("toolcard-diff-line", cls),
                          paste0(sign, " ", ln$text))
    })
    return(htmltools::tagList(
      .card_header(p$icon %||% "pencil",
                   sprintf("%s %s", verb, basename(path)), mode = mode),
      htmltools::tags$div(class = "toolcard-diff", rows)
    ))
  }

  # Only verb/path known -> compact status chip + (optional) new content.
  htmltools::tagList(
    .card_header(p$icon %||% "file-earmark-plus",
                 sprintf("%s %s", verb, basename(path)), mode = mode),
    htmltools::tags$div(class = "toolcard-diff-chip",
      sprintf("%s: %s", verb, path)),
    if (!is.null(new) && nzchar(new))
      .code_block(new)
  )
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# Pseudo-random id without Math.random/Date dependence concerns (R-side ok).
.rand_id <- function() {
  paste0(sample(c(letters, 0:9), 8, replace = TRUE), collapse = "")
}

# Minimal hand-rolled HTML table (no reactable dependency path).
.html_table <- function(df, max_rows = 100L) {
  df <- utils::head(df, max_rows)
  hdr <- htmltools::tags$tr(lapply(names(df),
    function(nm) htmltools::tags$th(nm)))
  rows <- lapply(seq_len(nrow(df)), function(i) {
    htmltools::tags$tr(lapply(df[i, , drop = FALSE],
      function(v) htmltools::tags$td(format(v))))
  })
  htmltools::tags$table(class = "toolcard-html-table",
    htmltools::tags$thead(hdr), htmltools::tags$tbody(rows))
}

# Line-level diff via base R LCS (no diffobj dependency).
# Returns list of list(type = "add"|"del"|"ctx", text = <line>).
.line_diff <- function(old, new) {
  a <- if (length(old) == 1L) strsplit(old, "\n", fixed = TRUE)[[1]] else old
  b <- if (length(new) == 1L) strsplit(new, "\n", fixed = TRUE)[[1]] else new
  a <- a %||% character(0); b <- b %||% character(0)
  na <- length(a); nb <- length(b)

  # LCS length matrix
  L <- matrix(0L, na + 1L, nb + 1L)
  if (na > 0L && nb > 0L) {
    for (i in seq_len(na)) {
      for (j in seq_len(nb)) {
        L[i + 1L, j + 1L] <- if (identical(a[i], b[j]))
          L[i, j] + 1L else max(L[i, j + 1L], L[i + 1L, j])
      }
    }
  }
  # Backtrack
  out <- list()
  i <- na; j <- nb
  while (i > 0L || j > 0L) {
    if (i > 0L && j > 0L && identical(a[i], b[j])) {
      out[[length(out) + 1L]] <- list(type = "ctx", text = a[i]); i <- i - 1L; j <- j - 1L
    } else if (j > 0L && (i == 0L || L[i + 1L, j] >= L[i, j + 1L])) {
      out[[length(out) + 1L]] <- list(type = "add", text = b[j]); j <- j - 1L
    } else {
      out[[length(out) + 1L]] <- list(type = "del", text = a[i]); i <- i - 1L
    }
  }
  rev(out)
}

# ---------------------------------------------------------------------------
# Generalized adapter: normalize any ContentToolResult into the typed contract
# ---------------------------------------------------------------------------

#' Normalize any tool result into the typed display contract
#'
#' Idempotent: if `result@extra$codeagent$artifact` already exists it is returned
#' unchanged. Otherwise inspects the result (and btw's `@extra$contents` Content
#' objects) to classify a kind and build a typed `ContentToolResult` whose
#' `@value` is preserved for the LLM.
#'
#' @param result An `ellmer::ContentToolResult` (codeagent, RunR, or raw btw).
#' @return A typed `ContentToolResult`.
#' @keywords internal
.adapt_tool_result <- function(result) {
  # Already typed: upgrade the pre-versioned artifact in place, preserve future
  # versions, and normalize only the shinychat presentation copy.
  existing_artifact <- tryCatch(
    result@extra$codeagent$artifact, error = function(e) NULL)
  artifact <- .upgrade_tool_artifact(existing_artifact)
  status_changed <- FALSE
  if (.valid_tool_artifact(artifact) &&
      identical(artifact$version, .TOOL_ARTIFACT_VERSION) &&
      !is.null(tryCatch(result@error, error = function(e) NULL)) &&
      !identical(artifact$status, "error")) {
    artifact$status <- "error"
    status_changed <- TRUE
  }
  if (.valid_tool_artifact(artifact)) {
    ex <- result@extra
    if (!identical(artifact, existing_artifact)) {
      ex$codeagent$artifact <- artifact
      result@extra <- ex
    }
    display <- tryCatch(result@extra$display, error = function(e) list())
    if (isTRUE(status_changed)) {
      ex <- result@extra
      ex$display <- .tool_artifact_shinychat_display(
        artifact, tryCatch(result@value, error = function(e) ""),
        display_title = artifact$title %||% "Tool")
      result@extra <- ex
    } else {
      ex <- result@extra
      title <- artifact$title %||% "Tool"
      ex$display <- .safe_official_tool_display(
        display, tryCatch(result@value, error = function(e) ""), title,
        artifact)
      result@extra <- ex
    }
    return(result)
  }

  # Pre-migration session: a typed card sits under extra$display$toolcard (which
  # shinychat now warns on + drops). Promote it to extra$codeagent$artifact,
  # strip it from display, and re-render the in-chat bubble html into the
  # official display$html field so old sessions render rich + warning-free.
  legacy_card <- tryCatch(result@extra$display$toolcard, error = function(e) NULL)
  artifact <- .upgrade_tool_artifact(legacy_card)
  if (.valid_tool_artifact(artifact) &&
      identical(artifact$version, .TOOL_ARTIFACT_VERSION) &&
      !is.null(tryCatch(result@error, error = function(e) NULL))) {
    artifact$status <- "error"
  }
  if (.valid_tool_artifact(artifact)) {
    ex <- tryCatch(result@extra, error = function(e) list()) %||% list()
    disp <- ex$display %||% list()
    disp$toolcard <- NULL
    disp$right_output <- NULL
    rendered <- tryCatch(render_artifact(artifact, mode = "bubble"),
                         error = function(e) NULL)
    if (!is.null(rendered)) {
      disp$html <- rendered
      if (is.null(disp$full_screen)) disp$full_screen <- TRUE
    }
    ex$display <- .safe_official_tool_display(
      disp,
      tryCatch(result@value, error = function(e) ""),
      artifact$title %||% disp$title %||% "Tool",
      artifact)
    codeagent_extra <- if (is.list(ex$codeagent)) ex$codeagent else list()
    codeagent_extra$artifact <- artifact
    ex$codeagent <- codeagent_extra
    result@extra <- ex
    return(result)
  }

  tool_name <- tryCatch(result@request@name, error = function(e) NULL) %||% "tool"
  icon      <- .icon_for_tool(tool_name)
  value     <- tryCatch(as.character(result@value), error = function(e) "")
  contents  <- tryCatch(result@extra$contents, error = function(e) NULL)
  original_extra <- tryCatch(result@extra, error = function(e) list()) %||% list()
  original_error <- tryCatch(result@error, error = function(e) NULL)

  # Legacy display keys from raw btw / pre-migration results (markdown/title).
  # right_output is no longer produced or consumed (removed in plan 35 B1).
  legacy_md <- tryCatch(result@extra$display$markdown, error = function(e) NULL)
  legacy_ti <- tryCatch(result@extra$display$title, error = function(e) NULL)
  legacy_footer <- tryCatch(result@extra$display$footer, error = function(e) NULL)

  images <- list(); text_parts <- character(0)
  has_error <- !is.null(original_error)
  for (ct in (contents %||% list())) {
    cls <- class(ct)[1]
    if (grepl("ContentImageInline", cls, fixed = TRUE)) {
      images[[length(images) + 1L]] <- list(
        mime = tryCatch(ct@type, error = function(e) "image/png"),
        b64  = tryCatch(ct@data, error = function(e) "")
      )
    } else if (grepl("ContentError", cls, fixed = TRUE)) {
      has_error <- TRUE
      t <- tryCatch(ct@text, error = function(e) "")
      if (nzchar(t)) text_parts <- c(text_parts, t)
    } else if (grepl("ContentOutput|ContentText|ContentWarning|ContentMessage", cls)) {
      t <- tryCatch(ct@text, error = function(e) "")
      if (nzchar(t)) text_parts <- c(text_parts, t)
    }
  }
  output_text <- paste(text_parts, collapse = "\n")
  if (!nzchar(output_text)) output_text <- value

  # Classify kind
  if (length(images) > 0L) {
    payload <- list(images = images, output = output_text, icon = icon)
    kind <- "image"; status <- "success"
  } else if (grepl("(^|\\n)(diff --git |@@ [-+])", output_text, perl = TRUE)) {
    payload <- list(old = "", new = output_text, path = "patch", verb = "Diff")
    kind <- "diff"; status <- "success"
  } else if (isTRUE(has_error)) {
    payload <- list(message = output_text, icon = icon)
    kind <- "error"; status <- "error"
  } else {
    payload <- list(text = output_text, icon = icon)
    kind <- "text"; status <- "success"
  }

  # Rich payloads keep their kind, but provider/tool error metadata always wins
  # for status so stream `is_error` and artifact$status cannot disagree.
  if (isTRUE(has_error)) status <- "error"

  title <- if (!is.null(legacy_ti)) as.character(legacy_ti) else tool_name

  res <- .artifact_tool_result(
    text     = value,
    kind     = kind,
    status   = status,
    icon     = icon,
    title    = title,
    payload  = payload,
    markdown = legacy_md,
    footer   = legacy_footer
  )
  # Preserve unrelated provider/tool metadata while replacing only the
  # presentation adapter and merging codeagent-owned fields.
  preserved_extra <- original_extra
  original_display <- preserved_extra$display
  preserved_extra$display <- NULL
  original_codeagent <- if (is.list(preserved_extra$codeagent)) {
    preserved_extra$codeagent
  } else {
    list()
  }
  preserved_extra$codeagent <- NULL
  new_extra <- res@extra
  # An official display recorded as a plain list (history writes JSON; see
  # .record_safe_extra()) keeps the constructor's show_request field.
  official <- inherits(original_display, "shinychat_tool_result_display") ||
    (is.list(original_display) && is.logical(original_display$show_request))
  if (official) {
    new_extra$display <- .safe_official_tool_display(
      original_display, value,
      tool_result_artifact(res)$title %||% title,
      tool_result_artifact(res))
  } else if (is.list(original_display) &&
             (!is.null(original_display$html) || !is.null(original_display$markdown))) {
    # A host tool's own card (extra$display = list(title, html / markdown)): the
    # live card shows it, so a restored conversation must too -- not the
    # model-facing value.
    new_extra$display <- .safe_official_tool_display(
      original_display, value, original_display$title %||% title,
      tool_result_artifact(res))
  }
  new_extra$codeagent <- utils::modifyList(
    original_codeagent, new_extra$codeagent %||% list())
  res@extra <- c(preserved_extra, new_extra)

  original_request <- tryCatch(result@request, error = function(e) NULL)
  if (!is.null(original_request)) res@request <- original_request
  if (!is.null(original_error)) res@error <- original_error
  res
}
