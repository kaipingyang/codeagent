# The history store under codeagent_server(): a schema-1 conversation keeps a
# v1 backup before shinychat rewrites it as schema 2, codeagent_history_restore_v1()
# puts it back, unreadable turns lines are named, and typed messages are stored
# as the Data Shield input gate let them through.

skip_if_not(utils::packageVersion("shinychat") >= "0.5.1.9000", "needs shinychat schema 2")

sc <- function(name) utils::getFromNamespace(name, "shinychat")

v1_conversation <- function(store, part, id = "c_test1") {
  rec <- list(schema_version = 1L, id = id, title = "Generate t_dm", title_source = NULL,
              response_count = 1L, created_at = "2026-12-01T00:00:00Z",
              updated_at = "2026-12-01T00:00:00Z", client_info = list(provider = "x", model = "y"),
              current_leaf = "n_0002",
              nodes = list(
                n_0001 = list(parent = NULL, children = list("n_0002"),
                              turns = list(list(role = "user", text = "Generate t_dm")),
                              selected_child = "n_0002"),
                n_0002 = list(parent = "n_0001", children = list(),
                              turns = list(list(role = "assistant", text = "done")),
                              ui = list(list(role = "assistant", content = "done")),
                              selected_child = NULL)),
              values = list(codeagent_session_id = "s1"), bookmark_state_id = NULL)
  store$put(part, rec)
  id
}

v2_record <- function(id, text = "Generate t_dm", title = text) {
  list(schema_version = 2L, id = id, title = title, response_count = 1L,
       created_at = "2026-12-01T00:00:00Z", updated_at = "2026-12-02T00:00:00Z",
       nodes = list(
         n_0000 = list(children = list("n_0001"), status = "complete", checkpoint = "valid"),
         n_0001 = list(parent_id = "n_0000", children = list(), status = "complete",
                       input = list(version = 1L, role = "user",
                                    segments = list(list(content = text, content_type = "markdown"))),
                       checkpoint = "valid")),
       next_node_seq = 2L, active_leaf = "n_0001")
}

test_that("a schema-1 conversation is backed up before the schema-2 rewrite, and restored", {
  dir <- withr::local_tempdir()
  inner <- shinychat::FileConversationStore$new(dir = dir)
  part <- sc("conversation_partition")("chat", "u1")
  id <- v1_conversation(inner, part)
  cdir <- .history_conversation_dir(inner, part, id)
  expect_true(dir.exists(cdir))
  # an unreadable line, as in a real conversation (an environment pointer)
  cat('{"seq":9,"data":"<environment>"}\n', file = file.path(cdir, "turns.jsonl"), append = TRUE)
  before <- tools::md5sum(file.path(cdir, .HISTORY_V1_FILES))

  store <- .HistoryRepairStore$new(inner)
  expect_warning(store$get(part, id), "unreadable line\\(s\\) left out \\(turns.jsonl:3\\)")
  store$put(part, v2_record(id))
  expect_identical(.history_file_schema(file.path(cdir, "record.json")), 2L)
  expect_false(file.exists(file.path(cdir, "turns.jsonl")))        # shinychat deleted it
  bak <- file.path(cdir, .HISTORY_V1_BACKUP)
  expect_identical(unname(tools::md5sum(file.path(bak, .HISTORY_V1_FILES))), unname(before))
  # a second write keeps the first backup
  store$put(part, v2_record(id, title = "renamed"))
  expect_identical(unname(tools::md5sum(file.path(bak, .HISTORY_V1_FILES))), unname(before))
  expect_length(store$list(part), 1L)                              # the backup is not a conversation

  dry <- suppressMessages(codeagent_history_restore_v1(dir, dry_run = TRUE))
  expect_identical(dry$restored, cdir)
  expect_identical(.history_file_schema(file.path(cdir, "record.json")), 2L)
  res <- suppressMessages(codeagent_history_restore_v1(dir))
  expect_identical(res$restored, cdir)
  expect_identical(unname(tools::md5sum(file.path(cdir, .HISTORY_V1_FILES))), unname(before))
  expect_identical(.history_file_schema(file.path(cdir, "schema2_record.json")), 2L)
  expect_false(dir.exists(bak))
  # readable again as schema 1 (what shinychat 0.5.0.9000 reads)
  got <- suppressWarnings(inner$get(part, id))
  expect_identical(got$schema_version, 1L)
  expect_length(got$nodes, 2L)
  # and a later upgrade backs it up again
  store$put(part, v2_record(id))
  expect_true(dir.exists(bak))
})

