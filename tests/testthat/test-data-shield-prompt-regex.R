# A host's shield_regex() rules apply to what the user types (scan_prompt), not
# only to tool results: one rule set for every edge. Made-up values only.

test_that("custom shield_regex() rules redact in the prompt as in tool results", {
  rx <- c(made_up_id = "\\bQZ-[0-9]{3}-[0-9]{4}\\b")
  sh <- DataShield$new(strategies = list(shield_regex(patterns = rx), shield_prompt("redact")))
  p <- sh$scan_prompt("check QZ-123-4567 please", on_fail = "redact")
  expect_identical(p$action, "redact")
  expect_false(grepl("QZ-123-4567", p$text, fixed = TRUE))
  expect_match(p$text, "[REDACTED]", fixed = TRUE)
  e <- sh$scan_egress(ellmer::ContentToolResult(value = "id QZ-123-4567"))
  txt <- if (is.character(e)) e else as.character(e@value)
  expect_false(grepl("QZ-123-4567", txt, fixed = TRUE))
})

test_that("built-in rules still apply to the prompt with and without custom rules", {
  for (sh in list(DataShield$new(strategies = list(shield_prompt("redact"))),
                  DataShield$new(strategies = list(shield_regex(patterns = c(x = "QZQZ[0-9]+")),
                                                   shield_prompt("redact"))))) {
    p <- sh$scan_prompt("mail me at someone@example.com", on_fail = "redact")
    expect_false(grepl("someone@example.com", p$text, fixed = TRUE))
  }
})

test_that("include_defaults = FALSE keeps the built-in rules on the prompt", {
  sh <- DataShield$new(strategies = list(
    shield_regex(patterns = c(x = "QZQZ[0-9]+"), include_defaults = FALSE), shield_prompt("redact")))
  p <- sh$scan_prompt("QZQZ12 and someone@example.com", on_fail = "redact")
  expect_false(grepl("QZQZ12", p$text, fixed = TRUE))
  expect_false(grepl("someone@example.com", p$text, fixed = TRUE))
  # tool results: only the custom rules
  e <- sh$scan_egress(ellmer::ContentToolResult(value = "QZQZ12 and someone@example.com"))
  txt <- if (is.character(e)) e else as.character(e@value)
  expect_false(grepl("QZQZ12", txt, fixed = TRUE))
  expect_match(txt, "someone@example.com", fixed = TRUE)
})

test_that("the prompt uses the configured ignore_case of shield_regex()", {
  sens <- DataShield$new(strategies = list(
    shield_regex(patterns = c(x = "QZQZ[0-9]+"), ignore_case = FALSE), shield_prompt("redact")))
  p <- sens$scan_prompt("qzqz12 and QZQZ34", on_fail = "redact")
  expect_match(p$text, "qzqz12", fixed = TRUE)
  expect_false(grepl("QZQZ34", p$text, fixed = TRUE))
  insens <- DataShield$new(strategies = list(
    shield_regex(patterns = c(x = "QZQZ[0-9]+")), shield_prompt("redact")))
  p <- insens$scan_prompt("qzqz12 and QZQZ34", on_fail = "redact")
  expect_false(grepl("qzqz12", p$text, fixed = TRUE))
  expect_false(grepl("QZQZ34", p$text, fixed = TRUE))
  # a built-in not in the configured set keeps its case-insensitive match
  only <- DataShield$new(strategies = list(
    shield_regex(patterns = c(x = "QZQZ[0-9]+"), include_defaults = FALSE, ignore_case = FALSE),
    shield_prompt("redact")))
  p <- only$scan_prompt("mail SOMEONE@EXAMPLE.COM", on_fail = "redact")
  expect_false(grepl("SOMEONE@EXAMPLE.COM", p$text, fixed = TRUE))
})

test_that("a registered identifier is still found when a custom rule also matches it", {
  rx <- c(made_up_id = "\\bQZ-[0-9]{3}-[0-9]{4}\\b")
  sh <- DataShield$new(strategies = list(shield_regex(patterns = rx), shield_prompt("ask")))
  sh$register_data(data.frame(USUBJID = sprintf("QZ-123-%04d", 1:20), ARM = rep(c("A", "B"), 10)), name = "ADSL",
                   sensitivity = c(USUBJID = "identifier"))
  p <- sh$scan_prompt("check QZ-123-0007 please", on_fail = "redact")
  expect_true(isTRUE(p$identifier))
  expect_false(grepl("QZ-123-0007", p$text, fixed = TRUE))
})

test_that("a prompt redaction by a regex rule is audited", {
  sh <- DataShield$new(strategies = list(shield_regex(patterns = c(made_up_id = "\\bQZ-[0-9]{3}-[0-9]{4}\\b")),
                                         shield_prompt("redact")))
  sh$scan_prompt("check QZ-999-4567 please", on_fail = "redact")
  ev <- sh$audit()
  ev <- if (is.data.frame(ev)) ev else do.call(rbind, lapply(ev, as.data.frame))
  expect_true(any(ev$edge == "prompt" & ev$strategy == "regex" & ev$action == "redact"))
})
