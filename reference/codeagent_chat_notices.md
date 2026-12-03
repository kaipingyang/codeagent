# Busy / slow / failed-reply notices for a shinychat chat

For a host that calls
[`shinychat::chat_server()`](https://posit-dev.github.io/shinychat/r/reference/chat_app.html)
directly. Watches the object it returns and

- when a reply fails, appends
  [`model_error_message()`](https://kaipingyang.github.io/codeagent/reference/model_error_message.md)
  to the chat (after shinychat's own, often generic, error line);

- when a reply has been running for `slow_after` seconds, shows a
  notification that the model is slow and may be queueing, removed when
  the reply ends.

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

  Seconds before the slow notice, or `NULL` for none.

- session:

  The Shiny session.

## Value

`NULL`, invisibly; called for its observers.

## Details

ellmer gives each request `getOption("ellmer_timeout_s", 300)` seconds
and retries up to `getOption("ellmer_max_tries", 3)` times, so by
default a stuck request reaches the user as an error only after about 15
minutes; a host may lower both options.
