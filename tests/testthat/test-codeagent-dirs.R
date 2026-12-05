# codeagent's own dot-directories: .codeagent/skills (project and ~), and
# .codeagent/rules (project and ~), next to Claude Code's .claude/ ones.

skill <- function(dir, name, desc) {
  d <- file.path(dir, name); dir.create(d, recursive = TRUE, showWarnings = FALSE)
  writeLines(c("---", paste0("name: ", name), paste0("description: ", desc), "---", "body"), file.path(d, "SKILL.md"))
}

test_that(".codeagent/skills is discovered and wins a same-named .claude/skills skill", {
  ws <- withr::local_tempdir()
  skill(file.path(ws, ".codeagent", "skills"), "ca-only", "from codeagent dir")
  skill(file.path(ws, ".claude", "skills"), "both", "from claude dir")
  skill(file.path(ws, ".codeagent", "skills"), "both", "from codeagent dir")
  m <- .discover_skills(ws)
  expect_true("ca-only" %in% names(m))
  expect_identical(m[["both"]]$description, "from codeagent dir")
  # a project root given to skill_source() uses it too
  got <- .select_skills(list(skill_source(ws, select = "ca-only")), ws)
  expect_named(got, "ca-only")
})

test_that("~/.codeagent/skills and ~/.codeagent/rules are user-level dirs", {
  home <- withr::local_tempdir(); withr::local_envvar(HOME = home)
  skill(file.path(home, ".codeagent", "skills"), "user-skill", "from home")
  ws <- withr::local_tempdir()
  expect_true("user-skill" %in% names(.discover_skills(ws)))
  dir.create(file.path(home, ".codeagent", "rules"), recursive = TRUE)
  writeLines("User codeagent rule.", file.path(home, ".codeagent", "rules", "u.md"))
  dir.create(file.path(ws, ".codeagent", "rules"), recursive = TRUE)
  writeLines("Project codeagent rule.", file.path(ws, ".codeagent", "rules", "p.md"))
  md <- .load_claude_md(ws, user = TRUE, root = ws)
  expect_match(md, "User codeagent rule.", fixed = TRUE)
  expect_match(md, "Project codeagent rule.", fixed = TRUE)
})
