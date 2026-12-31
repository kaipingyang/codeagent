# shinychat internals codeagent depends on

codeagent runs its own chat loop (permission gate, hooks, Data Shield,
compaction, citations) instead of `shinychat::chat_server()`, but drives
shinychat's exchange-tree history the way `chat_server()` does. That needs the
internals below (shinychat pinned in `DESCRIPTION`; currently `df5f782`, the
merge of posit-dev/shinychat#503). Every one is pinned by
`tests/testthat/test-shinychat-contract.R`. This list is the basis for asking
upstream for a public API for apps that run their own chat loop.

Code: `R/history_shinychat.R` (wiring), `R/server_chat.R` (turn stream),
`R/server_slash.R` (slash admission). `.shinychat_internal(name)` is
`utils::getFromNamespace(name, "shinychat")`.

| # | Internal | Signature | Why codeagent needs it | Example |
|---|---|---|---|---|
| 1 | `enable_history()` | `(id, client, options, session, settled_hook, response_hooks)` | Attach the history owner without `chat_server()`; `response_hooks` lets Edit/Retry start a codeagent turn and lets history see codeagent's busy state. | `enable_history("chat", chat, options = opts, session = session, settled_hook = settled, response_hooks = list(start = start_turn, busy = busy, commit = function(x) NULL))` |
| 2 | `resolve_history_owner()` | `(session, id)` | Find the owner to bind streams, register callbacks, read its state. | `owner <- resolve_history_owner(session, "chat")` |
| 3 | `HistoryOwnerV2$bind_stream()` | `(client, source = "input")` -> receipt or `NULL` | Bind the exchange the owner admitted to the one stream that answers it; `NULL` means nothing to answer. | `ownership <- owner$bind_stream(chat, source = "input")` |
| 4 | receipt fields | `current()`, `drained(final)`, `streamed()`, `set_open(open)`, `partial()`, `client`, `exchange_id`, `owner` | Skip streaming a revoked receipt (`current`/`drained`), close a failed stream (`set_open`, `streamed`), find the exchange to settle (`exchange_id`, `owner`). | `if (!ownership$current()) ownership$drained()` |
| 5 | `chat_append_stream()` | `(id, stream, role, icon, session, ownership)` | Stream a turn under that receipt (public `chat_append()` cannot take one, so its exchange never concludes). | `chat_append_stream("chat", gen, role = "assistant", icon = NULL, session = session, ownership = ownership)` |
| 6 | `as_generator()` | `(x)` | Wrap a single message (block note, command output) as a stream for #5. | `chat_append_stream("chat", as_generator("Not sent."), ...)` |
| 7 | `HistoryOwnerV2$cancel_stream()` | `()` | Stop: settle the exchange as cancelled before the controller stops the model. | `owner$cancel_stream(); ctrl$cancel()` |
| 8 | `HistoryOwnerV2$add_save_callback()` / `$add_restore_callback()` | `(fn)` | Save/restore codeagent's per-node values (session id, canvas). `chat$history$on_save()` exists only on `chat_server()`'s return value. | `owner$add_save_callback(function(values) { values$codeagent_session_id <- sid; values })` |
| 9 | `HistoryOwnerV2$admit_wire_input()` | `(payload, decode, source)` | Admit an echoed slash command (typeahead) as an exchange, as `chat_server()` does in its own observer. | `owner$admit_wire_input(data, function(a) "/help", source = "slash")` |
| 10 | `HistoryOwnerV2$conversation_id()`, `$record`, `$partition` | reactive / fields | Tell another conversation from Edit/Retry (reset per-conversation state); find the exchange's checkpoint; write a settled record. | `isolate(owner$conversation_id())` |
| 11 | `HistoryOwnerV2$on_response_error()` + `HIST_V2_ERROR_STREAM_TERMINAL` / `HIST_V2_ERROR_STREAM_START` | `(error, ownership)` | Record a failed request as a failed exchange (Retry) without throwing from the stream, which would also raise a notification with the raw error. | `ownership$set_open(FALSE); ownership$owner$on_response_error(HIST_V2_ERROR_STREAM_TERMINAL, ownership = ownership)` |
| 12 | `private$phases` (`staging`, `replaying`, `restoring_values`) | owner private field | The restore callback gets only the values; the phase tells open from Edit/Retry from branch switch (legacy fallback, state reset). | `if (!is.null(owner$.__enclos_env__$private$phases$staging)) "resubmit"` |
| 13 | `private$settle_response()` | `(node_id, record_id)` | Settle a concluded exchange in the tick its stream drained: shinychat waits for the next flush, which a page closed right after the reply never gets, leaving the last exchange a candidate that cannot be continued. | `priv$settle_response(ownership$exchange_id, owner$record@id)` |
| 14 | `private$capture_values()`, `private$store$put()`, `hist_v2_detach_record()`, `hist_v2_has_children()` | `(record, node_id)`, `(partition, snapshot)`, `(record)`, `(record, node_id)` | The same settlement when the page already closed (the owner settles only an open session): capture values, mark valid, write to the store. | `priv$store$put(owner$partition, hist_v2_detach_record(captured))` |
| 14b | `private$conclude_exchange()` + `private$phases$responding` | `(node_id, status, error, client, ownership, turns, turns_entry)` | A page closed after the reply was shown but before the stream's promise chain ended: the receipt is no longer current (session closed) and the owner never concludes the exchange (stays `pending`). codeagent concludes it through a stand-in receipt (`client`, `partial`, `current = TRUE`, `finish`). | `priv$conclude_exchange(node_id, "ok", NULL, ownership$client, list(client = ownership$client, partial = ownership$partial, current = function() TRUE, finish = function() NULL))` |
| 14c | `resolve_store()` + stored record fields (`schema_version`, `id`, `updated_at`, `active_leaf`, `response_count`, `nodes[[id]]$status/checkpoint/input/error`) | `(store)`; schema-2 record list | Repair a stale tail left by a dead R process when a record is read: codeagent wraps the resolved store (`.HistoryRepairStore`) and edits the plain list before the owner parses it -- `ok`+`candidate` -> `valid`; `pending` older than `stale_after` (`updated_at`) -> `error`/`invalid`, which restores selected with Retry. The owner calls only `list/get/put/delete` on a store. | `options$store <- .HistoryRepairStore$new(resolve_store(options$store), 600)` |
| 15 | `send_chat_action()` | `(id, action, html_deps, session)` | Tell a `chat_ui(history = TRUE)` there is no owner (`history_update`, `enabled = FALSE`), as `chat_server(history = FALSE)` does, so the send box is not locked forever. | `send_chat_action("chat", list(type = "history_update", enabled = FALSE, conversations = list(), active_id = NULL), session = session)` |
| 16 | `user_input_contents()` | `(value, session, name)` | Decode a raw `{text, attachments}` wire value from older builds (compatibility only). | `user_input_contents(input$chat_user_input)` |

Behaviour codeagent works around (pinned as source checks in the contract
test, candidates for the same upstream request):

- `conclude_position()` requests the settle flush only for slash input;
  `save_live_model()` (on disconnect) saves only a valid leaf (#13, #14).
- A receipt stops being current when the session closes, and conclusion
  returns before writing for a non-current receipt, so a page closed in the
  ticks between the last chunk and the stream's settlement leaves the
  exchange `pending` (#14b).
- A stopped exchange is continuable only if the last user turn equals the
  typed input (`stopped_tail_matches()`); codeagent removes its
  `<system-reminder>` from a stopped turn.
- `chat_append_stream()` stops pulling a revoked stream at its next item; codeagent's
  generator reads the model stream to its end without yielding after Stop.
- Restore, Edit and branch switch write the recorded system prompt back
  (`apply_model()`, `restore()`); codeagent re-applies its live prompt.
- The recorded-turn check rejects values with closures and does not
  terminate on a `POSIXlt`; codeagent's result normalizer records static
  HTML and `POSIXct`.
- A conversation whose last exchange is still `pending` or a `candidate` when
  it is opened (the R process died mid-reply or mid-settle) opens as an
  isolated, display-only view ("This conversation was interrupted and can be
  viewed but not continued", New chat); the interrupted exchange -- and a
  completed but unsettled last reply -- is not shown
  (`hist_v2_record_requires_isolation()`). Same with `chat_server()`.
- A failed history write on an open page is reported by shinychat itself
  (`notify_error()`: an error notification with a fixed text, the cause only
  in the log); a failed settle is retried by its queued settlement, which
  notifies "Could not settle conversation". codeagent therefore adds a
  notification only for what shinychat cannot see (a canvas snapshot that
  failed) and logs the cause of its own writes.
  codeagent repairs the stale tail on read (#14c) where it is safe; a fresh
  `pending` tail (possibly still answered by another process) keeps this view.
- An `error`/`invalid` leaf shows shinychat's generic text ("The response
  could not be completed ... Retry or edit your message"), not the error
  message codeagent stores ("The reply was interrupted."), and it denies
  typed follow-up until Retry or Edit.

## Upstream requests

- A public API for apps that run their own chat loop: everything in the
  table above.
- An interrupted last exchange (the process died mid-reply or before
  settling) should open as a failed exchange with Retry -- or, when the reply
  and model context are complete, as a normal one -- instead of making the
  whole conversation read-only. A record has no owner liveness marker, so
  codeagent has to guess "stale" from `updated_at` and a threshold; a
  heartbeat or owner lease in the record would make this exact.
- Settle an exchange in the tick it concludes (or request the flush for
  every source, not only slash), and let `save_on_disconnect` save a
  candidate leaf.
- Conclude an exchange whose page closed before its stream's promise chain
  ended (the receipt stops being current with the session).
- A way to end a bound stream as failed without the raw-error notification.
- Accept values with closures (render the HTML) and do not recurse forever on
  a `POSIXlt` in the recorded-turn check.
- `title = "auto"` builds its excerpt from the recorded turns as they are
  (`turn_fallback_markdown()` of the first two), so without a Data Shield the
  model sees codeagent's `<system-reminder>` blocks and may title a
  conversation from them. A way to filter the excerpt (or to hand "auto" a
  function of the turns) would let codeagent drop harness context; with a
  shield codeagent turns "auto" off.
- A typed message to an exchange without a valid checkpoint (a failed or
  stopped reply whose context could not be kept, e.g. a repaired stale tail)
  is refused in `on_user_input()` ("Cannot continue from an exchange without
  a valid checkpoint."): the composer only gets `input_rejected` and a
  generic "Could not send message" notification, never why or what to do.
  The browser already gets `follow_up_denied` in the exchange metadata; it
  could show "Retry or edit your last message to continue" itself. Until
  then codeagent shows that hint above the composer
  (`.history_watch_hint()`). A failed request keeps a valid checkpoint, so
  follow-ups are accepted and no hint is shown.

## Decisions

- The reminder marker stays a text prefix: a reminder block is an ordinary
  `ellmer::ContentText` whose whole text is one or more
  `<system-reminder>...</system-reminder>` blocks (`.is_reminder_content()`).
  An S7 subclass (as shinychat's `ContentSlashCommand`) would survive
  `contents_record()` / `contents_replay()`, but replaying a recorded turn
  would then need codeagent installed wherever the record is read (another
  app, shinychat's own store tools, an export), and providers would need
  the subclass serialised as text anyway. `ContentText` has no slot for a
  marker of its own (only `@text` is recorded). Decided 2026-12-17.
- The composer stays gated on the `settled_hook` of `enable_history()` (#1),
  not on the public `chat$history$on_ready()` (posit-dev/shinychat#500,
  in `df5f782`). `on_ready` is a field of the `history` object that only
  `chat_server()` returns; without `chat_server()` it is reachable only as the
  owner's own `add_ready_callback()` -- another internal, so switching would
  not shrink this list. It also cannot replace the hook: it fires once, for
  the initial decision only, one flush after admission opened
  (`session$onFlushed()` after `notify_settled()`), while codeagent needs the
  hook on every New chat too (state reset, greeting), and unlocking at the
  hook is the tick admission opens. Decided 2026-12-31.
