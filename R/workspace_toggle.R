#' Show or hide the workspace beside the chat
#'
#' @description Switches a chat + workspace page between the two side by side
#'   and the chat alone, as an IDE side panel does. The page is a
#'   [bslib::layout_sidebar()] with the chat in the sidebar and
#'   [codeagent_workspace_ui()] in the main area; put this button after the
#'   layout (inside the sidebar it would change bslib's sidebar spacing).
#'
#'   * Side by side: a "Hide" button (panel-right-close, chevron right) at the
#'     right end of the workspace's tab strip gives the chat the whole width
#'     (centred). It is not shown while the chat is collapsed (bslib's "<").
#'   * Hidden: this button (panel-right-open, chevron left) sits in the chat's
#'     top-right corner (level with the chat's history button) and puts the
#'     workspace back beside the chat. Opening a tool card in the chat does the
#'     same, on its tab; a dot on the button says a new tab opened.
#'   * Layouts narrower than `narrow` px always show the chat alone; the button
#'     opens the workspace as a drawer over the chat, closed by its x or Esc.
#'
#'   The workspace stays in the page at zero width, so its previews do not
#'   reload. The choice is not kept between page loads.
#'
#' @param id The [codeagent_workspace_ui()] id.
#' @param narrow Width (px) of the layout below which the workspace is a drawer.
#' @return An HTML tag.
#' @examples
#' codeagent_workspace_toggle_ui()
#' @export
codeagent_workspace_toggle_ui <- function(id = "ca_ws", narrow = 840) {
  stopifnot(is.character(id), length(id) == 1L, nzchar(id),
            is.numeric(narrow), length(narrow) == 1L, narrow > 0)
  htmltools::tags$button(
    type = "button", class = "ca-ws-toggle ca-ws-toggle-off", `data-ca-ws-toggle` = id,
    `data-ca-narrow` = narrow, title = "Show the workspace", `aria-label` = "Show the workspace")
}
