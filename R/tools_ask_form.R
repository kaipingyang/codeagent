#' @title AskUserForm Tool
#' @description Lets the LLM pause the agentic loop and ask the user to fill in
#'   or confirm a small structured form (text, number, choice, multi-choice,
#'   checkbox, date fields) before continuing. Where `AskUserQuestion` asks one
#'   question, a form collects several values at once -- e.g. confirming the
#'   parameters of an action before the agent runs it.
#'
#'   - **Shiny path**: an injected `ask_form_fn` shows the form in the chat's
#'     interaction area (above the input) and resolves when the user submits
#'     or cancels.
#'   - **CLI path**: asks field by field with `readline()`;
#'     `getOption("codeagent.test_form_answer")` (a named list, or `FALSE` to
#'     cancel) answers without prompting, for tests.
#' @name tools_ask_form
#' @keywords internal
NULL

.FORM_FIELD_TYPES <- c("text", "textarea", "number", "select", "multiselect",
                       "checkbox", "date", "grouping")
.FORM_MAX_FIELDS <- 20L

#' Create the AskUserForm tool
#'
#' @param ask_form_fn Function or NULL. If provided, called with
#'   `(title, fields, submit_label)` and returns (a promise of) a list with
#'   `submitted` (logical) and `values` (named list). Used by the Shiny UI.
#' @param async Logical. Build the `coro::async` variant that awaits the
#'   promise from `ask_form_fn` (Shiny, `stream_async()`); `FALSE` for the
#'   synchronous CLI path.
#' @return An `ellmer::ToolDef`.
#' @seealso [ask_user_tool()]
#' @export
ask_user_form_tool <- function(ask_form_fn = NULL, async = FALSE) {
  force(ask_form_fn)
  force(async)

  fun <- if (isTRUE(async)) {
    # coro cannot assign the result of an `if` expression: branch with
    # side-effecting assignments.
    coro::async(function(title, fields, submit_label = "Submit", `_intent` = NULL) {
      spec <- .form_validate_fields(fields)
      if (is.character(spec)) return(.form_spec_error(spec))
      ans <- .ask_form_impl(title, spec, submit_label, ask_form_fn)
      if (inherits(ans, "promise")) {
        answer <- await(ans)
      } else {
        answer <- ans
      }
      .form_tool_result(answer, title, spec)
    })
  } else {
    function(title, fields, submit_label = "Submit", `_intent` = NULL) {
      spec <- .form_validate_fields(fields)
      if (is.character(spec)) return(.form_spec_error(spec))
      .form_tool_result(.ask_form_impl(title, spec, submit_label, ask_form_fn),
                        title, spec)
    }
  }

  ellmer::tool(
    name = "AskUserForm",
    fun  = fun,
    description = paste0(
      "Show the user a small form and wait for them to submit or cancel it. ",
      "Use it to collect or confirm several related values at once before ",
      "acting (e.g. the parameters of an analysis, a set of options to apply). ",
      "Pre-fill `default` with your best guess so the user mostly confirms. ",
      "The form lays itself out to the available width; group related fields with ",
      "`section` (a heading per group) rather than worrying about columns. ",
      "For a single question use AskUserQuestion instead. Do NOT use it for ",
      "permission requests -- those are handled automatically. The result is ",
      "JSON: {\"submitted\": true|false, \"values\": {name: value}}; if ",
      "submitted is false the user cancelled, so do not proceed with the action."
    ),
    arguments = list(
      title = ellmer::type_string(
        "Short heading shown above the form.", required = TRUE),
      fields = ellmer::type_array(
        paste0("Form fields, at most ", .FORM_MAX_FIELDS, "."),
        items = ellmer::type_object(
          name     = ellmer::type_string(
            "Machine name of the field (letters, digits, underscore); the key in the result."),
          label    = ellmer::type_string("Label shown to the user.", required = FALSE),
          type     = ellmer::type_enum(
            values = .FORM_FIELD_TYPES,
            description = paste("Input type. select / multiselect / grouping need `choices`.",
              "grouping: the user puts each choice (e.g. treatment arms) into a named group;",
              "the value is {group: [choices]}.")),
          choices  = ellmer::type_array(
            "Options for select / multiselect, or the items to group for grouping.",
            items = ellmer::type_string(), required = FALSE),
          default  = ellmer::type_string(
            paste0("Pre-filled value as text. multiselect: comma-separated; ",
                   "checkbox: \"true\"/\"false\"; date: YYYY-MM-DD; ",
                   "grouping: \"Group A: choice1, choice2; Group B: choice3\" ",
                   "(choices not named stay on their own)."),
            required = FALSE),
          required = ellmer::type_boolean(
            "Whether the user must fill it in.", required = FALSE),
          help     = ellmer::type_string("Short hint under the field.", required = FALSE),
          placeholder = ellmer::type_string(
            "Grey hint inside an empty text, textarea or number field.", required = FALSE),
          min  = ellmer::type_number("number: smallest allowed value.", required = FALSE),
          max  = ellmer::type_number("number: largest allowed value.", required = FALSE),
          step = ellmer::type_number("number: step of the up/down control.", required = FALSE),
          allow_other = ellmer::type_boolean(
            "select / multiselect: the user may also type a value not in `choices`.",
            required = FALSE),
          search = ellmer::type_boolean(
            "select / multiselect: a search box (type to filter the choices). Default: on when there are more than 7 choices.",
            required = FALSE),
          pattern = ellmer::type_string(
            paste("text: a simple regular expression the whole value must match",
                  "(e.g. ^[A-Z]{3}-[0-9]{3}$). Keep it short; no backreferences."),
            required = FALSE),
          pattern_hint = ellmer::type_string(
            "What `pattern` expects, shown when the value does not match.", required = FALSE),
          section = ellmer::type_string(
            paste("Optional group heading: consecutive fields with the same section are",
                  "shown together under it. Use it to group related fields."),
            required = FALSE),
          width = ellmer::type_enum(
            values = c("auto", "full"),
            description = paste("The form lays fields out to the available width by itself",
                                "(short fields side by side, long text and lists across).",
                                "\"full\": keep this field on a row of its own. Default auto."),
            required = FALSE)
        ),
        required = TRUE),
      submit_label = ellmer::type_string(
        "Text of the submit button (default \"Submit\").", required = FALSE),
      `_intent` = ellmer::type_string(
        "Brief description of why the form is needed.", required = FALSE)
    ),
    annotations = ellmer::tool_annotations(
      title          = "AskUserForm",
      read_only_hint = TRUE
    )
  )
}

