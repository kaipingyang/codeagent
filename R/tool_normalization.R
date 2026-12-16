# Tool result normalization at the execution boundary. This runs inside the
# ToolDef before ellmer inspects the return value, avoiding complex-return
# deprecation warnings while preserving already-normalized Content objects.

.is_ellmer_content <- function(x) {
  tryCatch(S7::S7_inherits(x, ellmer::Content), error = function(e) FALSE)
}

.tool_output_json_safe <- function(value) {
  if (is.function(value) || is.environment(value) || is.language(value) ||
      typeof(value) %in% c("externalptr", "weakref")) return(FALSE)
  if (is.list(value))
    return(all(vapply(value, .tool_output_json_safe, logical(1L))))
  is.atomic(value) || is.null(value)
}

.normalize_tool_output <- function(value) {
  if (promises::is.promise(value))
    return(promises::then(value, .normalize_tool_output,
                          onRejected = function(e) {
                            paste0("[Error] Tool returned a rejected promise: ",
                                   conditionMessage(e))
                          }))
  if (.is_ellmer_content(value))
    return(.record_safe_extra(.mark_tool_result(.encode_tool_result_value(value))))
  if (is.list(value) && length(value) &&
      all(vapply(value, .is_ellmer_content, logical(1L)))) return(value)
  if (!is.list(value) && !is.data.frame(value)) return(value)

  encoded <- if (!.tool_output_json_safe(value)) NULL else tryCatch(
    jsonlite::toJSON(value, auto_unbox = TRUE, dataframe = "rows",
                     null = "null", na = "null", digits = NA, POSIXt = "ISO8601"),
    error = function(e) NULL)
  if (is.null(encoded))
    return(.record_safe_extra(.artifact_tool_result(
      "[Error] Tool returned a complex value that could not be safely serialized.",
      kind = "error", status = "error", icon = "exclamation-triangle",
      title = "Tool result unavailable",
      payload = list(message = "Complex tool result could not be serialized."))))

  text <- as.character(encoded)
  if (is.data.frame(value)) {
    return(.record_safe_extra(.artifact_tool_result(
      text, kind = "table", icon = "table", title = "Table result",
      payload = list(df = value), value_preview = .tool_display_preview(text))))
  }
  .record_safe_extra(.artifact_tool_result(
    text, kind = "text", icon = "braces", title = "Structured result",
    payload = list(text = text), value_preview = .tool_display_preview(text)))
}

# A ContentToolResult whose @value is a list / data frame / vector reaches the
# provider as-is. Some providers reject that: ellmer >= 0.5 sends it as a JSON
# *object* in an OpenAI-compatible tool message, which the API answers with
# HTTP 400 ("expected one of a string or array of objects"). Encode such a
# value to one JSON string here, keeping `extra` (display, artifact) intact.
# Strings, scalars and Content values pass through unchanged.
.encode_tool_result_value <- function(result) {
  is_result <- tryCatch(S7::S7_inherits(result, ellmer::ContentToolResult),
                        error = function(e) FALSE)
  if (!isTRUE(is_result)) return(result)
  result <- .record_safe_extra(result)
  value <- result@value
  if (is.null(value) || is.character(value) || .is_ellmer_content(value))
    return(result)
  if (!is.list(value) && !is.data.frame(value) && length(value) <= 1L)
    return(result)
  encoded <- if (!.tool_output_json_safe(value)) NULL else tryCatch(
    jsonlite::toJSON(value, auto_unbox = TRUE, dataframe = "rows",
                     null = "null", na = "null", digits = NA, POSIXt = "ISO8601"),
    error = function(e) NULL)
  # Not JSON-serializable (an R table, an S4 slot, a function...): fall back to
  # its printed form rather than passing the list through. A non-string value
  # is what the provider rejects, and Data Shield's egress scan only reads a
  # single string, so passing it through would also skip the scan.
  result@value <- if (is.null(encoded)) .tool_value_printed(value) else
    as.character(encoded)
  result
}

.tool_value_printed <- function(value, max_chars = 20000L) {
  text <- tryCatch(paste(utils::capture.output(print(value)), collapse = "\n"),
                   error = function(e) "[unprintable tool result value]")
  if (nchar(text) > max_chars)
    text <- paste0(substr(text, 1L, max_chars), "\n[... truncated]")
  text
}

