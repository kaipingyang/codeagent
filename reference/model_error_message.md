# Say why a model request failed, in plain words

Turns the error of a failed model request into a short message for the
user: the service is busy or queueing (HTTP 429/503/504), it timed out,
it returned a server error, the credentials failed, or the network is
down.
[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md)
uses it for failed replies; a host that runs
[`shinychat::chat_server()`](https://posit-dev.github.io/shinychat/r/reference/chat_app.html)
itself can use
[`codeagent_chat_notices()`](https://kaipingyang.github.io/codeagent/reference/codeagent_chat_notices.md).

## Usage

``` r
model_error_message(err, lang = "en")
```

## Arguments

- err:

  A condition, typically from an ellmer / httr2 request.

- lang:

  `"en"` (default) or `"zh"`, or a function returning one.

## Value

Character(1).

## Examples

``` r
err <- structure(class = c("httr2_http_429", "httr2_http", "error", "condition"),
                 list(message = "HTTP 429 Too Many Requests.", call = NULL))
model_error_message(err)
#> [1] "⚠️ The model service is busy right now (it may be queueing or rate-limiting requests), so there is no answer this time. Please wait a minute or two and ask again."
```