#' Register the AskUserForm tool on a Chat
#'
#' @param chat An `ellmer::Chat` object.
#' @param ask_form_fn Function or NULL. Shiny callback (see [ask_user_form_tool()]).
#' @param async Logical. Build the async (promise-awaiting) variant (Shiny).
#' @return Invisibly `chat`.
#' @export
register_ask_user_form_tool <- function(chat, ask_form_fn = NULL, async = FALSE) {
  chat$register_tool(ask_user_form_tool(ask_form_fn, async = async))
  invisible(chat)
}

# ---------------------------------------------------------------------------
# Field specification
# ---------------------------------------------------------------------------

# One scalar from a model-supplied field attribute, or `default` when it is
# absent. ellmer delivers an array of objects as a tibble, where an omitted
# optional attribute is NA (not NULL), so NA counts as absent too. PURE.
.form_scalar <- function(x, default) {
  x <- unlist(x, use.names = FALSE)
  if (!length(x) || is.na(x[1L])) return(default)
  x[1L]
}

# A multiselect's `tree`: list(group = choices) or list(group = list(sub = choices)),
# as list(list(label, groups = list(list(label, items)))) -- a group without
# sub-groups, or a sub-group named "", has label NA (choices without a heading). NULL = none, NA = malformed.
.form_tree <- function(x) {
  if (is.null(x) || !length(x)) return(NULL)
  if (!is.list(x) || is.null(names(x)) || any(is.na(names(x)) | !nzchar(names(x)))) return(NA)
  lapply(names(x), function(n1) {
    v <- x[[n1]]
    if (is.list(v) && !is.null(names(v)))
      # a sub-group named "" holds choices listed without a sub-group heading
      list(label = n1, groups = lapply(seq_along(v), function(j)
        list(label = if (nzchar(names(v)[j])) names(v)[j] else NA_character_,
             items = as.character(unlist(v[[j]], use.names = FALSE)))))
    else list(label = n1, groups = list(list(label = NA_character_, items = as.character(unlist(v, use.names = FALSE)))))
  })
}
.form_tree_leaves <- function(tree)
  unique(unlist(lapply(tree, function(l1) lapply(l1$groups, `[[`, "items")), use.names = FALSE))

