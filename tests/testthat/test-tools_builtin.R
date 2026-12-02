# tests/testthat/test-tools_builtin.R
# Unit tests for built-in tool logic (no API calls needed).
#
# ellmer::tool() returns an S7 ToolDef that extends `function`, so tools
# are directly callable: tool_obj(arg1, arg2, ...).
#
# Tools now return ContentToolResult objects. Use .tool_val() to extract
# the character value for assertions.

# Extract the string value from a tool result (ContentToolResult or character)
.tool_val <- function(x) {
  if (S7::S7_inherits(x, ellmer::ContentToolResult)) as.character(x@value)
  else if (is.character(x)) x
  else tryCatch(as.character(x), error = function(e) format(x))
}

# ---------------------------------------------------------------------------
# read_tool: limit=0 / offset-past-EOF bugs
# ---------------------------------------------------------------------------

test_that("read_tool: limit=0 returns empty string", {
  tmp <- withr::local_tempfile()
  writeLines(c("line1", "line2", "line3"), tmp)
  tool <- codeagent:::read_tool()
  expect_equal(.tool_val(tool(tmp, offset = NULL, limit = 0)), "")
})

test_that("read_tool: offset past EOF returns empty string", {
  tmp <- withr::local_tempfile()
  writeLines(c("line1", "line2"), tmp)
  tool <- codeagent:::read_tool()
  expect_equal(.tool_val(tool(tmp, offset = 99, limit = NULL)), "")
})

test_that("read_tool: offset=2 limit=1 returns exactly line 2", {
  tmp <- withr::local_tempfile()
  writeLines(c("alpha", "beta", "gamma"), tmp)
  tool <- codeagent:::read_tool()
  result <- tool(tmp, offset = 2, limit = 1)
  expect_match(.tool_val(result), "^2\tbeta$")
  expect_false(grepl("alpha", .tool_val(result)))
  expect_false(grepl("gamma", .tool_val(result)))
})

test_that("read_tool: line numbers are in ascending order (not reversed)", {
  tmp <- withr::local_tempfile()
  writeLines(c("A", "B", "C", "D", "E"), tmp)
  tool <- codeagent:::read_tool()
  result <- tool(tmp, offset = 2, limit = 3)
  nums   <- as.integer(sub("\t.*", "", strsplit(.tool_val(result), "\n")[[1L]]))
  expect_equal(nums, c(2L, 3L, 4L))
})

test_that("file tools resolve relative paths against their captured cwd", {
  root <- withr::local_tempdir()
  other <- withr::local_tempdir()
  tool <- codeagent:::write_tool(mode = "bypass", cwd = root)
  withr::with_dir(other, tool(
    file_path = "nested/out.txt", content = "safe"))
  expect_true(file.exists(file.path(root, "nested", "out.txt")))
  expect_false(file.exists(file.path(other, "nested", "out.txt")))
})

test_that("path canonicalizer passes the authorized absolute path to execution", {
  root <- withr::local_tempdir()
  other <- withr::local_tempdir()
  seen <- NULL
  tool <- ellmer::tool(
    function(path) { seen <<- path; path },
    name = "Format", description = "fixture",
    arguments = list(path = ellmer::type_string("path")))
  wrapped <- codeagent:::.wrap_tool_canonical_paths(tool, root)
  withr::with_dir(other, wrapped("file.R"))
  expect_identical(seen, codeagent:::.canonical_security_path(
    "file.R", root, allow_missing = TRUE))
})

test_that("cwd-bound btw search executes from the captured cwd", {
  root <- withr::local_tempdir()
  other <- withr::local_tempdir()
  tool <- ellmer::tool(
    function(term) { writeLines(term, "cwd-marker.txt"); term },
    name = "btw_tool_files_search", description = "fixture",
    arguments = list(term = ellmer::type_string("term")))
  wrapped <- codeagent:::.wrap_tool_canonical_paths(tool, root)
  withr::with_dir(other, wrapped("needle"))
  expect_true(file.exists(file.path(root, "cwd-marker.txt")))
  expect_false(file.exists(file.path(other, "cwd-marker.txt")))
})

