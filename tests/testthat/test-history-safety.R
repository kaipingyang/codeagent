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

ask_settings <- function(policy = "ask") {
  sh <- DataShield$new(strategies = list(shield_egress(max_rows = 0L), shield_regex(),
                                         shield_prompt(policy)))
  sh$register_data(data.frame(USUBJID = sprintf("BGB-001-%04d", 1:50),
                              AGE = 30 + (1:50 %% 40), stringsAsFactors = FALSE), name = "adsl")
  list(data_shield_engine = sh, shiny_ask_question_fn = function(...) NULL)
}

record_text <- function(inner, part, id)
  paste(readLines(file.path(.history_conversation_dir(inner, part, id), "record.json")), collapse = "\n")

test_that("a pasted table is stored only once the user chose to send it", {
  table <- paste("Mono\t18\t50.0\nCombo\t20\t52.6\nTotal\t38\t51.3",
                 "Male\t9 (50.0)\t12 (60.0)\nFemale\t9 (50.0)\t8 (40.0)", sep = "\n")
  expect_false(is.null(.input_gate_table(table)))                  # the gate asks for it
  dir <- withr::local_tempdir()
  inner <- shinychat::FileConversationStore$new(dir = dir)
  part <- sc("conversation_partition")("chat", "u1")
  chat <- new.env()
  store <- .HistoryRepairStore$new(inner, scrub = .history_scrubber(ask_settings(), chat))

  # admitted, question card open (or the user chose "Don't send"): not stored
  store$put(part, v2_record("c_tab", table, title = "a table"))
  raw <- record_text(inner, part, "c_tab")
  expect_false(grepl("Mono", raw, fixed = TRUE))
  expect_true(grepl("was not sent to the model", raw, fixed = TRUE))
  # "Send it to the model": the next write keeps the message as sent
  .history_mark_sent(chat, list(table))
  store$put(part, v2_record("c_tab", table, title = "a table"))
  got <- inner$get(part, "c_tab")
  expect_identical(got$nodes$n_0001$input$segments[[1]]$content, table)

  # another session's confirmation does not count for this one
  store2 <- .HistoryRepairStore$new(inner, scrub = .history_scrubber(ask_settings(), new.env()))
  store2$put(part, v2_record("c_tab2", table, title = "t"))
  expect_false(grepl("Mono", record_text(inner, part, "c_tab2"), fixed = TRUE))

  # without a question card (no Shiny session) the gate sends it on: stored
  st <- ask_settings(); st$shiny_ask_question_fn <- NULL
  store3 <- .HistoryRepairStore$new(inner, scrub = .history_scrubber(st, new.env()))
  store3$put(part, v2_record("c_tab3", table, title = "t"))
  expect_identical(inner$get(part, "c_tab3")$nodes$n_0001$input$segments[[1]]$content, table)
})

test_that("under shield_prompt('block') a message with a protected value is not stored", {
  dir <- withr::local_tempdir()
  inner <- shinychat::FileConversationStore$new(dir = dir)
  part <- sc("conversation_partition")("chat", "u1")
  store <- .HistoryRepairStore$new(inner, scrub = .history_scrubber(ask_settings("block"), new.env()))
  store$put(part, v2_record("c_b", "email me at foo@bar.com thanks"))
  raw <- record_text(inner, part, "c_b")
  expect_false(grepl("email me at", raw, fixed = TRUE))
  expect_true(grepl("blocked by the Data Shield", raw, fixed = TRUE))
})

# A recorded model turn holding what serializeJSON() cannot read back: a weak
# reference, an external pointer and a call that names one (a tool error's
# stack trace), plus an environment.
bad_turn <- function() {
  e <- new.env()
  req <- ellmer::ContentToolRequest(id = "t1", name = "RunR", arguments = list(code = "1"))
  rec <- ellmer::contents_record(ellmer::UserTurn(list(
    ellmer::ContentToolResult(value = "done", request = req))))
  rec$props$contents[[1]]$props$extra <- list(
    weak = rlang::new_weakref(e), ptr = new("externalptr"), env = e,
    call = substitute(evalq(envir = rlang::wref_key(w)), list(w = rlang::new_weakref(e))))
  rec
}

v2_with_turns <- function(id, turns) {
  r <- v2_record(id)
  r$nodes$n_0001$state <- list(`shinychat:turns` = list(kind = "shinychat:turns", version = 1L,
                                                        mode = "snapshot", data = turns))
  r
}

