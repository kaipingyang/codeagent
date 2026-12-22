# Ask the user to fill in a form from a host tool

Shows a form in the chat's interaction card (the one `AskUserForm` uses)
and waits for the user. Call it from a host tool passed to
[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md)
and return (a promise of) the tool's result from its answer. Forms queue
with the session's other questions and approvals.

## Usage

``` r
codeagent_ask_form(
  title,
  fields,
  submit_label = "Submit",
  session = shiny::getDefaultReactiveDomain()
)
```

## Arguments

- title:

  Character(1). Heading of the form.

- fields:

  A list of fields, each a list with `name`, `label`, `type` (`"text"`,
  `"textarea"`, `"number"`, `"select"`, `"multiselect"`, `"checkbox"`,
  `"date"`, `"grouping"`), and optionally `choices`, `default`,
  `required` and `help` – the `AskUserForm` field spec. A `grouping`
  field takes `choices` (e.g. treatment arms) and an optional `default`
  such as `"Mono: a, b; Combo: c"`; its value is
  `list(group = choices)`; its optional `presets` (named, label = such a
  default text) are buttons that fill the rows with a ready-made split.
  A `multiselect` field may take `tree`, its choices in groups:
  `list(group = choices)` or `list(group = list(subgroup = choices))` (a
  sub-group named `""` lists its choices without a heading); it is shown
  as collapsible groups with a check-all box each and a search box, and
  its value is the checked choices. A `select` or `multiselect` field
  may take `search` (logical): a type-to-filter box; by default on when
  it has more than 7 choices.

- submit_label:

  Character(1). Label of the submit button.

- session:

  The Shiny session running
  [`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md);
  defaults to the current one.

## Value

A promise of
`list(submitted = TRUE/FALSE, values = list(name = value))`; `values` is
empty when the user cancelled. Without a session running
[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md)
the form is answered from `getOption("codeagent.test_form_answer")`
(tests), on the console when interactive, or cancelled – and the list is
returned directly.

## See also

[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md),
[`ask_user_form_tool()`](https://kaipingyang.github.io/codeagent/reference/ask_user_form_tool.md)