# ---------------------------------------------------------------------------
# edit_tool: gregexpr no-match detection
# ---------------------------------------------------------------------------

test_that("edit_tool returns error when old_string not found", {
  tmp <- withr::local_tempfile()
  writeLines(c("hello world", "foo bar"), tmp)
  tool   <- codeagent:::edit_tool(mode = "bypass")
  result <- tool(tmp, "NONEXISTENT_STRING", "replacement", replace_all = FALSE)
  expect_match(.tool_val(result), "\\[Error\\].*not found", ignore.case = TRUE)
  expect_equal(readLines(tmp), c("hello world", "foo bar"))
})

test_that("edit_tool returns error when old_string appears more than once", {
  tmp <- withr::local_tempfile()
  writeLines(c("dup line", "dup line", "other"), tmp)
  tool   <- codeagent:::edit_tool(mode = "bypass")
  result <- tool(tmp, "dup line", "replaced", replace_all = FALSE)
  expect_match(.tool_val(result), "\\[Error\\].*2.*times", ignore.case = TRUE)
})

test_that("edit_tool succeeds when old_string appears exactly once", {
  tmp <- withr::local_tempfile()
  writeLines(c("find me", "leave alone"), tmp)
  tool   <- codeagent:::edit_tool(mode = "bypass")
  result <- tool(tmp, "find me", "replaced", replace_all = FALSE)
  expect_match(.tool_val(result), "Edited:")
  content <- paste(readLines(tmp), collapse = "\n")
  expect_true(grepl("replaced", content))
  expect_false(grepl("find me", content))
})

# ---------------------------------------------------------------------------
# multi_edit_tool: gregexpr no-match detection
# ---------------------------------------------------------------------------

test_that("multi_edit_tool returns error when old_string not found", {
  tmp <- withr::local_tempfile()
  writeLines(c("existing content", "second line"), tmp)
  tool   <- codeagent:::multi_edit_tool(mode = "bypass")
  edits  <- list(list(old_string = "DOES_NOT_EXIST", new_string = "X"))
  result <- tool(tmp, edits)
  expect_match(.tool_val(result), "\\[Error\\].*found 0", ignore.case = TRUE)
  expect_equal(readLines(tmp), c("existing content", "second line"))
})

test_that("multi_edit_tool aborts on first failed edit without partial apply", {
  tmp <- withr::local_tempfile()
  writeLines(c("aaa", "bbb"), tmp)
  tool  <- codeagent:::multi_edit_tool(mode = "bypass")
  edits <- list(list(old_string = "MISSING", new_string = "X"))
  result <- tool(tmp, edits)
  expect_match(.tool_val(result), "\\[Error\\]", ignore.case = TRUE)
  expect_equal(readLines(tmp), c("aaa", "bbb"))
})

# ---------------------------------------------------------------------------
# bash_tool: run_in_background
# ---------------------------------------------------------------------------

test_that("bash_tool: run_in_background=TRUE returns background message immediately", {
  tool   <- codeagent:::bash_tool(mode = "bypass")
  # Use a harmless no-op command; timing would be flaky so just check return value.
  result <- tool("true", run_in_background = TRUE)
  expect_match(.tool_val(result), "Background", ignore.case = TRUE)
  expect_match(.tool_val(result), "command started", ignore.case = TRUE)
})

test_that("bash_tool: run_in_background=FALSE (default) does NOT return background message", {
  tool   <- codeagent:::bash_tool(mode = "bypass")
  # Verify the normal (synchronous) code path is taken: no "Background" in result.
  result <- tool("true")
  expect_false(grepl("Background", .tool_val(result), ignore.case = TRUE))
})

# ---------------------------------------------------------------------------
# glob_tool: ** pattern portability (.glob_with_starstar)
# ---------------------------------------------------------------------------

