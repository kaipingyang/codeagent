# shinychat conversation history for codeagent's own chat loop

`codeagent_server(history = shinychat::history_options(...))` and
`codeagent_app(ui_layout = "dsh")`: shinychat's exchange-tree history
(list, switch, new, rename, delete, Edit and Retry branches, restore on
reload) on top of codeagent's engine.

Since shinychat 0.5.1.9000, history is wired only by `chat_server()`,
which runs its own chat loop. codeagent keeps its loop (permission gate,
hooks, Data Shield, compaction, citations) and attaches the history
owner the way `chat_server()` does, through shinychat internals that
`tests/testthat/test-shinychat-contract.R` pins:

- `enable_history()` with `response_hooks` – `start` runs a codeagent
  turn for an Edit or Retry, `busy` reports the turn task;

- `resolve_history_owner()` and the owner's `bind_stream()`: every
  admitted input is bound to one display stream before anything else
  happens;

- `chat_append_stream(ownership =)`: everything the turn shows (tool
  cards, gated reply, notes, block and error messages) goes through that
  one stream, so every exchange concludes.

The owner holds the real Chat: what it records as the model context is
the context the model had (system-reminder and compaction included);
what it records as the display is exactly what the stream showed (gated
text). On Edit, Retry, branch switch and restore the owner sets the
Chat's turns itself; codeagent's save/restore callbacks carry its own
per-conversation state: the session id of the lossless session log
([`save_session()`](https://kaipingyang.github.io/codeagent/reference/save_session.md))
and the generative UI canvas.
