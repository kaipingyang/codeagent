test_that("each grouping row's drop-down offers Select all and Clear", {
  h <- as.character(.grouping_ui("g", "Groups", c("A", "B", "A + X"), "Mono: A, B"))
  expect_match(h, 'class="btn btn-link btn-sm ca-grp-all"', fixed = TRUE)
  expect_match(h, 'class="btn btn-link btn-sm ca-grp-none"', fixed = TRUE)
  # in every row and in the "Add group" template
  expect_identical(lengths(regmatches(h, gregexpr("ca-grp-all", h, fixed = TRUE))), 2L)
  js <- paste(readLines(system.file("www", "interaction.js", package = "codeagent")), collapse = "\n")
  expect_match(js, "if (!c.disabled) c.checked = on", fixed = TRUE)    # taken choices are not selected
})
