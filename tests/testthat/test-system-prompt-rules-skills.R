# system_prompt =, instruction rules folders, btw.md frontmatter, skill_source()

.fake_chat <- function() {
  ellmer::chat_openai_compatible(base_url = "http://localhost:1", model = "x",
                                 credentials = function() "x", echo = "none")
}

.write_skill <- function(dir, name, desc = paste("Skill", name)) {
  d <- file.path(dir, name)
  dir.create(d, recursive = TRUE, showWarnings = FALSE)
  writeLines(c("---", paste0("name: ", name), paste0("description: ", desc), "---",
               paste("Body of", name)), file.path(d, "SKILL.md"))
  d
}

# ---------------------------------------------------------------------------
# system_prompt
# ---------------------------------------------------------------------------

test_that(".resolve_system_prompt accepts every documented form", {
  tmp <- withr::local_tempdir()
  writeLines("FILE PROMPT", file.path(tmp, "p.md"))
  expect_equal(codeagent:::.resolve_system_prompt(NULL)$type, "preset")
  expect_equal(codeagent:::.resolve_system_prompt("X"), list(type = "custom", text = "X"))
  p <- codeagent:::.resolve_system_prompt(system_prompt_preset(append = c("A", "B")))
  expect_equal(p, list(type = "preset", append = "A\n\nB"))
  expect_equal(codeagent:::.resolve_system_prompt(
    list(type = "preset", preset = "claude_code", append = "Z"))$append, "Z")
  expect_equal(codeagent:::.resolve_system_prompt(system_prompt_file("p.md"), cwd = tmp)$text,
               "FILE PROMPT")
  expect_equal(codeagent:::.resolve_system_prompt(list(type = "file", path = "p.md"), cwd = tmp)$text,
               "FILE PROMPT")
})

test_that(".resolve_system_prompt rejects bad input", {
  tmp <- withr::local_tempdir()
  expect_error(codeagent:::.resolve_system_prompt(c("a", "b")), "single string")
  expect_error(codeagent:::.resolve_system_prompt(system_prompt_file("nope.md"), cwd = tmp),
               "not found")
  expect_error(codeagent:::.resolve_system_prompt(list(type = "other")), "type")
  expect_error(system_prompt_preset(preset = "other"), "codeagent")
  expect_error(codeagent:::.resolve_system_prompt(42), "system_prompt")
})

test_that("codeagent_client(system_prompt =) shapes the prompt; CLAUDE.md is kept", {
  tmp <- withr::local_tempdir()
  writeLines("PROJECT RULE LINE", file.path(tmp, "CLAUDE.md"))
  base <- codeagent_client(.fake_chat(), cwd = tmp, setting_sources = "project",
                           register_tools = FALSE, skills = FALSE)
  sp0 <- base$chat$get_system_prompt()
  expect_match(sp0, "PROJECT RULE LINE", fixed = TRUE)
  expect_match(sp0, "# Executing actions with care", fixed = TRUE)

  app <- codeagent_client(.fake_chat(), cwd = tmp, setting_sources = "project",
                          register_tools = FALSE, skills = FALSE,
                          system_prompt = system_prompt_preset(append = "APPENDED TEXT"))
  sp1 <- app$chat$get_system_prompt()
  expect_match(sp1, "# Executing actions with care", fixed = TRUE)
  expect_match(sp1, "APPENDED TEXT", fixed = TRUE)
  expect_lt(regexpr("APPENDED TEXT", sp1, fixed = TRUE),
            regexpr("PROJECT RULE LINE", sp1, fixed = TRUE))

  cus <- codeagent_client(.fake_chat(), cwd = tmp, setting_sources = "project",
                          register_tools = FALSE, skills = FALSE,
                          system_prompt = "You are a custom agent.")
  sp2 <- cus$chat$get_system_prompt()
  expect_true(startsWith(sp2, "You are a custom agent."))
  expect_false(grepl("# Executing actions with care", sp2, fixed = TRUE))
  expect_match(sp2, "PROJECT RULE LINE", fixed = TRUE)
})

test_that("a custom system prompt survives tool registration", {
  tmp <- withr::local_tempdir()
  cl <- codeagent_client(.fake_chat(), cwd = tmp, setting_sources = "project",
                         tools = c("Read"), skills = FALSE,
                         system_prompt = "CUSTOM ONLY")
  expect_true(startsWith(cl$chat$get_system_prompt(), "CUSTOM ONLY"))
})

# ---------------------------------------------------------------------------
# Instruction files: .claude/CLAUDE.md, rules folders, btw.md frontmatter
# ---------------------------------------------------------------------------

test_that("project rules and .claude/CLAUDE.md load in order; paths-scoped rules are skipped", {
  tmp <- withr::local_tempdir()
  dir.create(file.path(tmp, ".claude", "rules", "sub"), recursive = TRUE)
  dir.create(file.path(tmp, ".codeagent", "rules"), recursive = TRUE)
  writeLines("TOP CLAUDE", file.path(tmp, "CLAUDE.md"))
  writeLines("DOT CLAUDE", file.path(tmp, ".claude", "CLAUDE.md"))
  writeLines(c("---", "description: x", "---", "RULE A"), file.path(tmp, ".claude", "rules", "a.md"))
  writeLines("RULE B", file.path(tmp, ".claude", "rules", "sub", "b.md"))
  writeLines(c("---", "paths:", "  - \"R/**/*.R\"", "---", "SCOPED RULE"),
             file.path(tmp, ".claude", "rules", "scoped.md"))
  writeLines("RULE C", file.path(tmp, ".codeagent", "rules", "c.md"))
  writeLines("not markdown", file.path(tmp, ".claude", "rules", "skip.txt"))

  md <- codeagent:::.load_claude_md(tmp, user = FALSE, project = TRUE, root = tmp)
  pos <- vapply(c("TOP CLAUDE", "DOT CLAUDE", "RULE A", "RULE B", "RULE C"),
                function(x) regexpr(x, md, fixed = TRUE)[[1]], numeric(1))
  expect_true(all(pos > 0))
  expect_equal(order(pos), seq_along(pos))
  expect_false(grepl("SCOPED RULE", md, fixed = TRUE))
  expect_false(grepl("description: x", md, fixed = TRUE))
  expect_false(grepl("not markdown", md, fixed = TRUE))
  expect_match(attr(md, "conditional_rules"), "scoped.md$")
  expect_match(md, "<!-- source: ./.claude/rules/a.md -->", fixed = TRUE)
})