test_that("a conversation created as schema 2 has nothing to restore", {
  dir <- withr::local_tempdir()
  inner <- shinychat::FileConversationStore$new(dir = dir)
  part <- sc("conversation_partition")("chat", "u1")
  store <- .HistoryRepairStore$new(inner)
  store$put(part, v2_record("c_new"))
  cdir <- .history_conversation_dir(inner, part, "c_new")
  expect_false(dir.exists(file.path(cdir, .HISTORY_V1_BACKUP)))
  res <- suppressMessages(codeagent_history_restore_v1(dir))
  expect_identical(res$not_restored, cdir)
  expect_identical(res$restored, character(0))
})

test_that("a failed backup stops the rewrite and the conversation stays schema 1", {
  dir <- withr::local_tempdir()
  inner <- shinychat::FileConversationStore$new(dir = dir)
  part <- sc("conversation_partition")("chat", "u1")
  id <- v1_conversation(inner, part)
  cdir <- .history_conversation_dir(inner, part, id)
  before <- tools::md5sum(file.path(cdir, .HISTORY_V1_FILES))
  store <- .HistoryRepairStore$new(inner)
  testthat::local_mocked_bindings(file.copy = function(...) FALSE, .package = "base")
  expect_error(store$put(part, v2_record(id)), "Could not back up conversation")
  expect_identical(unname(tools::md5sum(file.path(cdir, .HISTORY_V1_FILES))), unname(before))
  expect_false(dir.exists(file.path(cdir, .HISTORY_V1_BACKUP)))
})

shield_settings <- function() {
  sh <- DataShield$new(strategies = list(shield_egress(max_rows = 0L), shield_regex()))
  sh$register_data(data.frame(USUBJID = sprintf("BGB-001-%04d", 1:50),
                              AGE = 30 + (1:50 %% 40), stringsAsFactors = FALSE), name = "adsl")
  list(data_shield_engine = sh)
}

test_that("the store keeps a blocked message as a placeholder and a redacted one redacted", {
  dir <- withr::local_tempdir()
  inner <- shinychat::FileConversationStore$new(dir = dir)
  part <- sc("conversation_partition")("chat", "u1")
  store <- .HistoryRepairStore$new(inner, scrub = .history_scrubber(shield_settings(), NULL))

  store$put(part, v2_record("c_blk", "show me subject BGB-001-0007 please"))
  raw <- paste(readLines(file.path(.history_conversation_dir(inner, part, "c_blk"), "record.json")),
               collapse = "\n")
  expect_false(grepl("BGB-001-0007", raw, fixed = TRUE))          # neither message nor title
  expect_true(grepl("blocked by the Data Shield", raw, fixed = TRUE))

  store$put(part, v2_record("c_red", "email me at foo@bar.com thanks"))
  raw <- paste(readLines(file.path(.history_conversation_dir(inner, part, "c_red"), "record.json")),
               collapse = "\n")
  expect_false(grepl("foo@bar.com", raw, fixed = TRUE))
  expect_true(grepl("email me at", raw, fixed = TRUE))

  store$put(part, v2_record("c_ok", "Generate t_dm"))
  got <- inner$get(part, "c_ok")
  expect_identical(got$title, "Generate t_dm")                     # untouched
  expect_identical(got$nodes$n_0001$input$segments[[1]]$content, "Generate t_dm")
})

test_that("without a shield the store keeps messages as typed", {
  dir <- withr::local_tempdir()
  inner <- shinychat::FileConversationStore$new(dir = dir)
  part <- sc("conversation_partition")("chat", "u1")
  store <- .HistoryRepairStore$new(inner, scrub = .history_scrubber(list(), NULL))
  store$put(part, v2_record("c1", "subject BGB-001-0007"))
  expect_identical(inner$get(part, "c1")$title, "subject BGB-001-0007")
})