# Normalise the model-supplied fields into a list of complete field specs, or
# return a character error message the model can act on. PURE.
.form_validate_fields <- function(fields) {
  if (is.data.frame(fields)) fields <- split(fields, seq_len(nrow(fields)))
  if (!is.list(fields) || !length(fields)) return("`fields` must be a non-empty list of field objects.")
  if (length(fields) > .FORM_MAX_FIELDS)
    return(sprintf("A form can have at most %d fields.", .FORM_MAX_FIELDS))
  out <- vector("list", length(fields))
  for (i in seq_along(fields)) {
    f <- as.list(fields[[i]])
    name <- as.character(.form_scalar(f$name, ""))
    if (is.na(name) || !grepl("^[A-Za-z][A-Za-z0-9_]{0,63}$", name))
      return(sprintf("Field %d: `name` must start with a letter and use letters, digits or underscores.", i))
    type <- as.character(.form_scalar(f$type, "text"))
    if (!type %in% .FORM_FIELD_TYPES)
      return(sprintf("Field `%s`: unknown type \"%s\" (use one of %s).", name, type,
                     paste(.FORM_FIELD_TYPES, collapse = ", ")))
    choices <- as.character(unlist(f$choices %||% character(0), use.names = FALSE))
    choices <- choices[!is.na(choices)]
    # a multiselect's choices in groups (two levels): shown as a tree
    tree <- .form_tree(f$tree)
    if (identical(tree, NA)) return(sprintf("Field `%s`: `tree` must be a named list (group -> choices, or group -> named list of sub-groups -> choices).", name))
    if (!is.null(tree)) {
      if (!identical(type, "multiselect")) return(sprintf("Field `%s`: `tree` is for type \"multiselect\".", name))
      leaves <- .form_tree_leaves(tree)
      if (!length(choices)) choices <- leaves
      if (!all(leaves %in% choices)) return(sprintf("Field `%s`: every choice in `tree` must be in `choices`.", name))
    }
    if (type %in% c("select", "multiselect", "grouping") && !length(choices))
      return(sprintf("Field `%s`: type \"%s\" needs `choices`.", name, type))
    default <- unlist(f$default, use.names = FALSE)
    default <- default[!is.na(default)]
    default <- if (!length(default)) "" else paste(as.character(default), collapse = ",")
    num <- function(x) {
      v <- suppressWarnings(as.numeric(.form_scalar(x, NA)))
      if (length(v) && is.finite(v)) v else NULL
    }
    mn <- num(f$min); mx <- num(f$max); st <- num(f$step)
    if (!is.null(mn) && !is.null(mx) && mn > mx)
      return(sprintf("Field `%s`: `min` (%s) is larger than `max` (%s).", name, mn, mx))
    if (!is.null(st) && st <= 0)
      return(sprintf("Field `%s`: `step` must be positive.", name))
    width <- as.character(.form_scalar(f$width, "auto"))
    if (identical(width, "half")) width <- "auto"     # an earlier hint: the layout does it now
    if (!width %in% c("auto", "full"))
      return(sprintf("Field `%s`: `width` must be \"auto\" or \"full\".", name))
    # a grouping's ready-made splits: list(label = "Name: a, b; Name: c")
    presets <- f$presets
    if (!is.null(presets) && length(presets)) {
      if (!identical(type, "grouping")) return(sprintf("Field `%s`: `presets` are for type \"grouping\".", name))
      pn <- names(presets)
      presets <- as.character(unlist(presets, use.names = FALSE))
      if (is.null(pn) || length(pn) != length(presets) || any(is.na(pn) | !nzchar(pn)))
        return(sprintf("Field `%s`: `presets` must be named (label = \"Group: choice, choice; Group: choice\").", name))
      presets <- stats::setNames(presets, pn)
    } else presets <- NULL
    pattern <- as.character(.form_scalar(f$pattern, ""))
    if (nzchar(pattern)) {
      bad <- .form_pattern_problem(pattern)
      if (!is.null(bad)) return(sprintf("Field `%s`: `pattern` %s", name, bad))
    }
    out[[i]] <- list(
      name     = name,
      label    = as.character(.form_scalar(f$label, name)),
      type     = type,
      choices  = choices,
      default  = default,
      required = isTRUE(as.logical(.form_scalar(f$required, FALSE))),
      help     = as.character(.form_scalar(f$help, "")),
      placeholder = as.character(.form_scalar(f$placeholder, "")),
      min = mn, max = mx, step = st,
      allow_other = isTRUE(as.logical(.form_scalar(f$allow_other, FALSE))) &&
        type %in% c("select", "multiselect"),
      search = if (type %in% c("select", "multiselect")) {
        sv <- as.logical(.form_scalar(f$search, NA))
        if (is.na(sv)) length(choices) > 7 else isTRUE(sv)
      } else FALSE,
      pattern = if (type %in% c("text", "textarea")) pattern else "",
      pattern_hint = as.character(.form_scalar(f$pattern_hint, "")),
      section = trimws(as.character(.form_scalar(f$section, ""))),
      width = width,
      tree = tree,
      presets = presets
    )
  }
  names_ <- vapply(out, `[[`, character(1L), "name")
  if (anyDuplicated(names_))
    return(sprintf("Field names must be unique (repeated: %s).",
                   paste(unique(names_[duplicated(names_)]), collapse = ", ")))
  out
}