test_that("rules are not loaded when the project source is off", {
  tmp <- withr::local_tempdir()
  dir.create(file.path(tmp, ".claude", "rules"), recursive = TRUE)
  writeLines("RULE A", file.path(tmp, ".claude", "rules", "a.md"))
  expect_null(codeagent:::.load_claude_md(tmp, user = FALSE, project = FALSE))
})

test_that("btw.md frontmatter is stripped, its body kept", {
  tmp <- withr::local_tempdir()
  writeLines(c("---", "client: openai/gpt-4.1", "tools: [docs]", "---", "BTW BODY"),
             file.path(tmp, "btw.md"))
  md <- codeagent:::.load_claude_md(tmp, user = FALSE, project = TRUE, root = tmp)
  expect_match(md, "BTW BODY", fixed = TRUE)
  expect_false(grepl("client: openai", md, fixed = TRUE))
})

test_that("user-level rules load before project instructions", {
  home <- withr::local_tempdir()
  proj <- withr::local_tempdir()
  dir.create(file.path(home, ".claude", "rules"), recursive = TRUE)
  writeLines("USER RULE", file.path(home, ".claude", "rules", "u.md"))
  writeLines("PROJECT CLAUDE", file.path(proj, "CLAUDE.md"))
  withr::local_envvar(HOME = home)
  md <- codeagent:::.load_claude_md(proj, user = TRUE, project = TRUE, root = proj)
  expect_lt(regexpr("USER RULE", md, fixed = TRUE), regexpr("PROJECT CLAUDE", md, fixed = TRUE))
})

# ---------------------------------------------------------------------------
# skill_source()
# ---------------------------------------------------------------------------

test_that("skill_source picks named skills from a project root and a skills dir", {
  a <- withr::local_tempdir(); b <- withr::local_tempdir()
  for (n in c("one", "two", "three")) .write_skill(file.path(a, ".claude", "skills"), n)
  .write_skill(b, "four")
  m <- codeagent:::.select_skills(list(skill_source(a, select = c("one", "three")),
                                       skill_source(b)), cwd = a)
  expect_setequal(names(m), c("one", "three", "four"))
})

test_that("a single skill directory is accepted, as an entry or a source", {
  a <- withr::local_tempdir()
  d <- .write_skill(a, "solo")
  expect_named(codeagent:::.select_skills(d, cwd = a), "solo")
  expect_named(codeagent:::.select_skills(list(skill_source(d)), cwd = a), "solo")
})

test_that("unknown names and clashes are errors; a namespace resolves a clash", {
  a <- withr::local_tempdir(); b <- withr::local_tempdir()
  .write_skill(a, "dup"); .write_skill(b, "dup"); .write_skill(b, "other")
  expect_error(codeagent:::.select_skills(list(skill_source(a, select = "nope")), cwd = a),
               "Available there: dup")
  expect_error(codeagent:::.select_skills(list(skill_source(a), skill_source(b)), cwd = a),
               "namespace")
  m <- codeagent:::.select_skills(
    list(skill_source(a), skill_source(b, namespace = "erp2")), cwd = a)
  expect_setequal(names(m), c("dup", "erp2:dup", "erp2:other"))
  expect_equal(m[["erp2:dup"]]$name, "erp2:dup")
  expect_equal(load_skill_prompt("erp2:dup", cwd = a,
                                 skills = list(skill_source(b, namespace = "erp2"))),
               "Body of dup")
})

test_that("skill_source validates its arguments", {
  expect_error(skill_source(""), "path")
  expect_error(skill_source("x", select = "config-*"), "wildcards")
  expect_error(skill_source("x", namespace = "bad name"), "namespace")
  expect_error(codeagent:::.select_skills(list(skill_source("/no/such/dir")), cwd = tempdir()),
               "not found")
  expect_error(codeagent:::.check_skills_arg(list(1)), "skill_source")
})

test_that("codeagent_client keeps a skill_source selection across cwd changes", {
  a <- withr::local_tempdir(); w <- withr::local_tempdir()
  .write_skill(file.path(a, ".claude", "skills"), "picked")
  .write_skill(file.path(a, ".claude", "skills"), "left-out")
  cl <- codeagent_client(.fake_chat(), cwd = w, setting_sources = "project",
                         register_tools = FALSE,
                         skills = list(skill_source(a, select = "picked")))
  expect_named(list_skills_meta(w, cl$settings$skills), "picked")
  expect_true(.is_abs <- codeagent:::.is_absolute_path(cl$settings$skills[[1]]$path))
})

test_that("slash parsing keeps hyphens and namespaces in skill names", {
  p <- codeagent:::.preprocess_input("/erp2:parameter-guidance t_dm")
  expect_equal(p$name, "erp2:parameter-guidance")
  expect_equal(p$args, "t_dm")
  expect_equal(codeagent:::.preprocess_input("/compact")$name, "compact")
})
