test_that("codeagent_workspace_toggle_ui() is a button bound to its workspace", {
  html <- as.character(codeagent_workspace_toggle_ui("ws1", narrow = 700))
  expect_match(html, 'data-ca-ws-toggle="ws1"', fixed = TRUE)
  expect_match(html, 'data-ca-narrow="700"', fixed = TRUE)
  expect_match(html, "ca-ws-toggle-off", fixed = TRUE)   # shown only while the workspace is hidden
  expect_error(codeagent_workspace_toggle_ui(narrow = -1))
  expect_error(codeagent_workspace_toggle_ui(id = ""))
})

test_that("the toggle's script and styles ship with the workspace assets", {
  js <- paste(readLines(system.file("www", "workspace.js", package = "codeagent")), collapse = "\n")
  css <- paste(readLines(system.file("www", "styles.css", package = "codeagent")), collapse = "\n")
  for (cls in c("ca-ws-chat-only", "ca-ws-narrow", "ca-ws-drawer", "ca-ws-hide", "ca-ws-drawer-close")) {
    expect_match(js, cls, fixed = TRUE)
    expect_match(css, cls, fixed = TRUE)
  }
  expect_false(grepl("ca-ws-drawer-dock", js, fixed = TRUE))   # wide layouts go straight back side by side
  expect_match(css, ".ca-ws-toggle.has-new .ca-ws-toggle-dot", fixed = TRUE)
  # icons: hide = panel-right-close (chevron right), show = panel-right-open (chevron left)
  expect_match(js, "CLOSE = RECT + '<path d=\"m8 9 3 3-3 3\"/>'", fixed = TRUE)
  expect_match(js, "OPEN = RECT + '<path d=\"m10 15-3-3 3-3\"/>'", fixed = TRUE)
  # "Hide" at the right end of the strip, gone while the chat is collapsed
  expect_match(css, ".ca-ws-hide { position: absolute; right: 0;", fixed = TRUE)
  expect_match(css, ".bslib-sidebar-layout.sidebar-collapsed .ca-ws-hide { display: none; }", fixed = TRUE)
  # the drawer only in narrow layouts
  expect_match(css, ".bslib-sidebar-layout.ca-ws-narrow.ca-ws-drawer > .main", fixed = TRUE)
  # dragging the chat width: iframes must not take the mouse events
  expect_match(css, 'html[data-bslib-sidebar-resizing="true"] iframe { pointer-events: none !important; }', fixed = TRUE)
})