.normalize_tool_def_result <- function(tool) {
  current <- tryCatch(S7::S7_data(tool), error = function(e) NULL)
  if (!is.function(current)) return(tool)
  current_env <- tryCatch(environment(current), error = function(e) NULL)
  state <- if (is.environment(current_env))
    get0(".codeagent_result_normalizer", current_env, inherits = FALSE) else NULL
  if (isTRUE(state)) return(tool)
  original <- if (is.environment(current_env))
    get0(".codeagent_result_original", current_env,
         inherits = FALSE, ifnotfound = current) else current

  wrapped <- function(...) .normalize_tool_output(do.call(original, list(...)))
  assign(".codeagent_result_normalizer", TRUE, envir = environment(wrapped))
  assign(".codeagent_result_original", original, envir = environment(wrapped))
  ok <- tryCatch({ S7::S7_data(tool) <- wrapped; TRUE }, error = function(e) FALSE)
  if (!isTRUE(ok))
    stop("tool result normalizer could not wrap a ToolDef.", call. = FALSE)
  tool
}

.install_tool_result_normalizers <- function(chat) {
  tools <- tryCatch(chat$get_tools(), error = function(e) NULL)
  if (is.null(tools))
    stop("tool result normalizer could not read the tool snapshot.", call. = FALSE)
  if (!length(tools)) return(invisible(chat))
  normalized <- lapply(tools, .normalize_tool_def_result)
  ok <- tryCatch({ chat$set_tools(normalized); TRUE }, error = function(e) FALSE)
  if (!isTRUE(ok))
    stop("tool result normalizer could not update the tool snapshot.", call. = FALSE)
  invisible(chat)
}
# A tool result is recorded with the conversation (session log, shinychat
# history). shinychat's history validates every recorded turn through
# serializeJSON()/unserializeJSON() (since posit-dev/shinychat#503; before
# it, through toJSON(), where even its own classed tool_result_display() and
# plain tags failed). Values that carry closures -- a host card built from
# components with render hooks (bslib::card(), tagFunction(), widgets) --
# still fail it, as does a POSIXlt (its external-pointer scan never ends), and
# a failed check makes every later save of that conversation fail. Such
# objects in `extra` are rendered to static HTML strings (keeping their
# dependencies), a POSIXlt becomes the same POSIXct, and the display object
# becomes a plain list (which every shinychat build records and accepts);
# strings, data frames and other classed values are left as they are.
.record_safe_extra <- function(result) {
  extra <- tryCatch(result@extra, error = function(e) NULL)
  if (!length(extra)) return(result)
  safe <- .record_safe(extra)
  if (!identical(safe, extra)) result@extra <- safe
  result
}

.record_safe <- function(x) {
  if (is.null(x)) return(x)
  if (inherits(x, c("shiny.tag", "shiny.tag.list", "shiny.tag.function", "htmlwidget")) ||
      is.function(x)) return(.static_html(x) %||% htmltools::HTML(""))
  if (is.environment(x)) return(NULL)
  if (is.list(x) && !is.data.frame(x)) {
    # shinychat's display object only: other classed lists (POSIXlt, ...)
    # are left as they are, with jsonlite's encoding of their class.
    if (inherits(x, "shinychat_tool_result_display")) x <- unclass(x)
    # shinychat's recorded-turn check recurses into list elements, and every
    # element of a POSIXlt is a POSIXlt again (C stack overflow): record the
    # same instants as POSIXct.
    else if (inherits(x, "POSIXlt")) return(as.POSIXct(x))
    else if (!is.null(oldClass(x))) return(x)
    for (i in seq_along(x)) if (!is.null(x[[i]])) x[i] <- list(.record_safe(x[[i]]))
  }
  x
}

.holds_closure <- function(x) {
  if (is.function(x) || is.environment(x)) return(TRUE)
  if (is.list(x) && length(x) &&
      any(vapply(x, .holds_closure, logical(1L)))) return(TRUE)
  a <- attributes(x)
  a <- a[setdiff(names(a), c("names", "class", "dim", "dimnames", "row.names"))]
  length(a) > 0L && .holds_closure(unname(a))
}