test_that(".glob_with_starstar: **/*.R finds R files recursively", {
  # Create a temporary directory tree with R files at multiple depths.
  tmpdir <- withr::local_tempdir()
  dir.create(file.path(tmpdir, "sub"), showWarnings = FALSE)
  writeLines("x <- 1", file.path(tmpdir, "top.R"))
  writeLines("y <- 2", file.path(tmpdir, "sub", "nested.R"))
  writeLines("not_r",  file.path(tmpdir, "sub", "file.txt"))

  found <- codeagent:::.glob_with_starstar(tmpdir, "**/*.R")
  basenames <- sort(basename(found))
  expect_true("top.R" %in% basenames)
  expect_true("nested.R" %in% basenames)
  expect_false("file.txt" %in% basenames)
})

test_that(".glob_with_starstar: prefix/**/*.R restricts to subdirectory", {
  tmpdir <- withr::local_tempdir()
  dir.create(file.path(tmpdir, "src", "sub"), recursive = TRUE, showWarnings = FALSE)
  dir.create(file.path(tmpdir, "other"),      showWarnings = FALSE)
  writeLines("1", file.path(tmpdir, "src", "a.R"))
  writeLines("2", file.path(tmpdir, "src", "sub", "b.R"))
  writeLines("3", file.path(tmpdir, "other", "c.R"))

  found <- codeagent:::.glob_with_starstar(tmpdir, "src/**/*.R")
  basenames <- basename(found)
  expect_true("a.R" %in% basenames)
  expect_true("b.R" %in% basenames)
  expect_false("c.R" %in% basenames)  # outside src/
})

test_that("glob_tool: **/*.R pattern returns R files via portable helper", {
  tmpdir <- withr::local_tempdir()
  dir.create(file.path(tmpdir, "deep", "dir"), recursive = TRUE, showWarnings = FALSE)
  writeLines("a <- 1", file.path(tmpdir, "root.R"))
  writeLines("b <- 2", file.path(tmpdir, "deep", "dir", "leaf.R"))

  tool   <- codeagent:::glob_tool()
  result <- tool("**/*.R", path = tmpdir)

  expect_false(identical(.tool_val(result), "No files matched."))
  expect_match(.tool_val(result), "root\\.R")
  expect_match(.tool_val(result), "leaf\\.R")
})

test_that("glob_tool: non-** pattern still works via Sys.glob", {
  tmpdir <- withr::local_tempdir()
  writeLines("x <- 1", file.path(tmpdir, "script.R"))
  writeLines("ignored", file.path(tmpdir, "script.txt"))

  tool   <- codeagent:::glob_tool()
  result <- tool("*.R", path = tmpdir)
  expect_match(.tool_val(result), "script\\.R")
  expect_false(grepl("script\\.txt", .tool_val(result)))
})

test_that("glob_tool rejects parent and absolute patterns", {
  tmpdir <- withr::local_tempdir()
  tool <- codeagent:::glob_tool(cwd = tmpdir)
  expect_match(.tool_val(tool("../*", path = tmpdir)), "within its base")
  expect_match(.tool_val(tool("/tmp/*", path = tmpdir)), "within its base")
})

test_that("glob_tool rejects symlink matches escaping the base", {
  tmpdir <- withr::local_tempdir()
  outside <- withr::local_tempdir()
  writeLines("secret", file.path(outside, "secret.txt"))
  linked <- suppressWarnings(file.symlink(
    file.path(outside, "secret.txt"), file.path(tmpdir, "leak.txt")))
  skip_if_not(isTRUE(linked), "symlink creation unavailable")
  tool <- codeagent:::glob_tool(cwd = tmpdir)
  expect_match(.tool_val(tool("*.txt", path = tmpdir)), "escaped")
})

# ---------------------------------------------------------------------------
# grep_tool: R fallback separator bug (rg absent)
# ---------------------------------------------------------------------------

