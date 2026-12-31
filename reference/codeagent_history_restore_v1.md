# Put upgraded history conversations back as schema 1

shinychat 0.5.1.9000 rewrites a schema-1 conversation as schema 2 the
first time it is opened or saved (its `turns.jsonl` and `ui.jsonl` are
deleted), and an older shinychat (0.5.0.9000) cannot read schema 2.
Under
[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md)
the files of each conversation are copied to `<conversation>/v1_backup/`
before that rewrite. This puts them back, for a rollback to the older
shinychat: the conversation is again the schema-1 conversation it was
when it was upgraded.

What is lost: replies added after the upgrade (they exist only in the
schema-2 record, which is kept beside it as `schema2_record.json`),
title changes since, and conversations created after the upgrade (schema
2 from the start, without a backup; they are listed in `not_restored`).
The model context of those replies is still in codeagent's session log.

## Usage

``` r
codeagent_history_restore_v1(dir, dry_run = FALSE)
```

## Arguments

- dir:

  A
  [shinychat::FileConversationStore](https://posit-dev.github.io/shinychat/r/reference/FileConversationStore.html)
  directory (the `dir` it was created with), or any directory below it;
  searched recursively.

- dry_run:

  `TRUE`: change nothing, only report what would be done.

## Value

Invisibly, a list: `restored` (conversation directories put back),
`not_restored` (schema-2 conversations without a backup), `skipped`
(schema-1 conversations, nothing to do).

## Examples

``` r
if (FALSE) { # \dontrun{
# before downgrading shinychat; stop the app first
codeagent_history_restore_v1("/path/to/history/shinychat", dry_run = TRUE)
codeagent_history_restore_v1("/path/to/history/shinychat")
} # }
```
