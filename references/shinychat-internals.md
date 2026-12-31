# shinychat internals codeagent depends on

codeagent runs its own chat loop (permission gate, hooks, Data Shield,
compaction, citations) instead of `shinychat::chat_server()`, but drives
shinychat's exchange-tree history the way `chat_server()` does. That needs the
internals below (shinychat pinned in `DESCRIPTION`; currently `df5f782`, the
merge of posit-dev/shinychat#503). Every one is pinned by
`tests/testthat/test-shinychat-contract.R`. This list is the basis for asking
upstream for a public API for apps that run their own chat loop.

All of them are reached through one adapter, `R/shinychat_adapter.R`
(`.sc_*()`): no other file names a shinychat internal, calls a history
owner's or a receipt's methods, or reads private fields (a source scan in the
contract test enforces it, and the contract test **fails** -- it does not
skip -- unless the installed shinychat's `RemoteSha` is the pinned SHA).
`R/history_shinychat.R` holds codeagent's history logic on top of the
adapter; `R/server_chat.R` (turn stream) and `R/server_slash.R` (slash
admission) call only the adapter and that logic. `.shinychat_internal(name)`
is `utils::getFromNamespace(name, "shinychat")`.

### Attach

| Adapter | Internal | Why codeagent needs it |
|---|---|---|
| `.sc_enable()` | `enable_history(id, client, options, session, settled_hook, response_hooks)` | Attach the history owner without `chat_server()`. `settled_hook` (first decision and every New chat) resets codeagent state, shows the greeting and unlocks the composer; `response_hooks` lets Edit/Retry start a codeagent turn and lets history see codeagent's busy state. |
| `.sc_owner()` | `resolve_history_owner(session, id)` | Find the owner to bind streams, register callbacks, read its state. |
| `.sc_release_composer()` | `send_chat_action(id, action, html_deps, session)` | Tell a `chat_ui(history = TRUE)` there is no owner (`history_update`, `enabled = FALSE`), as `chat_server(history = FALSE)` does, so the send box is not locked forever. |

### Store

| Adapter | Internal | Why |
|---|---|---|
| `.sc_resolve_store()` | `resolve_store(store)` + stored record fields (`schema_version`, `id`, `updated_at`, `active_leaf`, `response_count`, `nodes[[id]]$status/checkpoint/input/error`) | codeagent wraps the resolved store (`.HistoryRepairStore`): it repairs a stale tail left by a dead R process when a record is read (`ok`+`candidate` -> `valid`; `pending` older than `stale_after` -> `error`/`invalid`, restored selected with Retry), scrubs stored user messages (Data Shield) and backs up schema-1 files. The owner calls only `list/get/put/delete` on a store. |
| `.sc_conversation_dir()` | `safe_conv_path(scope_dir, conv_id)`, `FileConversationStore` private `partition_dir(partition)` | The directory of a conversation (v1 backup, repaired schema-1 read). |

### Owner state and callbacks

| Adapter | Internal | Why |
|---|---|---|
| `.sc_on_save()` / `.sc_on_restore()` | `HistoryOwnerV2$add_save_callback(fn)` / `$add_restore_callback(fn)` | Save/restore codeagent's per-node values (session id, canvas). `chat$history$on_save()` exists only on `chat_server()`'s return value. |
| `.sc_record()` | `HistoryOwnerV2$record` | The working record: the exchange's checkpoint/status, the follow-up hint. |
| `.sc_conversation_id()` | `HistoryOwnerV2$conversation_id()` (reactive) | Tell another conversation from Edit/Retry (reset per-conversation state); re-check the hint on every navigation update. |
| `.sc_phases()` | private `phases` (`staging`, `replaying`, `restoring_values`, `responding`) | The restore callback gets only the values; the phase tells open from Edit/Retry from branch switch (legacy fallback, state reset). |
| `.sc_view_restricted()` | private `isolated`, `restriction` | A read-only view gets shinychat's own notice, not the follow-up hint. |

### One turn: bind, stream, end

| Adapter | Internal | Why |
|---|---|---|
| `.sc_bind()` | `HistoryOwnerV2$bind_stream(client, source)` -> receipt or `NULL` | Bind the exchange the owner admitted to the one stream that answers it; `NULL` means nothing to answer. |
| `.sc_admit_slash()` | `HistoryOwnerV2$admit_wire_input(payload, decode, source)` | Admit an echoed slash command (typeahead) as an exchange, as `chat_server()` does in its own observer. |
| `.sc_receipt_current()`, `.sc_receipt_drain()`, `.sc_receipt_owner()`, `.sc_receipt_exchange()`, `.sc_receipt_record_id()` | receipt `current()`, `drained(final)`, `owner`, `exchange_id` | Skip streaming a revoked receipt; find the exchange to settle; track live exchanges (the stale-tail repair never touches one). |
| `.sc_stream()` | `as_generator(x)`, `chat_append_stream(id, stream, role, icon, session, ownership)` | Stream a turn under that receipt (public `chat_append()` cannot take one, so its exchange never concludes). |
| `.sc_cancel()` | `HistoryOwnerV2$cancel_stream()` | Stop: settle the exchange as cancelled before the controller stops the model. |
| `.sc_fail()` | receipt `streamed()`, `set_open(open)`, `owner`; `HistoryOwnerV2$on_response_error(error, ownership)`; `HIST_V2_ERROR_STREAM_TERMINAL` / `HIST_V2_ERROR_STREAM_START` | Record a failed request as a failed exchange (Retry) without throwing from the stream, which would also raise a notification with the raw error. |

### Settle and conclude

| Adapter | Internal | Why |
|---|---|---|
| `.sc_settle()` | private `settle_response(node_id, record_id)` | Settle a concluded exchange in the tick its stream drained: shinychat waits for the next flush, which a page closed right after the reply never gets, leaving the last exchange a candidate that cannot be continued. |
| `.sc_settle_closed()` | private `capture_values(record, node_id)`, private `store$put(partition, snapshot)`, `hist_v2_detach_record(record)`, `hist_v2_has_children(record, node_id)`, `HistoryOwnerV2$partition` | The same settlement when the page already closed (the owner settles only an open session): capture values, mark valid, write to the store. |
| `.sc_responding()`, `.sc_conclude()` | private `phases$responding`, private `conclude_exchange(node_id, status, error, client, ownership)`; receipt `client`, `partial` | A page closed after the reply was shown but before the stream's promise chain ended: the receipt is no longer current (session closed) and the owner never concludes the exchange (stays `pending`). codeagent concludes it through a stand-in receipt (`client`, `partial`, `current = TRUE`, `finish`). |

Behaviour codeagent works around (pinned as source checks in the contract
test, candidates for the same upstream request):

- `conclude_position()` requests the settle flush only for slash input;
  `save_live_model()` (on disconnect) saves only a valid leaf (`.sc_settle()`, `.sc_settle_closed()`).
- A receipt stops being current when the session closes, and conclusion
  returns before writing for a non-current receipt, so a page closed in the
  ticks between the last chunk and the stream's settlement leaves the
  exchange `pending` (`.sc_conclude()`).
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
  codeagent repairs the stale tail on read (`.sc_resolve_store()`) where it is safe; a fresh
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
- The composer stays gated on the `settled_hook` of `enable_history()` (`.sc_enable()`),
  not on the public `chat$history$on_ready()` (posit-dev/shinychat#500,
  in `df5f782`). `on_ready` is a field of the `history` object that only
  `chat_server()` returns; without `chat_server()` it is reachable only as the
  owner's own `add_ready_callback()` -- another internal, so switching would
  not shrink this list. It also cannot replace the hook: it fires once, for
  the initial decision only, one flush after admission opened
  (`session$onFlushed()` after `notify_settled()`), while codeagent needs the
  hook on every New chat too (state reset, greeting), and unlocking at the
  hook is the tick admission opens. Decided 2026-12-31.
