#' Show or hide the workspace beside the chat
#'
#' @description An icon button that switches a chat + workspace page between
#'   the two side by side and the chat alone, as an IDE side panel does. The
#'   page is a [bslib::layout_sidebar()] with the chat in the sidebar and
#'   [codeagent_workspace_ui()] in the main area.
#'
#'   * Wide layouts: the button hides the workspace (the chat takes the whole
#'     width, centred) and shows it again. Opening a tool card in the chat
#'     shows the workspace on its tab.
#'   * Layouts narrower than `narrow` px: the workspace is a drawer over the
#'     chat. The button opens it; the drawer's close button or Esc closes it.
#'
#'   While the workspace is not visible, a dot on the button says a new tab
#'   opened. The workspace stays in the page at zero width, so its previews do
#'   not reload. The choice is not kept between page loads.
#'
#' @param id The [codeagent_workspace_ui()] id.
#' @param near Optional CSS selector of an element to sit next to (for example
#'   the chat's history button, `".shiny-chat-history-trigger"`). The button is
#'   positioned just right of it (absolutely, so put the button outside layouts
#'   whose spacing depends on their children, e.g. after the sidebar layout);
#'   it is hidden while that element is. Without `near` it stays where the
#'   host puts it.
#' @param narrow Width (px) of the layout below which the workspace is a drawer.
#' @return An HTML tag.
#' @examples
#' codeagent_workspace_toggle_ui(near = ".shiny-chat-history-trigger")
#' @export
codeagent_workspace_toggle_ui <- function(id = "ca_ws", near = NULL, narrow = 840) {
  stopifnot(is.character(id), length(id) == 1L, nzchar(id),
            is.numeric(narrow), length(narrow) == 1L, narrow > 0)
  if (!is.null(near)) stopifnot(is.character(near), length(near) == 1L, nzchar(near))
  htmltools::tags$button(
    type = "button", class = "ca-ws-toggle", `data-ca-ws-toggle` = id,
    `data-ca-near` = near, `data-ca-narrow` = narrow,
    title = "Hide the workspace", `aria-label` = "Hide the workspace", `aria-pressed` = "false",
    htmltools::HTML(.ca_ws_toggle_icon),
    htmltools::tags$span(class = "ca-ws-toggle-dot", `aria-hidden` = "true"))
}

# lucide "panel-right" (the JS swaps the inner path for open / close)
.ca_ws_toggle_icon <- paste0(
  '<svg class="ca-ws-toggle-icon" width="16" height="16" viewBox="0 0 24 24" fill="none" ',
  'stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">',
  '<rect width="18" height="18" x="3" y="3" rx="2"/><path d="M15 3v18"/></svg>')