test_that("grep_tool fallback: -n=TRUE produces filepath:linenum:content", {
  # When rg is absent the R fallback must produce "file:N:content" format.
  tmpdir <- withr::local_tempdir()
  writeLines(c("hello world", "foo bar", "hello again"),
             file.path(tmpdir, "test.R"))

  tool   <- codeagent:::grep_tool()
  result <- tool("hello", path = tmpdir, glob = "*.R", `-n` = TRUE)

  # Each match line must contain at least two colons (path:num:content).
  lines <- strsplit(.tool_val(result), "\n")[[1L]]
  match_lines <- grep("hello", lines, value = TRUE)
  expect_true(length(match_lines) >= 1L)
  # Pattern: <path>:<digit(s)>:<content> — at minimum two colons
  for (ml in match_lines) {
    expect_true(lengths(regmatches(ml, gregexpr(":", ml, fixed = TRUE))) >= 2L,
                info = paste("line missing colon separators:", ml))
  }
})

test_that("grep_tool fallback: -n=FALSE produces filepath:content (colon present)", {
  # Regression for bug where 'else f' (no colon) caused "filepath content"
  # to be concatenated without any separator, e.g. "/tmp/fileXXX.Rhello world".
  tmpdir <- withr::local_tempdir()
  writeLines(c("hello world", "foo bar", "hello again"),
             file.path(tmpdir, "sample.R"))

  tool   <- codeagent:::grep_tool()
  result <- tool("hello", path = tmpdir, glob = "*.R", `-n` = FALSE)

  # Must NOT produce <extension><letter> with no colon in between (old bug).
  # e.g. ".Rhello" would indicate missing separator.
  expect_false(grepl("\\.R[^:\n/]", .tool_val(result)),
               info = paste("missing colon separator in result:", result))

  # Must produce filepath:content format.
  expect_match(.tool_val(result), "\\.R:hello")
})

test_that("grep_tool fallback: files_with_matches mode returns unique paths", {
  tmpdir <- withr::local_tempdir()
  writeLines(c("needle here", "another needle", "no match"),
             file.path(tmpdir, "haystack.R"))

  tool   <- codeagent:::grep_tool()
  result <- tool("needle", path = tmpdir, glob = "*.R",
                 output_mode = "files_with_matches")

  lines <- strsplit(.tool_val(result), "\n")[[1L]]
  # Only one unique file path should appear (deduplication).
  expect_equal(length(lines), 1L)
  expect_match(lines[[1L]], "haystack\\.R")
})

test_that("grep_tool fallback: count mode returns filepath:N", {
  tmpdir <- withr::local_tempdir()
  writeLines(c("needle here", "another needle", "no match"),
             file.path(tmpdir, "haystack.R"))

  tool   <- codeagent:::grep_tool()
  result <- tool("needle", path = tmpdir, glob = "*.R",
                 output_mode = "count")

  expect_match(.tool_val(result), "haystack\\.R:2")
})


test_that("grep_tool rg branch applies offset and head_limit by line", {
  skip_on_os("windows")
  tmpdir <- withr::local_tempdir()
  bindir <- file.path(tmpdir, "bin")
  dir.create(bindir)
  shim <- file.path(bindir, "rg")
  writeLines(c(
    "#!/bin/sh",
    "printf '%s\\n' 'matches.txt:1:hit one' 'matches.txt:2:hit two' 'matches.txt:3:hit three'"
  ), shim)
  Sys.chmod(shim, "0755")
  withr::local_path(bindir, action = "prefix")
  tool <- codeagent:::grep_tool(cwd = tmpdir)
  result <- tool("hit", path = tmpdir, offset = 1L, head_limit = 1L)
  value <- .tool_val(result)
  expect_false(grepl("hit one", value, fixed = TRUE))
  expect_match(value, "hit two", fixed = TRUE)
  expect_false(grepl("hit three", value, fixed = TRUE))
})

