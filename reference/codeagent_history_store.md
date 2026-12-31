# Protect a host's own shinychat conversation store

For hosts that call
[`shinychat::chat_server()`](https://posit-dev.github.io/shinychat/r/reference/chat_app.html)
themselves (not
[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md)),
this wraps their conversation store with the protections
`codeagent_server(history =)` applies:

- a schema-1 conversation keeps its `record.json`, `turns.jsonl` and
  `ui.jsonl` in `v1_backup/` (checked by md5) before shinychat rewrites
  it as schema 2, so
  [`codeagent_history_restore_v1()`](https://kaipingyang.github.io/codeagent/reference/codeagent_history_restore_v1.md)
  can put it back;

- objects that cannot be read back (environments, external pointers in a
  tool error's call stack) are taken out before a turn is written;

- a schema-1 conversation with an unreadable turn line is read from a
  repaired copy, so its turns are kept (its own files are only read);

- with `data_shield`, what the user typed is stored as the Data Shield
  input gate lets it through: a message with subject identifiers is
  stored as a placeholder, other protected values as replaced text.

## Usage

``` r
codeagent_history_store(store, data_shield = NULL, stale_after = NULL)
```

## Arguments

- store:

  A
  [shinychat::ConversationStore](https://posit-dev.github.io/shinychat/r/reference/ConversationStore.html)
  (e.g. `shinychat::FileConversationStore$new(dir)`), or a directory
  path for one.

- data_shield:

  Optional
  [DataShield](https://kaipingyang.github.io/codeagent/reference/DataShield.md)
  whose rules filter stored user messages. `NULL`: messages are stored
  as typed.

- stale_after:

  Seconds after which a reply still marked running is shown as
  interrupted. Default:
  `getOption("codeagent.history_stale_after", 600)`.

## Value

A store to pass to `shinychat::history_options(store =)`.

## Examples

``` r
if (FALSE) { # \dontrun{
store <- codeagent_history_store(
  shinychat::FileConversationStore$new("history"))
shinychat::chat_server("chat", client,
  history = shinychat::history_options(store = store))
} # }
```