# A model-written `pattern` is run against the user's text: keep it to plain,
# bounded expressions. NULL when acceptable, else what is wrong. PURE.
.form_pattern_problem <- function(pattern) {
  if (nchar(pattern) > 200L) return("is too long (at most 200 characters).")
  if (grepl("\\\\[1-9]|\\\\k<", pattern, perl = TRUE)) return("must not use backreferences.")
  # a quantified group that itself ends in a quantifier: (a+)+, (x*){2,}
  if (grepl("[+*}]\\)[+*{]", pattern, perl = TRUE))
    return("must not nest quantifiers, e.g. (a+)+.")
  ok <- tryCatch({ grepl(pattern, "", perl = TRUE); TRUE }, error = function(e) FALSE,
                 warning = function(w) FALSE)
  if (!ok) return("is not a valid regular expression.")
  NULL
}

# Why a filled value breaks the field's limits, or NULL. PURE.
.form_value_problem <- function(field, value) {
  if (is.null(value) || !length(value)) return(NULL)
  if (identical(field$type, "number")) {
    if (!is.null(field$min) && value < field$min)
      return(sprintf("%s: at least %s", field$label, format(field$min)))
    if (!is.null(field$max) && value > field$max)
      return(sprintf("%s: at most %s", field$label, format(field$max)))
  }
  if (field$type %in% c("text", "textarea") && nzchar(field$pattern %||% "") &&
      nzchar(value[1]) && !isTRUE(grepl(field$pattern, value[1], perl = TRUE)))
    return(sprintf("%s: %s", field$label,
                   if (nzchar(field$pattern_hint %||% "")) field$pattern_hint
                   else "does not have the expected format"))
  if (field$type %in% c("select", "multiselect") && !isTRUE(field$allow_other) &&
      length(field$choices) && any(!value %in% field$choices))
    return(sprintf("%s: choose from the list", field$label))
  NULL
}

