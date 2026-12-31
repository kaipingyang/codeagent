# codeagent_history_store(): the protections of codeagent_server(history =) for a
# host that calls shinychat::chat_server() itself with its own store.
sc <- function(name) utils::getFromNamespace(name, "shinychat")

v1_rec <- function(id) {
  list(schema_version = 1L, id = id, title = "Generate t_dm", title_source = NULL,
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
       values = list(), bookmark_state_id = NULL)
}
v2_rec <- function(id, text = "Generate t_dm") {
  list(schema_version = 2L, id = id, title = text, response_count = 1L,
       created_at = "2026-12-01T00:00:00Z", updated_at = "2026-12-02T00:00:00Z",
       nodes = list(
         n_0000 = list(children = list("n_0001"), status = "complete", checkpoint = "valid"),
         n_0001 = list(parent_id = "n_0000", children = list(), status = "complete",
                       input = list(version = 1L, role = "user",
                                    segments = list(list(content = text, content_type = "markdown"))),
                       checkpoint = "valid")),
       next_node_seq = 2L, active_leaf = "n_0001")
}

test_that("codeagent_history_store() wraps a store or a directory, and validates", {
  dir <- withr::local_tempdir()
  st <- codeagent_history_store(dir)
  expect_s3_class(st, "ConversationStore")
  expect_s3_class(st$inner, "FileConversationStore")
  expect_identical(codeagent_history_store(st)$inner, st$inner)       # no double wrap
  expect_error(codeagent_history_store(42), "ConversationStore")
  expect_error(codeagent_history_store(dir, data_shield = "x"), "DataShield")
  # accepted by shinychat::history_options()
  expect_s3_class(shinychat::history_options(store = st), "chat_history_config")
})

test_that("a host store backs up a schema-1 conversation before the rewrite; restore puts it back", {
  dir <- withr::local_tempdir()
  inner <- shinychat::FileConversationStore$new(dir = dir)
  part <- sc("conversation_partition")("chat", "u1")
  suppressWarnings(inner$put(part, v1_rec("c_h1")))
  cdir <- .history_conversation_dir(inner, part, "c_h1")
  before <- tools::md5sum(file.path(cdir, .HISTORY_V1_FILES))
  st <- codeagent_history_store(inner)
  st$put(part, v2_rec("c_h1"))                                        # what chat_server writes on open
  expect_identical(.history_file_schema(file.path(cdir, "record.json")), 2L)
  expect_identical(unname(tools::md5sum(file.path(cdir, .HISTORY_V1_BACKUP, .HISTORY_V1_FILES))),
                   unname(before))
  res <- suppressMessages(codeagent_history_restore_v1(dir))
  expect_identical(res$restored, cdir)
  expect_identical(unname(tools::md5sum(file.path(cdir, .HISTORY_V1_FILES))), unname(before))
})

test_that("a schema-2 conversation is remembered; one rewritten as schema 1 is backed up", {
  dir <- withr::local_tempdir()
  inner <- shinychat::FileConversationStore$new(dir = dir)
  part <- sc("conversation_partition")("chat", "u1")
  st <- codeagent_history_store(inner)
  st$put(part, v2_rec("c_h2"))                    # schema 2 from the start
  cdir <- .history_conversation_dir(inner, part, "c_h2")
  st$put(part, v2_rec("c_h2"))                    # read once: schema 2
  expect_true(isTRUE(.history_schema2_dirs[[.history_schema2_key(cdir)]]))
  # an older shinychat (another process) writes it as schema 1 again
  unlink(cdir, recursive = TRUE)
  suppressWarnings(inner$put(part, v1_rec("c_h2")))
  before <- tools::md5sum(file.path(cdir, .HISTORY_V1_FILES))
  st$put(part, v2_rec("c_h2"))
  expect_identical(unname(tools::md5sum(file.path(cdir, .HISTORY_V1_BACKUP, .HISTORY_V1_FILES))),
                   unname(before))
  # codeagent_history_restore_v1() forgets the directory
  st$put(part, v2_rec("c_h2"))
  suppressMessages(codeagent_history_restore_v1(dir))
  expect_null(.history_schema2_dirs[[.history_schema2_key(cdir)]])
})

test_that("a host store with a Data Shield stores a blocked message as a placeholder; without one, as typed", {
  sh <- DataShield$new(strategies = list(shield_egress(max_rows = 0L), shield_regex()))
  sh$register_data(data.frame(USUBJID = sprintf("BGB-001-%04d", 1:50),
                              AGE = 30 + (1:50 %% 40), stringsAsFactors = FALSE), name = "adsl")
  part <- sc("conversation_partition")("chat", "u1")
  d1 <- withr::local_tempdir()
  st <- codeagent_history_store(d1, data_shield = sh)
  st$put(part, v2_rec("c_s", "show subject BGB-001-0007"))
  raw <- paste(readLines(file.path(.history_conversation_dir(st$inner, part, "c_s"), "record.json")),
               collapse = "\n")
  expect_false(grepl("BGB-001-0007", raw, fixed = TRUE))
  expect_true(grepl("blocked by the Data Shield", raw, fixed = TRUE))
  d2 <- withr::local_tempdir()
  st2 <- codeagent_history_store(d2)
  st2$put(part, v2_rec("c_p", "show subject BGB-001-0007"))
  expect_identical(st2$inner$get(part, "c_p")$title, "show subject BGB-001-0007")
})

test_that("codeagent_server's history unwraps a host-wrapped store once", {
  st <- codeagent_history_store(withr::local_tempdir())
  opts <- codeagent_history_options(cwd = withr::local_tempdir(), user = "u")
  expect_true(inherits(opts$store, ".HistoryRepairStore"))
  expect_true(inherits(opts$store$inner, "FileConversationStore"))
})
