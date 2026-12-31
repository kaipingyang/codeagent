# shield_context(): identifier-shaped values flagged by their context (a
# subject column name next to them, or the same shape repeated). One strategy
# for every edge. Made-up values only.

ctx_shield <- function(policy = "ask", ...) {
  DataShield$new(strategies = list(shield_egress(max_rows = 0L), shield_regex(),
                                   shield_context(known_ids = c("BGB-TEST-001", "BGB-11417-101"), ...),
                                   shield_prompt(policy)))
}
listing <- paste0("USUBJID SUBJID AGE SEX ",
                  paste(rep("QX-12345-678 0001 64 F", 6), collapse = " "))   # a paste without line breaks

test_that("candidates: identifier shapes in, dates / keys / versions / known IDs out", {
  cfg <- shield_context(known_ids = "BGB-TEST-001")$config$context_rule
  cand <- function(x) codeagent:::.data_shield_context_candidates(x, cfg)$value
  expect_identical(cand("QX-12345-678"), "QX-12345-678")
  expect_identical(cand("XYZ-A100-001-123456-001"), "XYZ-A100-001-123456-001")
  for (x in c("BGB-TEST-001", "2026-12-30", "2026-12-30T08", "30-12-2026", "0.5.1.9000",
              "t_ae_socpt_grd3", "18-65", "1001", "a3f9c21", "QX-12-AB", "ADSL_TRTGRP1_2"))
    expect_length(cand(x), 0L)
})

test_that("the jie1.liu shape: column names and a repeated value ask in the input gate", {
  sh <- ctx_shield()
  r <- codeagent:::.input_gate_scan(listing, settings = list(data_shield_engine = sh))
  expect_identical(r$action, "ask")
  expect_match(r$question, "not from the data loaded here")
  expect_match(r$gate_reason, "USUBJID")
  expect_match(r$gate_reason, "6 times")
  expect_false(grepl("QX-12345-678", r$gate_reason, fixed = TRUE))
  expect_identical(r$input, listing)   # held unchanged for the user to decide
})

test_that("a column name next to one value asks; three same-shape values ask", {
  sh <- ctx_shield()
  r1 <- codeagent:::.input_gate_scan("Show the AEs where SUBJID = QX-12345-678", settings = list(data_shield_engine = sh))
  expect_identical(r1$action, "ask")
  r2 <- codeagent:::.input_gate_scan("compare QX-12345-678, QX-23456-789 and QX-34567-891",
                                     settings = list(data_shield_engine = sh))
  expect_identical(r2$action, "ask")
  expect_match(r2$gate_reason, "3 times")
})

test_that("ordinary questions are not flagged", {
  sh <- ctx_shield()
  for (x in c("Generate t_dm for BGB-TEST-001",
              "Compare BGB-11417-101 with BGB-TEST-001",
              "what does USUBJID mean?",
              "AEs between 2026-01-01 and 2026-12-30 for ages 18-65",
              "subject 1001 please; codeagent 0.5.1.9000, key t_ae_socpt_grd3",
              "one other study QX-12345-678 is mentioned")) {
    r <- codeagent:::.input_gate_scan(x, settings = list(data_shield_engine = sh))
    expect_identical(r$action, "pass", info = x)
  }
})

test_that("without a question card the flagged values are replaced", {
  sh <- ctx_shield()
  r <- codeagent:::.input_gate_guarded(listing, settings = list(data_shield_engine = sh), can_ask = FALSE)
  expect_identical(r$action, "redact")
  expect_false(grepl("QX-12345-678", r$input, fixed = TRUE))
  expect_match(r$input, "USUBJID", fixed = TRUE)
})

test_that("shield_prompt('block') blocks; on_prompt = 'block' blocks", {
  r <- codeagent:::.input_gate_scan(listing, settings = list(data_shield_engine = ctx_shield("block")))
  expect_identical(r$action, "block")
  r2 <- codeagent:::.input_gate_scan(listing, settings = list(data_shield_engine = ctx_shield("ask", on_prompt = "block")))
  expect_identical(r2$action, "block")
})

test_that("the loaded study's identifiers are still blocked by value_match first", {
  sh <- ctx_shield()
  sh$register_data(data.frame(USUBJID = sprintf("QZ-321-%04d", 1:20), ARM = rep(c("A", "B"), 10)),
                   name = "ADSL", sensitivity = c(USUBJID = "identifier"))
  r <- codeagent:::.input_gate_scan("USUBJID QZ-321-0007", settings = list(data_shield_engine = sh))
  expect_identical(r$action, "block")
})

test_that("tool results: values next to a column name are replaced; repeats alone are not", {
  sh <- ctx_shield()
  e <- sh$scan_egress(ellmer::ContentToolResult(value = "rows: USUBJID QX-12345-678, AGE 64"))
  txt <- if (is.character(e)) e else as.character(e@value)
  expect_false(grepl("QX-12345-678", txt, fixed = TRUE))
  expect_match(txt, "[REDACTED]", fixed = TRUE)
  e2 <- sh$scan_egress(ellmer::ContentToolResult(value = "studies: BGB-11111-101 BGB-11111-102 BGB-11111-103"))
  # a column name further away (a config row mentioning USUBJID) does not count
  far <- paste0("Study=BGB-22222-101, Condition=", strrep("x", 60), " USUBJID")
  e3 <- sh$scan_egress(ellmer::ContentToolResult(value = far))
  expect_match(if (is.character(e3)) e3 else as.character(e3@value), "BGB-22222-101", fixed = TRUE)
  expect_match(if (is.character(e2)) e2 else as.character(e2@value), "BGB-11111-102", fixed = TRUE)
  ev <- sh$audit(); ev <- if (is.data.frame(ev)) ev else do.call(rbind, lapply(ev, as.data.frame))
  expect_true(any(ev$strategy == "context" & ev$action == "redact"))
  expect_false(any(grepl("QX-12345-678", unlist(ev), fixed = TRUE)))
})

test_that("the model's reply uses the output rules", {
  sh <- ctx_shield()
  r <- sh$scan_response("see USUBJID QX-12345-678", on_fail = "redact")
  expect_false(grepl("QX-12345-678", r$text, fixed = TRUE))
})

test_that("history: a held message is a placeholder until the user sends it", {
  s <- list(data_shield_engine = ctx_shield(), shiny_ask_question_fn = function(...) NULL)
  scrub <- codeagent:::.history_scrubber(s, NULL)
  expect_identical(scrub(listing), codeagent:::.HISTORY_HELD_CONTEXT_TEXT)
  expect_identical(scrub("Generate t_dm for BGB-TEST-001"), "Generate t_dm for BGB-TEST-001")
})

test_that("shield_context() validates its arguments", {
  expect_error(shield_context(columns = character()))
  expect_error(shield_context(prompt_rules = "nope"))
  expect_error(shield_context(min_repeats = 1))
  expect_error(shield_context(known_ids = 1))
})

test_that("the nearest-column check matches a pairwise comparison", {
  set.seed(42)
  for (i in 1:50) {
    x <- sample.int(5000L, sample.int(40L, 1L)); v <- sample.int(5000L, sample.int(40L, 1L))
    w <- sample(c(0L, 5L, 30L, 200L), 1L)
    brute <- vapply(x, function(p) any(abs(p - v) <= w), logical(1))
    expect_identical(.data_shield_context_within(x, v, w), brute)
  }
  expect_true(is.character(shield_context()$config$context_rule$column_regex))
})
