# codeagent_client(rule_files =) / rule_source(): the host names its rule
# files as it names its skills; the default discovery is unchanged.

mk_rules <- function() {
  d <- withr::local_tempdir(.local_envir = parent.frame())
  rd <- file.path(d, "rules"); dir.create(file.path(rd, "sub"), recursive = TRUE)
  writeLines(c("---", "status: confirmed", "note: for people", "---", "Rule A text."), file.path(rd, "A.md"))
  writeLines(c("---", "status: draft", "---", "Rule B text."), file.path(rd, "B.md"))
  writeLines("Rule C text.", file.path(rd, "sub", "C.md"))
  writeLines(c("---", "paths: \"*.R\"", "---", "Scoped rule."), file.path(rd, "S.md"))
  d
}

test_that("default discovery is unchanged; FALSE loads no rule files", {
  ws <- withr::local_tempdir()
  writeLines("# ws", file.path(ws, "CLAUDE.md"))
  dir.create(file.path(ws, ".claude", "rules"), recursive = TRUE)
  writeLines("Discovered rule.", file.path(ws, ".claude", "rules", "x.md"))
  expect_match(.load_claude_md(ws, user = FALSE, root = ws), "Discovered rule.", fixed = TRUE)
  md <- .load_claude_md(ws, user = FALSE, root = ws, rule_files = FALSE)
  expect_false(grepl("Discovered rule.", md, fixed = TRUE))
  expect_match(md, "# ws", fixed = TRUE)
})

test_that("a rule directory: every rule, frontmatter stripped, paths: skipped, labelled by the directory", {
  d <- mk_rules(); ws <- withr::local_tempdir()
  dir.create(file.path(ws, ".claude", "rules"), recursive = TRUE)
  writeLines("Discovered rule.", file.path(ws, ".claude", "rules", "x.md"))
  md <- .load_claude_md(ws, user = FALSE, root = ws, rule_files = file.path(d, "rules"))
  for (t in c("Rule A text.", "Rule B text.", "Rule C text.")) expect_match(md, t, fixed = TRUE)
  expect_false(grepl("Discovered rule.", md, fixed = TRUE))       # the host's rules replace discovery
  expect_false(grepl("for people", md, fixed = TRUE))
  expect_false(grepl("Scoped rule.", md, fixed = TRUE))
  expect_match(md, "<!-- source: rules/A.md -->", fixed = TRUE)
  expect_match(md, "<!-- source: rules/sub/C.md -->", fixed = TRUE)
  expect_true("S.md" %in% basename(attr(md, "conditional_rules")))
})

test_that("rule_source() selects by name or by frontmatter, with a namespace label", {
  d <- mk_rules(); ws <- withr::local_tempdir()
  md <- .load_claude_md(ws, user = FALSE, root = ws,
                        rule_files = list(rule_source(file.path(d, "rules"), select = function(meta, name) identical(meta$status, "confirmed"),
                                                      namespace = "team")))
  expect_match(md, "Rule A text.", fixed = TRUE)
  expect_false(grepl("Rule B text.", md, fixed = TRUE) || grepl("Rule C text.", md, fixed = TRUE))
  expect_match(md, "<!-- source: team/A.md -->", fixed = TRUE)
  md2 <- .load_claude_md(ws, user = FALSE, root = ws, rule_files = list(rule_source(file.path(d, "rules"), select = c("B", "sub/C"))))
  expect_match(md2, "Rule B text.", fixed = TRUE); expect_match(md2, "Rule C text.", fixed = TRUE)
  expect_false(grepl("Rule A text.", md2, fixed = TRUE))
  expect_error(.resolve_rule_files(list(rule_source(file.path(d, "rules"), select = "Z")), ws), "Unknown rule.*Available there: A, B, S, sub/C")
  expect_error(rule_source(1), "single file")
  expect_error(.check_rule_files_arg(list(1)), "rule_files")
})

test_that("a project root (its .claude/rules) and a single file; the CLAUDE.md files come first", {
  d <- mk_rules(); root <- withr::local_tempdir(); ws <- withr::local_tempdir()
  writeLines("# ws", file.path(ws, "CLAUDE.md"))
  dir.create(file.path(root, ".claude", "rules"), recursive = TRUE)
  writeLines("Root rule.", file.path(root, ".claude", "rules", "r.md"))
  md <- .load_claude_md(ws, user = FALSE, root = ws, rule_files = c(root, file.path(d, "rules", "A.md")))
  expect_match(md, "Root rule.", fixed = TRUE); expect_match(md, "Rule A text.", fixed = TRUE)
  expect_lt(regexpr("# ws", md, fixed = TRUE), regexpr("Root rule.", md, fixed = TRUE))
  expect_match(md, "<!-- source: rules/r.md -->", fixed = TRUE)
})

test_that("codeagent_client(rule_files =) reaches the system prompt", {
  d <- mk_rules(); ws <- withr::local_tempdir()
  chat <- ellmer::chat_openai_compatible(base_url = "http://127.0.0.1:1", model = "x", credentials = function() "x", echo = "none")
  cl <- codeagent_client(chat, cwd = ws, register_tools = FALSE, setting_sources = "project", claude_md_root = ws, skills = FALSE,
                         rule_files = list(rule_source(file.path(d, "rules"), select = "A")))
  sp <- cl$chat$get_system_prompt()
  expect_match(sp, "Rule A text.", fixed = TRUE)
  expect_false(grepl("Rule B text.", sp, fixed = TRUE))
  expect_error(codeagent_client(chat, cwd = ws, register_tools = FALSE, rule_files = list(2)), "rule_files")
})