.static_html <- function(x) {
  is_tag <- inherits(x, c("shiny.tag", "shiny.tag.list", "shiny.tag.function", "htmlwidget"))
  if (!is_tag && !.holds_closure(x)) return(x)
  if (is_tag ||
      is.function(x)) {
    r <- tryCatch(htmltools::renderTags(x), error = function(e) NULL)
    if (is.null(r)) return(htmltools::HTML(""))
    html <- htmltools::HTML(paste0(if (nzchar(r$head)) paste0(r$head, "\n"), r$html))
    return(if (length(r$dependencies)) htmltools::attachDependencies(html, r$dependencies) else html)
  }
  if (is.list(x)) {
    for (i in seq_along(x)) if (!is.null(x[[i]])) x[i] <- list(.static_html(x[[i]]))
    return(x)
  }
  NULL
}


# A tool card the user opens in the chat is reported to the host
# (codeagent_server(on_tool_open =)): the card's HTML carries the result's
# id (data-ca-result), recorded with the conversation so restored cards keep
# it. Results without an HTML display (text / markdown only) are not marked.
.mark_tool_result <- function(result) {
  is_result <- tryCatch(S7::S7_inherits(result, ellmer::ContentToolResult), error = function(e) FALSE)
  if (!isTRUE(is_result)) return(result)
  extra <- tryCatch(result@extra, error = function(e) NULL)
  html <- extra$display$html
  if (is.null(html) || !is.null(extra$codeagent$result_id)) return(result)
  id <- paste0("car_", gsub("-", "", .generate_uuid_v4()))
  extra$display$html <- htmltools::div(class = "ca-tool-result", `data-ca-result` = id, html)
  extra$codeagent$result_id <- id
  result@extra <- extra
  result
}

# The tool result with this id in the chat's turns (NULL if none).
.find_tool_result <- function(turns, id) {
  if (!is.character(id) || length(id) != 1L || !nzchar(id)) return(NULL)
  for (t in rev(turns)) for (x in tryCatch(t@contents, error = function(e) list()))
    if (inherits(x, "ellmer::ContentToolResult") &&
        identical(tryCatch(x@extra$codeagent$result_id, error = function(e) NULL), id)) return(x)
  NULL
}


# After an interrupt or an error, a tool request can be left without a
# result. Providers reject such a history on the next request, and a restored
# conversation would carry it: close each one with an error result, placed with
# the other results of its round. Returns the number closed.
.close_dangling_tool_requests <- function(chat,
                                          message = "Interrupted before the tool returned.") {
  turns <- tryCatch(chat$get_turns(), error = function(e) NULL)
  if (!length(turns)) return(invisible(0L))
  is_req <- function(x) S7::S7_inherits(x, ellmer::ContentToolRequest)
  is_res <- function(x) S7::S7_inherits(x, ellmer::ContentToolResult)
  answered <- character(0)
  for (t in turns) for (x in tryCatch(t@contents, error = function(e) list()))
    if (is_res(x)) answered <- c(answered, tryCatch(x@request@id, error = function(e) NA_character_))
  out <- list(); closed <- 0L; i <- 1L
  while (i <= length(turns)) {
    t <- turns[[i]]
    out[[length(out) + 1L]] <- t
    contents <- tryCatch(t@contents, error = function(e) list())
    missing <- Filter(function(x) is_req(x) && !x@id %in% answered, contents)
    if (identical(tryCatch(t@role, error = function(e) ""), "assistant") && length(missing)) {
      fill <- lapply(missing, function(r) ellmer::ContentToolResult(error = message, request = r))
      closed <- closed + length(fill)
      nxt <- if (i < length(turns)) turns[[i + 1L]] else NULL
      nxt_contents <- if (is.null(nxt)) list() else tryCatch(nxt@contents, error = function(e) list())
      if (!is.null(nxt) && identical(nxt@role, "user") && length(nxt_contents) &&
          all(vapply(nxt_contents, is_res, NA))) {
        out[[length(out) + 1L]] <- ellmer::Turn("user", c(nxt_contents, fill))
        i <- i + 1L
      } else {
        out[[length(out) + 1L]] <- ellmer::Turn("user", fill)
      }
    }
    i <- i + 1L
  }
  if (closed) tryCatch(chat$set_turns(out), error = function(e) NULL)
  invisible(closed)
}