# Coerce one raw submitted value to the field's type. PURE.
.form_coerce <- function(field, raw) {
  switch(field$type,
    number = {
      v <- suppressWarnings(as.numeric(raw %||% NA))
      if (length(v) && !is.na(v[1])) v[1] else NULL
    },
    checkbox = isTRUE(as.logical(raw %||% FALSE)),
    grouping = if (is.list(raw) && !is.null(names(raw))) raw else .grouping_value(raw, field$choices),
    multiselect = {
      v <- as.character(unlist(raw %||% character(0)))
      if (length(v) == 1L && grepl(",", v)) v <- trimws(strsplit(v, ",", fixed = TRUE)[[1]])
      v[nzchar(v)]
    },
    date = {
      v <- as.character(unlist(raw %||% ""))[1]
      if (is.na(v) || !nzchar(v)) NULL else v
    },
    {
      v <- as.character(unlist(raw %||% ""))[1]
      if (is.na(v)) "" else v
    }
  )
}

# grouping fields --------------------------------------------------------------

# Group name per choice from the text form "G1: a, b; G2: c" (a choice not
# named keeps its own name). PURE.
.grouping_preset <- function(text, choices) {
  out <- choices
  text <- as.character(text %||% "")
  if (!nzchar(text)) return(out)
  for (part in strsplit(text, ";", fixed = TRUE)[[1]]) {
    kv <- regmatches(part, regexpr(":", part), invert = TRUE)[[1]]
    if (length(kv) != 2L) next
    g <- trimws(kv[1]); items <- trimws(strsplit(kv[2], ",", fixed = TRUE)[[1]])
    if (nzchar(g)) out[choices %in% items] <- g
  }
  out
}

# The submitted grouping as list(group = choices), groups in order of first
# appearance. `raw` is one group name per choice (the form), or the text form
# (CLI / test answers). A blank name keeps the choice on its own. PURE.
.grouping_value <- function(raw, choices) {
  raw <- as.character(unlist(raw %||% character(0)))
  g <- if (length(raw) == length(choices) && length(choices) > 1L) raw
       else .grouping_preset(paste(raw, collapse = ";"), choices)
  g <- trimws(g); g[is.na(g) | !nzchar(g)] <- choices[is.na(g) | !nzchar(g)]
  groups <- unique(g)
  stats::setNames(lapply(groups, function(x) choices[g == x]), groups)
}

# The preset rows of a grouping field from its text default "G1: a, b; G2: c":
# list(list(name, items)), choices in their order; no default => one empty
# "Group 1" row. A choice named twice stays in its first group. PURE.
.grouping_rows_preset <- function(text, choices) {
  text <- as.character(text %||% "")
  rows <- list(); taken <- character()
  if (nzchar(text)) for (part in strsplit(text, ";", fixed = TRUE)[[1]]) {
    kv <- regmatches(part, regexpr(":", part), invert = TRUE)[[1]]
    if (length(kv) != 2L || !nzchar(trimws(kv[1]))) next
    items <- trimws(strsplit(kv[2], ",", fixed = TRUE)[[1]])
    items <- setdiff(choices[choices %in% items], taken)
    taken <- c(taken, items)
    rows[[length(rows) + 1L]] <- list(name = trimws(kv[1]), items = items)
  }
  if (!length(rows)) rows <- list(list(name = "Group 1", items = character()))
  rows
}

# The submitted rows (JSON: [{name, items}]) as the grouping value
# list(group = choices): first row wins a choice taken twice, rows without a
# name or items are dropped, choices in no group stay on their own (their own
# name). Not JSON (CLI / tests: the text form) goes through .grouping_value().
.grouping_rows_value <- function(raw, choices, default = "") {
  raw <- as.character(unlist(raw %||% ""))
  rows <- if (length(raw) == 1L && grepl("^\\s*\\[", raw))
    tryCatch(jsonlite::fromJSON(raw, simplifyVector = FALSE), error = function(e) NULL)
  if (is.null(rows)) return(raw)
  out <- list(); taken <- character()
  for (r in rows) {
    name <- trimws(as.character(r$name %||% "")[1])
    items <- intersect(choices, setdiff(as.character(unlist(r$items)), taken))
    if (is.na(name) || !nzchar(name) || !length(items)) next
    taken <- c(taken, items)
    out[[name]] <- unique(c(out[[name]], items))
  }
  for (ch in setdiff(choices, taken)) out[[ch]] <- ch
  out
}

