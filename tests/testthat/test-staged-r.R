# staged_r_tool(): code checked, simulated stage visible to the model, real
# stage only after the same code succeeded on simulated data, and the model
# learns only ok / a failure class from the real run.

wait_p <- function(p, secs = 5) {
  if (!promises::is.promise(p)) return(p)
  out <- NULL; done <- FALSE
  promises::then(p, function(v) { out <<- v; done <<- TRUE })
  t0 <- Sys.time()
  while (!done && difftime(Sys.time(), t0, units = "secs") < secs) later::run_now(0.05)
  out
}
call_tool <- function(tool, ...) wait_p(tool(...))
val <- function(r) r@value

test_that("the check allows data work and refuses files, processes, eval, environments and string functions", {
  ok <- c("ADSL |> dplyr::filter(AGE == max(AGE)) |> dplyr::select(USUBJID, AGE)",
          "x <- ADAE %>% group_by(USUBJID) %>% summarise(n = n()); x[x$n > 2, ]",
          "f <- function(d) d[order(-d$AGE), ]; head(f(ADSL), 5)",
          "ggplot2::ggplot(ADSL, ggplot2::aes(AGE)) + ggplot2::geom_histogram()",
          "ADSL %>% mutate(across(c(AGE), ~ .x * 2))")
  for (x in ok) expect_null(staged_r_check(x), info = x)
  bad <- c('system("id")', 'readRDS("/x")', 'eval(parse(text = "1"))', 'get("system")("id")', 'sapply("id", "system")',
           'base:::system("id")', 'environment(f)', 'x <<- 1', 'f <- system; f("id")', 'library(httr)',
           'Sys.getenv("TOKEN")', 'do.call("system", list("id"))', 'file.exists("/etc/passwd")', 'cat(1, file = "/tmp/x")',
           '(function() system)()("id")', 'utils::read.csv("/x")', 'options(warn = 2)', 'unknownfun(1)')
  for (x in bad) expect_false(is.null(staged_r_check(x)), info = x)
  expect_match(staged_r_check("1 +"), "does not parse")
})

test_that("the hash ignores layout", {
  expect_identical(.staged_r_hash("x<-1;x+1"), .staged_r_hash("x <- 1\n x + 1"))
  expect_false(identical(.staged_r_hash("x <- 1"), .staged_r_hash("x <- 2")))
})

test_that("real runs only after the same code succeeded on simulated data; the model gets no details", {
  ran <- character()
  sim <- function(code) { ran <<- c(ran, "sim"); list(ok = TRUE, type = "table", columns = c("USUBJID", "AGE"), rows = 3L,
                                                         preview = "SIM-1 70", extra = list(display = list(title = "sim")))
  }
  real <- function(code) { ran <<- c(ran, "real"); list(ok = TRUE, type = "table", columns = c("USUBJID", "AGE"), rows = 1L,
                                                          preview = "REAL-VALUE 88", output = "REAL", extra = list(display = list(title = "real")))
  }
  t <- staged_r_tool(sim, real)
  code <- "ADSL[ADSL$AGE == max(ADSL$AGE), c('USUBJID', 'AGE')]"
  r0 <- call_tool(t, code = code, stage = "real")
  expect_false(val(r0)$ok); expect_match(val(r0)$error, "stage = \"sim\" first"); expect_length(ran, 0L)
  r1 <- call_tool(t, code = code, stage = "sim")
  expect_true(val(r1)$ok); expect_identical(val(r1)$preview, "SIM-1 70"); expect_identical(val(r1)$data, "SIMULATED")
  r2 <- call_tool(t, code = paste0(" ", code, "  "), stage = "real")       # same code, other layout
  v <- val(r2)
  expect_true(v$ok); expect_identical(v$columns, c("USUBJID", "AGE"))
  expect_null(v$rows); expect_null(v$preview); expect_null(v$output)
  expect_false(grepl("REAL|88", paste(unlist(v), collapse = " ")))
  expect_identical(r2@extra$display$title, "real")                           # the user's card
  expect_identical(ran, c("sim", "real"))
  # other code: refused on real
  expect_false(val(call_tool(t, code = "ADSL[1, ]", stage = "real"))$ok)
})

test_that("a failed real run gives a class only; after the limit no more real runs; columns from data are withheld", {
  real <- function(code) list(ok = FALSE, error = "object 'AGEX' not found: value 88")
  t <- staged_r_tool(function(code) list(ok = TRUE, type = "table", columns = "a"), real, max_real_failures = 2L)
  call_tool(t, code = "ADSL", stage = "sim")
  v <- val(call_tool(t, code = "ADSL", stage = "real"))
  expect_identical(v$error_class, "missing_column"); expect_false(grepl("88|AGEX", paste(unlist(v), collapse = " ")))
  call_tool(t, code = "ADSL", stage = "real")
  expect_match(val(call_tool(t, code = "ADSL", stage = "real"))$error, "no more real runs")
  # real columns differ from simulated ones (e.g. made from values): not passed on
  t2 <- staged_r_tool(function(code) list(ok = TRUE, type = "table", columns = c("A", "B")),
                      function(code) list(ok = TRUE, type = "table", columns = c("A", "SECRET")))
  call_tool(t2, code = "ADSL", stage = "sim")
  expect_null(val(call_tool(t2, code = "ADSL", stage = "real"))$columns)
})

test_that("refused code never runs; error classes", {
  n <- 0L
  t <- staged_r_tool(function(code) { n <<- n + 1L; list(ok = TRUE) }, function(code) { n <<- n + 1L; list(ok = TRUE) })
  expect_false(val(call_tool(t, code = 'system("id")', stage = "sim"))$ok)
  expect_identical(n, 0L)
  expect_identical(staged_r_error_class("reached elapsed time limit"), "timeout")
  expect_identical(staged_r_error_class("non-numeric argument to binary operator"), "type_error")
  expect_identical(staged_r_error_class("anything with 42"), "other")
})
