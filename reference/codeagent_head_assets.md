# Browser assets for a host app that embeds codeagent

Registers codeagent's static resource path and returns its `<head>`
assets (input busy state, tool-card styles, syntax highlighting).
Include once in the host UI, together with a
[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md)
call in the server: the assets keep the chat's message box locked until
that server reports it ready, so without it the box stays locked.

## Usage

``` r
codeagent_head_assets()
```

## Value

A `tags$head()` tag.