.form_is_empty <- function(field, value) {
  if (identical(field$type, "checkbox")) return(FALSE)
  is.null(value) || !length(value) || (is.character(value) && !any(nzchar(value)))
}

# Coerce a raw named list of submitted values and check required fields.
# Returns list(values=, missing=) where `missing` names unfilled required
# fields. PURE.
.form_collect <- function(spec, raw) {
  values <- list()
  missing <- character(0)
  invalid <- character(0)
  bad_idx <- integer(0)
  for (i in seq_along(spec)) {
    f <- spec[[i]]
    v <- .form_coerce(f, raw[[f$name]])
    if (isTRUE(f$required) && .form_is_empty(f, v)) {
      missing <- c(missing, f$label); bad_idx <- c(bad_idx, i)
    } else if (!.form_is_empty(f, v)) {
      bad <- .form_value_problem(f, v)
      if (!is.null(bad)) { invalid <- c(invalid, bad); bad_idx <- c(bad_idx, i) }
    }
    values[f$name] <- list(v)
  }
  list(values = values, missing = missing, invalid = invalid, fields = bad_idx)
}

# ---------------------------------------------------------------------------
# CLI / test path
# ---------------------------------------------------------------------------

.ask_form_impl <- function(title, spec, submit_label, ask_form_fn) {
  if (is.function(ask_form_fn))
    return(tryCatch(ask_form_fn(title, spec, submit_label),
                    error = function(e) list(submitted = FALSE)))
  test_ans <- getOption("codeagent.test_form_answer", default = NULL)
  if (isFALSE(test_ans)) return(list(submitted = FALSE))
  if (is.list(test_ans))
    return(list(submitted = TRUE, values = .form_collect(spec, test_ans)$values))
  if (!interactive()) {
    cli::cli_alert_warning(
      "AskUserForm called in non-interactive session. Returning a cancelled form.")
    return(list(submitted = FALSE))
  }
  cli::cli_text("{.strong {title}}")
  raw <- list()
  for (f in spec) {
    hint <- if (length(f$choices)) paste0(" [", paste(f$choices, collapse = " / "), "]") else ""
    def  <- if (nzchar(f$default)) paste0(" (", f$default, ")") else ""
    ans  <- trimws(readline(paste0(f$label, hint, def, ": ")))
    raw[[f$name]] <- if (nzchar(ans)) ans else f$default
  }
  list(submitted = TRUE, values = .form_collect(spec, raw)$values)
}

# ---------------------------------------------------------------------------
# Results
# ---------------------------------------------------------------------------

.form_spec_error <- function(message) {
  .artifact_tool_result(
    paste0("[AskUserForm] ", message),
    kind = "error", status = "error", icon = "exclamation-triangle",
    title = "AskUserForm -- invalid form", payload = list(message = message))
}

.form_tool_result <- function(answer, title, spec) {
  submitted <- isTRUE(answer$submitted)
  values <- if (submitted) answer$values %||% list() else list()
  text <- as.character(jsonlite::toJSON(
    list(submitted = submitted, values = values),
    auto_unbox = TRUE, null = "null", na = "null"))
  shown <- if (!submitted) "(cancelled)" else paste(vapply(spec, function(f) {
    v <- values[[f$name]]
    paste0(f$label, ": ", if (is.null(v)) "" else paste(v, collapse = ", "))
  }, character(1L)), collapse = "\n")
  .artifact_tool_result(
    text,
    kind    = "text",
    icon    = "clipboard-check",
    title   = htmltools::HTML(sprintf(
      "<code>AskUserForm</code> -- %s%s",
      htmltools::htmlEscape(substr(title %||% "", 1L, 80L)),
      if (submitted) "" else " (cancelled)")),
    payload = list(text = shown))
}
