# Chat UI for a host app that embeds codeagent

A
[`shinychat::chat_ui()`](https://posit-dev.github.io/shinychat/r/reference/chat_ui.html)
configured the way
[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md)
expects: the input id is `"chat"`, the approval / question bar sits
above the input (it renders into output `ca_interaction_ui`), cancel is
enabled, tool calls are grouped per tool, and the chat fills the width
of its container (`width = "100%"`; shinychat alone caps it at 760px, so
widening a sidebar left the input at that width). Pass `width =` to cap
it again. Place it anywhere in the host page, together with
[`codeagent_head_assets()`](https://kaipingyang.github.io/codeagent/reference/codeagent_head_assets.md).

## Usage

``` r
codeagent_chat_ui(
  ...,
  greeting = NULL,
  footer = NULL,
  history = FALSE,
  empty_layout = c("bottom", "center"),
  empty_below = NULL,
  voice = FALSE
)
```

## Arguments

- ...:

  Further arguments passed to
  [`shinychat::chat_ui()`](https://posit-dev.github.io/shinychat/r/reference/chat_ui.html);
  they override the defaults described above (except `id`).

- greeting:

  Optional greeting (markdown or HTML string, or a
  [`shinychat::chat_greeting()`](https://posit-dev.github.io/shinychat/r/reference/chat_greeting.html)).
  A string is shown as a persistent greeting.

- footer:

  Optional extra UI placed under the interaction bar.

- history:

  If `TRUE`, the chat is driven by shinychat's conversation history
  (history selector, Edit and Retry, restore on reload); pair it with
  `codeagent_server(history = shinychat::history_options(...))`, which
  unlocks the send box. `FALSE` (default) for no history or
  `history = "codeagent"`.

- empty_layout:

  `"bottom"` (default): the input sits at the bottom of the chat from
  the start. `"center"`: while the conversation is empty, the greeting
  and the input sit together in the middle of the chat (as most chat
  assistants open); from the first message on the input is at the
  bottom. Needs
  [`codeagent_head_assets()`](https://kaipingyang.github.io/codeagent/reference/codeagent_head_assets.md).

- empty_below:

  Optional UI shown under the input only while the conversation is empty
  (e.g. starter suggestions: elements with class `suggestion` are sent
  when clicked, as in a greeting).

- voice:

  `TRUE` adds a microphone button to the input row. It uses the
  browser's own speech recognition (Web Speech API: Chrome and Edge send
  the audio to their vendor's recognition service); the words it hears
  are added to the input, not sent. Browsers without speech recognition
  do not show the button. Pair it with
  [`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md),
  which fills the input.

## Value

A Shiny tag.

## See also

[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md),
[`codeagent_canvas_ui()`](https://kaipingyang.github.io/codeagent/reference/codeagent_canvas_ui.md)