# ---------------------------------------------------------------------------
# Grep / Glob without ripgrep: pruned walk + parallel system grep
# ---------------------------------------------------------------------------

.make_search_tree <- function() {
  tmpdir <- withr::local_tempdir(.local_envir = parent.frame())
  for (d in c("R", "renv/lib", "data", ".hidden", "deep/a/b"))
    dir.create(file.path(tmpdir, d), recursive = TRUE, showWarnings = FALSE)
  writeLines(c("x <- 1", "needle <- TRUE"), file.path(tmpdir, "R", "keep.R"))
  writeLines("needle in renv", file.path(tmpdir, "renv", "lib", "skip.R"))
  writeLines("needle in data", file.path(tmpdir, "data", "big.R"))
  writeLines("needle hidden",  file.path(tmpdir, ".hidden", "h.R"))
  writeLines("needle deep",    file.path(tmpdir, "deep", "a", "b", "d.R"))
  writeLines("no match",       file.path(tmpdir, "R", "other.R"))
  tmpdir
}

for (backend in c("grep", "r")) {
  test_that(paste("grep_tool", backend, "backend skips excluded and hidden dirs"), {
    if (backend == "grep") skip_if(!nzchar(Sys.which("grep")) || !nzchar(Sys.which("find")))
    withr::local_options(codeagent.grep_backend = backend)
    tmpdir <- .make_search_tree()
    tool <- codeagent:::grep_tool(cwd = tmpdir)
    value <- .tool_val(tool("needle", path = tmpdir, glob = "*.R"))
    expect_match(value, "keep.R:2:needle", fixed = TRUE)
    expect_match(value, "d.R:1:needle deep", fixed = TRUE)
    expect_match(value, "big.R", fixed = TRUE)
    expect_false(grepl("skip.R", value, fixed = TRUE))
    expect_false(grepl("h.R", value, fixed = TRUE))

    withr::local_options(codeagent.search_exclusions = c("DEFAULT", "data"))
    value <- .tool_val(tool("needle", path = tmpdir))
    expect_false(grepl("big.R", value, fixed = TRUE))
    expect_false(grepl("skip.R", value, fixed = TRUE))
    expect_match(value, "keep.R", fixed = TRUE)
  })
}

test_that("grep_tool grep backend: count drops zero files, single file base works", {
  skip_if(!nzchar(Sys.which("grep")) || !nzchar(Sys.which("find")))
  withr::local_options(codeagent.grep_backend = "grep")
  tmpdir <- .make_search_tree()
  tool <- codeagent:::grep_tool(cwd = tmpdir)
  value <- .tool_val(tool("needle", path = file.path(tmpdir, "R"), output_mode = "count"))
  expect_match(value, "keep.R:1", fixed = TRUE)
  expect_false(grepl("other.R", value, fixed = TRUE))
  value <- .tool_val(tool("needle", path = file.path(tmpdir, "R", "keep.R")))
  expect_match(value, "keep.R:2:needle", fixed = TRUE)
  value <- .tool_val(tool("needle", path = tmpdir, output_mode = "files_with_matches"))
  expect_equal(length(strsplit(value, "\n")[[1L]]), 3L)
})

test_that("grep_tool grep backend reports a bad regex instead of no matches", {
  skip_if(!nzchar(Sys.which("grep")) || !nzchar(Sys.which("find")))
  withr::local_options(codeagent.grep_backend = "grep")
  tmpdir <- .make_search_tree()
  tool <- codeagent:::grep_tool(cwd = tmpdir)
  expect_match(.tool_val(tool("needle(", path = tmpdir)), "^\\[Error\\] grep")
})

test_that(".glob_with_starstar skips excluded and hidden dirs", {
  tmpdir <- .make_search_tree()
  found <- basename(codeagent:::.glob_with_starstar(tmpdir, "**/*.R"))
  expect_true(all(c("keep.R", "d.R", "big.R") %in% found))
  expect_false(any(c("skip.R", "h.R") %in% found))
})
