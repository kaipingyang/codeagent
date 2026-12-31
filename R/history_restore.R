#' Put upgraded history conversations back as schema 1
#'
#' @description shinychat 0.5.1.9000 rewrites a schema-1 conversation as
#'   schema 2 the first time it is opened or saved (its `turns.jsonl` and
#'   `ui.jsonl` are deleted), and an older shinychat (0.5.0.9000) cannot read
#'   schema 2. Under [codeagent_server()] the files of each conversation are
#'   copied to `<conversation>/v1_backup/` before that rewrite. This puts them
#'   back, for a rollback to the older shinychat: the conversation is again the
#'   schema-1 conversation it was when it was upgraded.
#'
#'   What is lost: replies added after the upgrade (they exist only in the
#'   schema-2 record, which is kept beside it as `schema2_record.json`), title
#'   changes since, and conversations created after the upgrade (schema 2 from
#'   the start, without a backup; they are listed in `not_restored`). The
#'   model context of those replies is still in codeagent's session log.
#'
#' @param dir A [shinychat::FileConversationStore] directory (the `dir` it was
#'   created with), or any directory below it; searched recursively.
#' @param dry_run `TRUE`: change nothing, only report what would be done.
#' @return Invisibly, a list: `restored` (conversation directories put back),
#'   `not_restored` (schema-2 conversations without a backup), `skipped`
#'   (schema-1 conversations, nothing to do).
#' @examples
#' \dontrun{
#' # before downgrading shinychat; stop the app first
#' codeagent_history_restore_v1("/path/to/history/shinychat", dry_run = TRUE)
#' codeagent_history_restore_v1("/path/to/history/shinychat")
#' }
#' @export
codeagent_history_restore_v1 <- function(dir, dry_run = FALSE) {
  stopifnot(is.character(dir), length(dir) == 1L, dir.exists(dir), is.logical(dry_run))
  recs <- list.files(dir, pattern = "^record\\.json$", recursive = TRUE, full.names = TRUE)
  recs <- recs[!grepl(paste0("/", .HISTORY_V1_BACKUP, "/"), recs, fixed = TRUE)]
  out <- list(restored = character(0), not_restored = character(0), skipped = character(0))
  for (rec in recs) {
    cdir <- dirname(rec)
    bak <- file.path(cdir, .HISTORY_V1_BACKUP)
    v <- .history_file_schema(rec)
    if (identical(v, 1L)) { out$skipped <- c(out$skipped, cdir); next }
    if (!dir.exists(bak) || !file.exists(file.path(bak, "record.json")) ||
        !identical(.history_file_schema(file.path(bak, "record.json")), 1L)) {
      out$not_restored <- c(out$not_restored, cdir); next
    }
    if (isTRUE(dry_run)) { out$restored <- c(out$restored, cdir); next }
    # Keep the schema-2 record, then copy the backup back (record.json last,
    # through a temporary file, so a failure leaves the schema-2 record).
    kept <- file.path(cdir, "schema2_record.json")
    if (!file.copy(rec, kept, overwrite = TRUE, copy.date = TRUE))
      stop(sprintf("Could not keep the schema-2 record of %s.", cdir), call. = FALSE)
    for (f in setdiff(.HISTORY_V1_FILES, "record.json")) {
      src <- file.path(bak, f)
      if (file.exists(src) && !file.copy(src, file.path(cdir, f), overwrite = TRUE, copy.date = TRUE))
        stop(sprintf("Could not restore %s of %s.", f, cdir), call. = FALSE)
    }
    tmp <- file.path(cdir, ".record.json.v1.tmp")
    if (!file.copy(file.path(bak, "record.json"), tmp, overwrite = TRUE, copy.date = TRUE) ||
        !file.rename(tmp, rec)) {
      unlink(tmp)
      stop(sprintf("Could not restore record.json of %s.", cdir), call. = FALSE)
    }
    # a later upgrade backs up this state again
    unlink(bak, recursive = TRUE)
    .history_schema2_forget(cdir)
    out$restored <- c(out$restored, cdir)
  }
  message(sprintf("%s %d conversation(s); %d schema-2 without a backup; %d already schema 1.",
                  if (isTRUE(dry_run)) "Would restore" else "Restored",
                  length(out$restored), length(out$not_restored), length(out$skipped)))
  invisible(out)
}
