# Busy / slow / failed-reply notices for a shinychat chat

For a host that calls
[`shinychat::chat_server()`](https://posit-dev.github.io/shinychat/r/reference/chat_app.html)
directly. Watches the object it returns and

- when a reply fails, appends
  [`model_error_message()`](https://kaipingyang.github.io/codeagent/reference/model_error_message.md)
  to the chat (after shinychat's own, often generic, error line);

- when a reply has shown no text for `slow_after` seconds, shows a small
  notice above the chat that the model is slow and may be queueing, and
  removes it as soon as text arrives or the reply ends.

## Usage

``` r
codeagent_chat_notices(
  chat,
  id = "chat",
  lang = "en",
  slow_after = 60,
  session = shiny::getDefaultReactiveDomain()
)
```

## Arguments

- chat:

  The value returned by
  [`shinychat::chat_server()`](https://posit-dev.github.io/shinychat/r/reference/chat_app.html).

- id:

  The chat's id, as given to `chat_server()`.

- lang:

  `"en"`, `"zh"`, or a function returning one (e.g. a reactive).

- slow_after:

  Seconds without reply text before the slow notice, or `NULL` for none.

- session:

  The Shiny session.

## Value

`NULL`, invisibly; called for its observers.

## Details

The slow notice runs in the browser: while ellmer waits for the model
service to answer, the R process is blocked in the request, so a
server-side timer could not fire.

ellmer gives each request `getOption("ellmer_timeout_s", 300)` seconds
and retries up to `getOption("ellmer_max_tries", 3)` times, so by
default a stuck request reaches the user as an error only after about 15
minutes; a host may lower both options.