test_that("a recorded turn that would not read back is repaired before it is written", {
  rec <- bad_turn()
  json <- suppressWarnings(as.character(jsonlite::serializeJSON(rec, digits = 17)))
  expect_false(.history_json_roundtrips(json))                     # as shinychat would write it
  dir <- withr::local_tempdir()
  inner <- shinychat::FileConversationStore$new(dir = dir)
  part <- sc("conversation_partition")("chat", "u1")
  store <- .HistoryRepairStore$new(inner)

  # schema 2: the turn as shinychat encodes it (text)
  store$put(part, v2_with_turns("c_t2", list(json)))
  got <- expect_no_warning(inner$get(part, "c_t2"))
  data <- got$nodes$n_0001$state[["shinychat:turns"]]$data
  expect_length(data, 1L)
  turn <- ellmer::contents_replay(jsonlite::unserializeJSON(data[[1]]))
  expect_identical(turn@contents[[1]]@value, "done")                 # the turn is kept

  # schema 1: the turn as a list, one line per turn in turns.jsonl
  v1 <- list(schema_version = 1L, id = "c_t1", title = "t", title_source = NULL,
             response_count = 1L, created_at = "2026-12-01T00:00:00Z",
             updated_at = "2026-12-01T00:00:00Z", client_info = list(provider = "x", model = "y"),
             current_leaf = "n_0001",
             nodes = list(n_0001 = list(parent = NULL, children = list(), turns = list(rec),
                                        selected_child = NULL)),
             values = list(), bookmark_state_id = NULL)
  suppressWarnings(store$put(part, v1))
  got1 <- expect_no_warning(inner$get(part, "c_t1"))
  expect_length(got1$nodes$n_0001$turns, 1L)
})

test_that("a conversation whose turns read back is written exactly as before", {
  good <- as.character(jsonlite::serializeJSON(ellmer::contents_record(
    ellmer::UserTurn(list(ellmer::ContentText("Generate t_dm")))), digits = 17))
  d1 <- withr::local_tempdir(); d2 <- withr::local_tempdir()
  part <- sc("conversation_partition")("chat", "u1")
  plain <- shinychat::FileConversationStore$new(dir = d1)
  wrapped <- .HistoryRepairStore$new(shinychat::FileConversationStore$new(dir = d2))
  plain$put(part, v2_with_turns("c_ok", list(good)))
  wrapped$put(part, v2_with_turns("c_ok", list(good)))
  f1 <- file.path(.history_conversation_dir(plain, part, "c_ok"), "record.json")
  f2 <- file.path(.history_conversation_dir(wrapped$inner, part, "c_ok"), "record.json")
  expect_identical(unname(tools::md5sum(f1)), unname(tools::md5sum(f2)))
})

test_that("a schema-1 conversation with an unreadable turn line is read from a repaired copy", {
  dir <- withr::local_tempdir()
  inner <- shinychat::FileConversationStore$new(dir = dir)
  part <- sc("conversation_partition")("chat", "u1")
  v1 <- list(schema_version = 1L, id = "c_old", title = "t", title_source = NULL,
             response_count = 1L, created_at = "2026-12-01T00:00:00Z",
             updated_at = "2026-12-01T00:00:00Z", client_info = list(provider = "x", model = "y"),
             current_leaf = "n_0001",
             nodes = list(n_0001 = list(parent = NULL, children = list(), turns = list(bad_turn()),
                                        selected_child = NULL)),
             values = list(), bookmark_state_id = NULL)
  suppressWarnings(inner$put(part, v1))           # written as shinychat 0.5.0.9000 wrote it
  cdir <- .history_conversation_dir(inner, part, "c_old")
  expect_warning(inner$get(part, "c_old"), "malformed JSONL line")  # shinychat alone loses it
  before <- tools::md5sum(list.files(cdir, full.names = TRUE))
  store <- .HistoryRepairStore$new(inner)
  expect_warning(got <- store$get(part, "c_old"), "repaired on reading")
  expect_length(got$nodes$n_0001$turns, 1L)
  expect_identical(tools::md5sum(list.files(cdir, full.names = TRUE)), before)   # files unchanged
})

test_that("a plain turn skips the round trip; anything else takes it", {
  expect_true(.history_plain(list(a = 1, b = list("x", NULL, c(TRUE, NA)), structure(1:3, foo = "y"))))
  expect_false(.history_plain(list(quote(f(x)))))
  expect_false(.history_plain(list(new.env())))
  expect_false(.history_plain(list(as.name("a"))))
  expect_false(.history_plain(structure(list(), cls = function(x) x)))
  plain <- as.character(jsonlite::serializeJSON(list(a = 1, b = "x"), digits = 17))
  call <- as.character(jsonlite::serializeJSON(list(a = quote(f(x))), digits = 17))
  expect_true(.history_json_plain(plain))
  expect_false(.history_json_plain(call))
  # a string that only looks like a type is escaped in the JSON
  tricky <- as.character(jsonlite::serializeJSON(list('"type":"language"'), digits = 17))
  expect_true(.history_json_plain(tricky))
})
