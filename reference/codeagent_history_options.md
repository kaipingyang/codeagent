# shinychat history stored with codeagent's project data

A
[`shinychat::history_options()`](https://posit-dev.github.io/shinychat/r/reference/history_options.html)
for personal use: conversations (with their Edit / Retry branches) are
kept in a
[shinychat::FileConversationStore](https://posit-dev.github.io/shinychat/r/reference/FileConversationStore.html)
under codeagent's project directory
(`<codeagent home>/projects/<project>/ history/`), one partition per
user. Opening a conversation continues the model from the context the
history recorded; codeagent's session log
([`save_session()`](https://kaipingyang.github.io/codeagent/reference/save_session.md))
is still written for each conversation. Like the session log, the store
holds the model's context (raw replies, thinking, injected
`<system-reminder>` context, the system prompt). Typed messages and
titles are stored as the Data Shield input gate let them through: a
message it blocked (subject identifiers) is stored as a placeholder,
other protected values as the redacted text the model got. A schema-1
conversation keeps its files in `v1_backup/` before shinychat upgrades
it (see
[`codeagent_history_restore_v1()`](https://kaipingyang.github.io/codeagent/reference/codeagent_history_restore_v1.md)).

## Usage

``` r
codeagent_history_options(
  cwd = getwd(),
  user = NULL,
  max_store_mb = NULL,
  stale_after = NULL,
  ...
)
```

## Arguments

- cwd:

  Project directory; selects the store directory.

- user:

  Partition key. A string, or `function(session)` returning one. The
  default uses the authenticated `session$user`, else the account name
  running the app.

- max_store_mb:

  Size limit per user and project. `NULL` (default): no limit. A number
  lets shinychat delete that user's oldest conversations once the limit
  is exceeded.

- stale_after:

  Seconds after which a conversation whose last reply is still
  unfinished (its R process died mid-reply) opens with that reply as
  failed ("The reply was interrupted.", Retry) instead of read-only.
  `NULL` (default): `getOption("codeagent.history_stale_after", 600)`,
  which also applies to a
  [`shinychat::history_options()`](https://posit-dev.github.io/shinychat/r/reference/history_options.html)
  given to
  [`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md).
  A reply unfinished for less than this may still be running in another
  process and stays read-only (New chat).

- ...:

  Further arguments to
  [`shinychat::history_options()`](https://posit-dev.github.io/shinychat/r/reference/history_options.html)
  (e.g. `restore_mode`, `title`). `title` defaults to `NULL` here: the
  first user message, no extra model call.

## Value

A shinychat history configuration.

## Details

`codeagent_app(ui_layout = "dsh")` uses it. A deployed host app passes
its own
[`shinychat::history_options()`](https://posit-dev.github.io/shinychat/r/reference/history_options.html)
to `codeagent_server(history = )`.
