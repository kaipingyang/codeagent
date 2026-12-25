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
  for (cls in c("ca-ws-chat-only", "ca-ws-narrow", "ca-ws-drawer", "ca-ws-hide", "ca-ws-drawer-dock", "ca-ws-drawer-close")) {
    expect_match(js, cls, fixed = TRUE)
    expect_match(css, cls, fixed = TRUE)
  }
  expect_match(css, ".ca-ws-toggle.has-new .ca-ws-toggle-dot", fixed = TRUE)
})
