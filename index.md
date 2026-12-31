# codeagent

**Language:** English \|
[简体中文文档](https://kaipingyang.github.io/codeagent/articles/getting-started-cn.html)

An R-native agentic coding assistant built on
[ellmer](https://ellmer.tidyverse.org) and [btw](https://btw.posit.co).
It reimplements a coding-agent **harness** in R: the agent loop,
permission system, context compaction, hook system, skill system, tool
execution, session management, multi-agent coordination, a CLI REPL, and
an interactive Shiny UI.

> **Not a wrapper.** codeagent reimplements the harness from scratch
> rather than shelling out to an external CLI.

## Installation

``` r

# DESCRIPTION pins the verified GitHub builds of all eight core packages.
pak::pak("kaipingyang/codeagent")

# Recommended: install the pinned btw development build for R-environment tools.
pak::pak("posit-dev/btw@473d1d8e3114ed9136692ff3fb6b88ed0474ba66")
```

## Configuration

### Step 1 — Create settings file

``` r

codeagent::use_codeagent_settings()   # creates ~/.codeagent/settings.json
```

Edit the generated file with your endpoint:

``` json
{
  "provider": "openai_compatible",
  "model": "main",
  "env": {
    "CODEAGENT_BASE_URL": "https://YOUR-WORKSPACE/serving-endpoints",
    "CODEAGENT_MODEL": "your-main-endpoint",
    "CODEAGENT_FAST_MODEL": "your-fast-endpoint",
    "CODEAGENT_API_KEY": "your-token"
  }
}
```

> `CODEAGENT_*` vars in the `env` block are loaded at startup even under
> `--vanilla`, so you do not need to set them separately in `.Renviron`.

### Step 2 — Install the CLI (once)

``` r

codeagent::install_codeagent_cli()   # puts `codeagent` on your PATH
```

``` bash
codeagent           # interactive REPL (default permission mode)
codeagent -y        # bypass mode (skip all permission prompts)
codeagent "query"   # one-shot query
```

## Quick start (R)

``` r

library(codeagent)

# Option A: auto-build client from settings.json
client <- codeagent_client()

# Option B: explicit ellmer Chat
chat   <- ellmer::chat_openai_compatible(
  base_url    = Sys.getenv("CODEAGENT_BASE_URL"),
  model       = Sys.getenv("CODEAGENT_MODEL"),
  credentials = function() Sys.getenv("CODEAGENT_API_KEY")
)
client <- codeagent_client(chat)

# One-shot query
codeagent(client, "List all .R files in R/")

# Interactive Shiny app
codeagent_app(client)

# Interactive CLI REPL
codeagent_console(client)
```

## Features

### Agent harness

| Feature | Details |
|----|----|
| **Agent loop** | [`agent_loop()`](https://kaipingyang.github.io/codeagent/reference/agent_loop.md) with max_turns, token budget tracking, an optional hard `max_budget_usd` dollar-cost cap (`codeagent_client(max_budget_usd=)` / `CODEAGENT_MAX_BUDGET_USD` / `max_budget_usd` in `settings.json`; checked via `chat$get_cost()`, only fires where ellmer has price data for the model/provider), and compaction |
| **Permissions** | 7 modes: `default`, `plan`, `accept_edits`, `bypass`, `dont_ask`, `auto`, `bubble`; fine-grained rules match tool arguments |
| **Hooks** | 27 Claude Code-aligned lifecycle events (tool, permission, message, session, task, worktree, compaction), configurable from `settings.json`. `PreToolUse` can **rewrite tool arguments** (SDK-style `updatedInput`) or deny a call |
| **Compaction** | Dynamic per-model context window + adaptive request-boundary flow (cheap result controls → micro snip → fresh structural recount → conditional incremental/full summary), structured tool-aware summary input, post-action validation, default-zero implicit token-count network calls, pair-safe PTL/413 recovery, an “N% context left” indicator (REPL + Shiny), and per-request coverage across internal tool-loop rounds through a Claude Agent SDK-compatible lifecycle |
| **System prompt** | Tone, task, convention, tool-use, and R-specific behavioural guidance |
| **Error recovery** | PTL/rate-limit/network/auth classification; exponential backoff; one finish-reason mapper reports completed/truncated/filtered/incomplete-tool-use consistently across sync, stream, and Shiny paths |
| **Verification** | `verify_fn` param + [`verify_r_tests()`](https://kaipingyang.github.io/codeagent/reference/verify_r_tests.md) re-enters loop on test failures |
| **Plan mode** | Model enters/exits read-only planning mid-turn |
| **Rewind** | [`truncate_chat_turns()`](https://kaipingyang.github.io/codeagent/reference/truncate_chat_turns.md) / REPL `/rewind` roll the conversation back |
| **Model switch** | `switch_model(client, model)` uses verified name-only in-place switching; provider/config changes rebuild a new client while preserving history, hooks, tools, budgets, and the live Data Shield engine |

Pricing data is never refreshed automatically during startup or model
requests. Opt in to the network request explicitly when you want to
refresh ellmer’s public pricing snapshot:

``` r

price_update <- update_model_prices()
price_update$message
```

Custom or private provider endpoints may still have no matching price
after a refresh. In that case `chat$get_cost()` may remain zero and a
`max_budget_usd` cap cannot trigger; token budgets continue to work
normally.

### Tools

| Group | Source | Tools |
|----|----|----|
| Core | codeagent | Bash, Read, Write, Edit, MultiEdit, Glob, Grep, LS |
| docs | btw | help pages, vignettes, NEWS |
| env | btw | describe data frames / R environment |
| files | btw | hash-anchored precise editing + atomic multi-file patch |
| git | btw | status, diff, log, commit, branches |
| pkg | btw | document, check, test, coverage, load_all |
| web | btw | URL → Markdown |
| agent | btw | hierarchical subagent delegation |
| data | codeagent | `ExploreData` — arbitrary model-generated R execution over a data.frame (exec-gated, not a sandbox); `DescribeData` — strict protected-data metadata (Data Shield) |
| genui | codeagent | `canvas_value_box`, `canvas_data_table`, `canvas_scatter_plot`, `canvas_histogram`, `canvas_update`, `canvas_remove`, `canvas_clear`, `canvas_state` — Shiny app only, see [Generative UI canvas](#generative-ui-canvas) |

#### Selecting tools

`codeagent_client(tools=)` picks what gets registered, in one capability
namespace shared by codeagent-native and btw groups:

``` r

codeagent_client(chat)                                # NULL: everything (default)
codeagent_client(chat, tools = FALSE)                 # nothing; host tools kept
codeagent_client(chat, tools = c("files", "shell"))   # capability groups
codeagent_client(chat, tools = c("Read", "Glob"))     # individual tool names
codeagent_client(chat, tools = c("docs", "git"))      # btw groups, same namespace
```

Two capabilities have parallel implementations and take an `@` suffix:

| Selection | Effect |
|----|----|
| `files@core` (default) | codeagent’s `Read`/`Write`/`Edit`/… — any absolute path |
| `files@btw` | btw’s hash-anchored, atomic-patch set — project cwd only |
| `files@both` | both paths registered; the model picks per task |
| `web@core` / `web@btw` / `web@both` (default) | `WebSearch`+`WebFetch` / btw’s URL reader / both |

Unknown names are an error that lists the valid groups, never a silent
drop. An entry that is valid but ends up registering nothing — a btw
group whose optional dependency is missing (`git` without
[gert](https://docs.ropensci.org/gert/), `github` without
[gh](https://gh.r-lib.org/)), or one you also passed to
`disallowed_tools` — warns and names the entry. Resource-driven tools
keep their own arguments (`mcp_config`, `data_shield`) and are never
removed by this selection. `btw_groups=` is superseded by `tools=`;
supplying both is an error.

`disallowed_tools=` carries two meanings in one vector:

``` r

# bare name (tool or group): the definition is removed, the model never sees it
codeagent_client(chat, disallowed_tools = c("Bash", "lint"))

# scoped: the tool stays, matching calls are denied in every mode incl. bypass
codeagent_client(chat, disallowed_tools = "Bash(rm *)")
```

Tool authorization is enforced by one fail-closed central gate. Enabled
tool sets, capability policies, per-tool overrides, and fine-grained
path rules are checked for every invocation, including `bypass`; unknown
tools require explicit metadata. File rules are matched against
canonical paths for native, notebook, format, and btw file tools,
including every path in an atomic patch. Sub-agents inherit both an
immutable policy snapshot and an allowlist of the parent’s actual tools;
worker reconstruction may remove capabilities but cannot add tools the
parent did not expose. Same-name tools must also match the parent’s
unwrapped implementation signature. Explicit deny rules take precedence
over all allow rules, including multi-file patches.

A tool’s **capability** (`read` / `write` / `exec` / `net`) is what the
gate decides on. Built-in metadata is authoritative; btw tools fall back
to the `read_only_hint` each tool declares, and host tools declare
theirs explicitly:

``` r

chat$register_tool(my_excel_reader)                      # a host tool
register_tool_meta("erp_tool_read_excel", "read")        # -> runs without prompting,
                                                         #    and inside plan mode
```

A tool with no declaration resolves to `exec` and, if never declared at
all, is denied in every mode including `bypass`. A host cannot downgrade
a built-in: declaring `Bash` as `"read"` leaves it `exec`.

Foreground `Agent` clones the active Chat and forwards the parent’s
approval callback. Process-based `TeamRun` and `BackgroundAgent` are
registered only when codeagent constructed the parent Chat and can
preserve its model, provider, endpoint, and credential environment
selector without serializing credentials. For an explicitly supplied
Chat, use the foreground `Agent`; process delegation fails closed rather
than silently selecting a different provider.

`RunR` is always an arbitrary-code execution capability. With
`sandbox$enabled = TRUE`, its default `run_r_backend = "required"` fails
closed until a real OS sandbox backend is available. Callers may
explicitly select `run_r_backend = "process"` for `callr`
timeout/output/environment hygiene, but that mode does **not** isolate
the filesystem, network, credential files, or child processes.

### Deterministic web citations (opt-in)

``` r

codeagent_app(client, web_citations = "shiny_aside")
```

`WebSearch` and `WebFetch` retain validated source records in
`extra$codeagent$sources`. The model may cite only a current-turn ID
with `[[cite:SOURCE_ID|visible claim]]`. When an upstream provider
supplies ellmer `ContentCitation` / `WebSource` content, codeagent
converts it to an opaque, server-owned current-turn reference instead of
accepting shinychat’s generated markup. Both paths validate public URLs,
scan claim/grounded span/title/quote/URL, escape untrusted markup, and
build the same fixed `<shiny-aside>` allowlist on the server. Citation
mode buffers the complete reply before showing it and rejects unknown,
conflicting, or prior-turn IDs/references. Raw model or provider
`<shiny-aside>` tags never enter the browser in citation mode. Session
replay repeats this deterministic presentation transform from the
lossless original `ContentCitation` and tool-result metadata.

Web fetching accepts only public `http`/`https` URLs without userinfo.
It rejects private, loopback, link-local, reserved, mixed public/private
DNS answers and unsafe redirects. Every redirect is re-authorized, and
each request pins the validated DNS address for the connection to
prevent DNS rebinding. DNS resolution has a hard timeout both with
optional `callr` and through the required `processx` fallback. Codebase
RAG is a network capability because embedding sends source chunks or
queries to an embedding backend. Automatic indexing requires network
permission, set A, and no active Data Shield; with Data Shield enabled
it fails closed rather than sending protected project content outside
the shield pipeline. Public web text is wrapped in a server-generated
untrusted-content boundary and the system prompt forbids treating it as
instructions. Web tools are network capabilities: `default` mode asks
for approval, while `plan` and `dont_ask` deny them unless an explicit
rule or capability policy grants access.

### Data Shield (opt-in)

``` r

# Easy declaration: creates a private R6 engine for this client.
client <- codeagent_client(chat, data_shield = list(
  shield_describe(k_anon = 5),
  shield_egress(max_rows = 0, on_fail = "redact"),
  shield_regex(on_fail = "redact"),
  shield_ingress(on_fail = "ask"),
  shield_tool_policy(rules = list(
    KMPlot = list(ingress = "scan", egress = "bypass")
  )),
  shield_sandbox(project_root = getwd(), backend = "policy"),
  shield_reviewer(model = Sys.getenv("CODEAGENT_FAST_MODEL"), on_risk = "ask")
))

# Explicit lifecycle for uploaded data / shared threads.
shield <- DataShield$new(
  strategies = list(shield_describe(), shield_egress(max_rows = 0)))
shield$register_data(df, name = "study")
# Column-level raw override for public-dictionary columns (reason required):
shield$register_data(vs, name = "vs",
  column_access = list(TESTCD = list(prompt = "raw", egress = "raw",
                                     reason = "SDTM public codelist")))
client <- codeagent_client(chat, data_shield = shield)
```

Data Shield never sends raw rows through `DescribeData`; bulk tool
output and registered high-entropy values are withheld before reaching
the LLM. Foreground `Agent` sub-chats inherit the same shield through
codeagent’s owned Agent path; raw `btw_tool_agent_*` delegators are not
exposed, replies are output-gated before hooks or parent results, and
shielded sidechains are not persisted. Cross-process
`BackgroundAgent`/`/bg` fail closed while a shield is active.
`shield_describe(distributions=)` defaults to `"off"` (category labels
only, no counts); `"on"` shows real per-category counts and `"dp"` shows
Laplace-noised counts drawn from a per-dataset `dp_budget` (default 5,
`dp_epsilon = 1` per exposure) that silently degrades back to
`"off"`-style output once exhausted – numeric columns are unaffected by
either mode (see the [Data Shield
vignette](https://kaipingyang.github.io/codeagent/articles/data-shield.html)
for why DP for continuous statistics is a separate, harder problem).

Data Shield guards **three edges at the model boundary**. Edge 2 (tool
traffic) is the `scan_ingress`/`scan_egress` layer below. Edge 1
(everything the user sends) is the **input gate**: `scan_prompt()`
detects a registered protected value pasted into the message
(value_match) or PII/token shapes (regex) and by default **redacts only
the matched spans, keeping the rest of the user’s text**
(`on_fail = "redact"`/`"block"`/`"ask"`; pass `on_progress` to drive a
“scanning data safety…” UI). The input gate runs on **all input**, not
just typed text: it scans typed text and text-bearing attachments, and
exposes an optional `data_shield_image_scanner` hook for image
attachments (default `NULL` = images are not scanned; host may inject an
OCR/VLM scanner). A ready-made OCR scanner ships as
`data_shield_ocr_scanner(shield)` (opt-in; uses the optional `tesseract`
`Suggests` dep and degrades to pass when it is absent). It runs
automatically at the UserPromptSubmit point of both entry paths — the
agent loop (CLI) and the Shiny stream — when a shield is active. It is
kept separate from the `UserPromptSubmit` hook, which may block or
append context but — matching Claude Code — never rewrites the user’s
input; only the shield redacts.

value_match does not need the identifier written exactly as registered.
With `register_data(id_variants = TRUE)` (the default), identifier
columns also catch format variants of ids that contain a letter –
separators changed or dropped, leading zeros dropped (`XYZ 001 0007`,
`XYZ0010007`, `XYZ-1-7` for `XYZ-001-0007`), or joined to other words
(`XYZ-001-0007_AE.csv`) – and each identifier column with a dominant
character shape and a literal letter prefix contributes a pattern
(`XYZ-[0-9]{3}-[0-9]{4}`) that catches ids of that form that were never
registered. Purely numeric ids keep exact matching, since their variants
look like decimals and counts; treatment labels, codes, counts,
percentages and dates stay clear. For columns whose values must never
appear in a tool result at all, use
`column_access = list(COL = list(egress = "none"))`: any match denies
the whole result.

Edge 3 (the model’s reply back to the user) is the **output gate**:
[`.output_gate_scan()`](https://kaipingyang.github.io/codeagent/reference/dot-output_gate_scan.md)
/ `DataShield$scan_response()` scan the finalized reply with the same
detectors, catching a protected value the model reproduced (e.g.
inferred from tool output) even when the user’s input was clean. The CLI
redacts the reply in place; when a shield is active the Shiny/CLI
streaming paths **buffer the reply, scan it, then show the (possibly
redacted) text once** — no model text reaches the browser until the
output gate has run (no plaintext-then- warning). Tool cards still
appear as the tools run in the Shiny app (a host tool’s display is
output for the user); the arguments shown on a card pass the same output
gate and are dropped from the card if it would change them. Configure
via `data_shield_response_on_fail` and `data_shield_output_scanners`.
Both gates take a **configurable scanner list**
(`data_shield_input_scanners` / `data_shield_output_scanners`, default
`c("value_match", "regex")`, secure-by-default): a host may drop a
detector, e.g. `c("value_match")` keeps registered-value matching but
skips PII regex.

**Protected-data schema in the system prompt** (querychat-style): when a
shield is active, each registered dataset’s *filtered* schema
(identifier values suppressed, rare categories hidden — the same output
`DescribeData` produces) is injected into the system prompt, so the
model knows what protected data exists without calling the tool first
(it no longer fabricates column names/dims). The `DescribeData` tool
remains the live on-demand fallback. Data registered before the client
is built is in the initial prompt; for data uploaded at runtime, call
`refresh_data_shield_context(client)` after `register_data()` to rebuild
the system prompt (preserves history, one-time cache miss).
`register_data()` does not auto-refresh — the shield stays decoupled
from the Chat.

`shield_egress(max_rows = 0)` retains **no raw tabular line** when bulk
output is detected; scalar/status/model-summary output still passes. A
withheld or denied notice names the source columns and their class
(“Source: ADSL.COUNTRY (quasi)”), never a value, so the model can tell
the user what it could not see (`explain = FALSE` for the bare notice).
The notice also says whether the user still sees the result in the tool
card: `register_data(display = "show")` (or per column,
`column_access = list(COL = list(display = "show"))`) keeps the card
while the model gets the notice; `"hide"` drops it too (the default for
`egress = "none"`). With `data_shield_prompt_on_fail = "ask"` the prompt
gate blocks pasted subject identifiers, asks before sending a pasted
table of numbers, and tells the user which columns it redacted.
[`shield_regex()`](https://kaipingyang.github.io/codeagent/reference/shield_regex.md)
handles unregistered PII/secrets;
[`shield_ingress()`](https://kaipingyang.github.io/codeagent/reference/shield_ingress.md)
scans every tool’s arguments in the central permission gate and can
block or request approval before execution (built-in rules are
host-extensible: a `patterns=` name matching a built-in replaces it, a
new name adds to it).
[`shield_tool_policy()`](https://kaipingyang.github.io/codeagent/reference/shield_tool_policy.md)
provides exact/glob per-tool `scan`/`bypass`/`deny` rules; Shield bypass
is audited and never bypasses the separate permission gate.
[`shield_sandbox()`](https://kaipingyang.github.io/codeagent/reference/shield_sandbox.md)
permits project/temp operations whose path arguments are explicitly
declared and verifiable, while blocking project-external and
symlink-escaped paths. Its portable policy is not an OS sandbox: every
non-delegated exec tool (including Bash, RunR, ExploreData, and Lint)
fails closed until a full OS adapter is available, because even
path-declared tools may execute project configuration or child
processes.
[`shield_reviewer()`](https://kaipingyang.github.io/codeagent/reference/shield_reviewer.md)
is an optional internal rail: a fresh, tool-less ellmer Chat reviews
only deterministically sanitized code/arguments; remote reviewers never
receive raw data/output, and missing/failed reviewers follow
configurable ask/block fail-closed policy. See the full [Data Shield
parameter
reference](https://kaipingyang.github.io/codeagent/articles/data-shield.html#current-parameter-reference).

Optional egress approval keeps raw disabled unless explicitly requested:

``` r

shield_egress(on_fail = "ask", allow_raw_approval = FALSE) # Redact / Block only
shield_egress(on_fail = "ask", allow_raw_approval = TRUE)  # adds RAW ONCE warning
```

No callback, timeout, error, or invalid choice defaults to redact.

The in-memory audit log records only non-sensitive decision metadata
(strategy, action, reason label, count, tool/id), never matched values
or raw results:

``` r

audit <- shield$audit(limit = 100)
shield$clear_audit()
```

Safe reference assets and protected datasets use separate type/access
axes:

``` r

shield$register_asset(
  adam_spec, name = "adam_spec", kind = "spec",
  llm_access = list(prompt = "raw", egress = "scan"),
  reason = "Validated public specification"
)
```

`kind` says what the asset is; `llm_access` says what may enter/leave
the LLM. Raw egress is never a default and requires provenance
(`shield$trusted_result()`), a reason, expiry/session scope, and audit.

`audit_code_tool(shield, project_root)` is an opt-in `AuditCode` tool
the main-loop model can call to vet a block of R code **before running
it**: it deterministically extracts referenced paths from the AST,
enforces an in-project source-file whitelist in code (never delegated to
the model), reads only whitelisted files, and — with a shield — routes
the vetted text through the
[`shield_reviewer()`](https://kaipingyang.github.io/codeagent/reference/shield_reviewer.md)
rail. It returns risk metadata only (which refs, which were blocked and
why, reviewer verdict), never file contents, and grants no
read/write/shell capability. Host wires it in (e.g. when the sandbox is
disabled) so the model can self-audit external references.

[`shield_preset_strict()`](https://kaipingyang.github.io/codeagent/reference/shield_preset.md),
[`shield_preset_balanced()`](https://kaipingyang.github.io/codeagent/reference/shield_preset.md),
and
[`shield_preset_clinical()`](https://kaipingyang.github.io/codeagent/reference/shield_preset.md)
are ready-made strategy combinations for
`codeagent_client(data_shield = ...)` — the same three templates
documented in
[`vignette("data-shield")`](https://kaipingyang.github.io/codeagent/articles/data-shield.md)’s
“combination safety” matrix, as callable functions instead of
copy-pasted code:

``` r

client <- codeagent_client(chat, data_shield = shield_preset_strict())
```

### Skill system

Compatible with Claude Code and btw skill format (`name/SKILL.md`
directories).

``` r

# Install Posit's data-science skill collection
install_ds_skills()

# Install from a package or GitHub
btw::btw_skill_install_package("btw")
btw::btw_skill_install_github("org/repo")
```

Built-in slash commands: `/compact`, `/plan`, `/verify`, `/simplify`,
`/loop`, `/remember`

A host chooses its skills with `skills =`: all or some skills from each
place, and a namespace (`namespace:name`, as Claude Code names plugin
skills) when two places have a skill of the same name. A clash without a
namespace is an error.

``` r

codeagent_client(chat, skills = list(
  skill_source("/path/to/ERP", select = c("parameter-guidance", "config-module")),
  skill_source("/path/to/ERP2", select = "parameter-guidance", namespace = "erp2"),
  skill_source("agent/.claude/skills")   # every skill there
))
```

### Staged R code (simulated data first)

For data the model must not see,
[`staged_r_tool()`](https://kaipingyang.github.io/codeagent/reference/staged_r_tool.md)
(tool `StagedR`) is a restricted RunR: the model runs its code on
simulated data (`stage = "sim"`, it sees the output), then the same code
on the real data (`stage = "real"`, the user sees the result, the model
only learns whether it worked). The host runs the code:

``` r

tool <- staged_r_tool(
  run_sim  = function(code) my_worker_run(code, data = "simulated"),
  run_real = function(code) my_worker_run(code, data = "real"))
```

### Instructions and system prompt

Instruction files follow Claude Code: with `setting_sources` including
`"project"`, `CLAUDE.md`, `.claude/CLAUDE.md`, `btw.md`, `AGENTS.md`,
`llms.txt` and every `.claude/rules/**/*.md` (and `.codeagent/rules/`)
from the working directory upwards (stop with `claude_md_root =`);
`"user"` adds `~/.claude/CLAUDE.md`, `~/.codeagent/CLAUDE.md`,
`~/.claude/rules/` and `~/.codeagent/rules/`. Skills are found in
`.claude/skills/`, `.codex/skills/` and `.codeagent/skills/` (project;
the last wins a same-named skill) and `~/.codeagent/skills/` (user),
besides btw’s directories. Rules with a `paths:` frontmatter field are
scoped to files and not loaded yet; YAML frontmatter of rules and of
`btw.md` stays out of the prompt.

A host can name its rule files as it names its skills: `rule_files =`
takes rules directories, project roots or single `.md` files, or
[`rule_source()`](https://kaipingyang.github.io/codeagent/reference/rule_source.md)
entries that select rules by name or by their frontmatter; they replace
the discovered rule files (`FALSE`: none). The files keep the default
format.

``` r

codeagent_client(chat, rule_files = list(
  rule_source("agent/rules", select = function(meta, name) identical(meta$status, "confirmed"))
))
```

`system_prompt =` has the shape of the Claude Agent SDK option and is
separate from the instruction files, which are added either way:

``` r

codeagent_client(chat)                                              # codeagent's prompt
codeagent_client(chat, system_prompt = system_prompt_preset(append = "Answer in Chinese."))
codeagent_client(chat, system_prompt = "You are a support agent for ...")  # replace it
codeagent_client(chat, system_prompt = system_prompt_file("agent/prompt.md"))
```

Per-turn context – date/time, working directory, memories, live canvas
components, background-agent results and context an `on_user_prompt` /
UserPromptSubmit hook adds – is sent in a `<system-reminder>` as its own
text part of the user’s message (an
[`ellmer::ContentText`](https://ellmer.tidyverse.org/reference/Content.html)
after the user’s text; before it with `context_first = TRUE`), never
joined to the user’s words. A turn’s user text without that context is
what titles, the session list, replay and exports show; sessions written
before keep the reminder joined to the text and are stripped the same
way.

### Multi-agent teams

``` r

# Work-stealing over a shared SQLite board
team_coordinate(c("task 1", "task 2", "task 3"))

# LLM-lead coordinator: decomposes goal into DAG, runs team, re-plans
team_lead("Review the parser and report prioritized findings", max_rounds = 3)
```

### MCP server

``` r

codeagent_mcp_server() # session_tools = FALSE by default
# Claude Desktop config:
# {"mcpServers": {"codeagent": {"command": "Rscript",
#   "args": ["-e", "codeagent::codeagent_mcp_server(session_tools = FALSE)"]}}}
```

MCP client and server entry points require `mcptools >= 1.0.2.9000`.
Session tools must be explicitly enabled and are rejected for
non-loopback HTTP transports; stdio and the default loopback HTTP
configuration keep them disabled.

### Shiny app

``` r

# Single-user / interactive convenience:
codeagent_app(
  client,
  ui_layout     = "classic",   # default; or "page_chat" / "dsh"
  theme         = "default",   # default | ios | aurora | dsh | flatly | darkly | glass
  pinned_skills = c("plan", "compact")
)

# iOS grouped canvas with white cards, shared by classic and page_chat:
codeagent_app(client, ui_layout = "page_chat", theme = "ios")

# Aurora uses ambient blue-indigo-purple light, selective frosted navigation,
# and high-opacity content surfaces for dense chat, code, tools, and tables:
codeagent_app(client, ui_layout = "page_chat", theme = "aurora")

# dsh: flat layered surfaces after the DeepSeek Harness Web UI design system
# (0.5px hairlines, role-based radii, bubble-free replies, approval cards seated
# where the composer is). Not affiliated with DeepSeek; no DeepSeek branding:
# ui_layout = "dsh": conversation history in the left column, permission
# mode and model in the composer, Settings in a dialog (any theme).
codeagent_app(client, ui_layout = "dsh", theme = "dsh")

# Liquid Glass is the optional pinned shinyglass package (>= 0.5.0), which also
# styles shinychat and follows dark mode itself; codeagent adds no rules:
pak::pak("ericrayanderson/shinyglass@f55232ab370214f0d40d11ab3bd06c34deccc89d")
liquid_theme <- codeagent_theme(
  "glass", preset = "auto", intensity = 0.45,
  tint = TRUE, specular = TRUE
)
codeagent_app(client, ui_layout = "page_chat", theme = liquid_theme)

# Customize the same official shinychat/bslib theme foundation:
ios_theme <- codeagent_theme(
  "ios",
  primary = "#0057d9",
  `shiny-chat-page-canvas-bg` = "#ffffff"
)
codeagent_app(client, ui_layout = "page_chat", theme = ios_theme)

# Arbitrary bslib/page_chat themes also pass through unchanged:
codeagent_app(client, theme = shinychat::page_chat_theme(primary = "#0057d9"))

# Visual theme gallery:
# https://kaipingyang.github.io/codeagent/articles/shiny-themes.html

# Preview any built-in theme/layout from the repository:
# Rscript inst/examples/run_theme_preview.R --list
# Rscript inst/examples/run_theme_preview.R aurora page_chat
# Rscript inst/examples/run_theme_preview.R ios classic

# Runnable example:
# Rscript inst/examples/run_page_chat.R

# Multi-user deployment: create mutable client/chat state per Shiny session.
codeagent_app(client_factory = function(session) {
  codeagent_client(ellmer::chat_openai_compatible(
    base_url = Sys.getenv("CODEAGENT_BASE_URL"),
    model = Sys.getenv("CODEAGENT_MODEL"),
    credentials = function() Sys.getenv("CODEAGENT_API_KEY")))
})
```

Shiny model controls only perform verified name-only switches that keep
the captured Chat identity. A provider, endpoint, credentials, params,
or API-args change is rejected with guidance to start a new session/app;
the CLI/R
[`switch_model()`](https://kaipingyang.github.io/codeagent/reference/switch_model.md)
API can safely take the rebuilding Route B.

Tool-group changes in the Settings panel are atomic: deselected btw
groups are actually removed while core, MCP, skill, and separately owned
tools are retained; the Agent checkbox controls the single foreground
Agent owner. Permission or tool-group changes are rejected while a
response is streaming, and a failed refresh restores the previous tool
snapshot before input is re-enabled.

[`codeagent_stream_async()`](https://kaipingyang.github.io/codeagent/reference/codeagent_stream_async.md)
uses a shared, small coroutine that awaits one callback-driven stream
completion. Event dispatch and finalization stay outside its generated
state machine, and text is assembled from chunks rather than repeatedly
copying the full reply. Iterator cleanup is awaited before releasing
async-turn ownership, including when a text callback throws. This
reduces per-turn compilation overhead without disabling R JIT or Shiny
deep-stack tracing. Data Shield and enabled web citations still buffer
output until their existing final scan/render step; they are not
bypassed for speed. It does not remove ellmer’s internal per-fragment
coroutine overhead in high-rate streams.

Tool results have three deliberately separate channels: the model
receives the portable text `value`; any UI can consume the versioned
`extra$codeagent$artifact` (`schema = "codeagent.tool-artifact"`,
`version = 1`); and shinychat receives its official
`tool_result_display()` adapter in `extra$display`, including compact
labels/value previews and framed rich cards. Successful tool cards start
collapsed regardless of output length; error cards start expanded so
failures remain immediately visible.

The same renderer serves both surfaces through
`render_artifact(artifact, mode=)`. In the chat bubble it renders in
`"bubble"` mode, which omits the frame and header that the surrounding
shinychat tool card already draws and keeps only the copy action; the
right Output workspace uses `"panel"` mode for the full standalone card.
Code blocks are emitted as `<pre><code class="hljs ...">` so their
background, foreground and light/dark pair come from shinychat’s own
stylesheet rather than a second theme maintained here. See the
[tool-result artifact
guide](https://kaipingyang.github.io/codeagent/articles/tool-artifacts.html)
for the v1 schema, version negotiation, trust boundary, and migration
checklist. The streaming `on_tool_result` event exposes all three as
`artifact`, `display`, and `value`. A non-shinychat host should prefer
the artifact, ignore the display adapter, and fall back to the value
when it does not support that artifact version or kind:

``` r

on_tool_result <- function(event) {
  artifact <- tool_result_artifact(event)  # NULL if v1 is unsupported/invalid
  if (!is.null(artifact) && artifact$kind == "table") {
    render_my_table(artifact$payload)
  } else {
    render_plain_text(tool_result_value(event))
  }
}
```

`ui_layout = "page_chat"` uses shinychat’s single-root page,
`page_chat_theme()` baseline, a persistent global dark-mode/Workspace
toolbar, and resizable drawer without transferring streaming,
permission, session, or Data Shield ownership to
[`shinychat::chat_server()`](https://posit-dev.github.io/shinychat/r/reference/chat_app.html).
The main chat explicitly fills 100% of its available main column (which
still shrinks for the sidebar/drawer), while classic keeps shinychat’s
embedded-chat width and disables the unused native drawer/history
presentation. Tool results and file selection open the page_chat drawer;
its Workspace control uses the official `toolbar_input_button()` and
drawer toggle API. Files can stage the selected file in the composer
through `chat_attachment()` plus `update_chat_user_input()`. Skill turns
use `ContentSlashCommand` after safety scanning and reminder injection,
so the model receives the expanded skill prompt while replay shows the
original `/skill args`. Legacy session cards are migrated only on a
presentation copy, so provider-facing values and tool request/result IDs
remain unchanged. The fresh session greeting is persistent across
New/Delete, is reset with `chat_clear(greeting = TRUE)`, and is not
duplicated when history is restored; `codeagent_app(greeting=)` remains
a composer-prefill API.

#### Embedding codeagent in your own Shiny app

[`codeagent_app()`](https://kaipingyang.github.io/codeagent/reference/codeagent_app.md)
is a complete app. When the host already has its own page – its own
panels and its own tools – use the same engine through
[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md):
streaming with per-turn compaction, stop / ESC interrupt, `/skill`
commands, hooks, token budget and per-turn session saving; the approval
and question bar (`AskUserQuestion`, `AskUserForm`); the generative UI
canvas; and Data Shield.
[`codeagent_app()`](https://kaipingyang.github.io/codeagent/reference/codeagent_app.md)
runs on the same session core.

``` r

ui <- bslib::page_sidebar(
  sidebar = bslib::sidebar(width = 420, codeagent_chat_ui(greeting = "Hi! Ask me ...")),   # the chat fills the sidebar
  codeagent_canvas_ui(),                     # optional: only with `canvas =`
  codeagent_head_assets()                    # needs codeagent_server(): it keeps the message box locked until ready
)
server <- function(input, output, session) {
  client <- codeagent_client(
    my_chat$clone(), cwd = "app/agent", register_tools = FALSE,
    tools = c("Read", "Glob", "use_skill", "interact", "genui"),  # "genui" for the canvas
    setting_sources = "project")   # app/agent/CLAUDE.md only, never ~/.claude/
  codeagent_server(input, output, session, client,
                   tools = list(my_lookup_tool), tool_meta = list(my_lookup_tool = "read"),
                   canvas = canvas_options())
}
```

[`codeagent_chat_ui()`](https://kaipingyang.github.io/codeagent/reference/codeagent_chat_ui.md)
also takes `empty_layout = "center"` (while the conversation is empty,
the greeting and the input sit together in the middle of the chat; from
the first message on the input is at the bottom), `empty_below =` (UI
under the input only while the conversation is empty, e.g. starter
suggestions: elements with class `suggestion` are sent when clicked) and
`voice = TRUE` (a microphone button that adds what the browser’s speech
recognition hears to the input, without sending it; Chrome and Edge send
the audio to their vendor’s recognition service, and browsers without
speech recognition do not show the button).

The chat id is fixed to `"chat"`. Build the client per Shiny session
with `register_tools = FALSE`: tools are registered after the first
flush, once the UI’s approval / question callbacks exist. Host tools get
a declared capability, codeagent’s result normalization (a structured
`ContentToolResult` value is sent as one JSON string) and the permission
gate / Data Shield.

Conversation history, two ways. **shinychat’s history selector**: pass
`history = shinychat::history_options(...)` to
[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md)
(and `greeting =` with the greeting you gave the UI) and
`history = TRUE` to
[`codeagent_chat_ui()`](https://kaipingyang.github.io/codeagent/reference/codeagent_chat_ui.md).
Users list, open, start, rename and delete their conversations in the
chat itself, edit an earlier message or retry a failed / stopped reply
(each makes a branch they can switch between), and a reload reopens the
conversation. codeagent’s own turn loop drives shinychat’s history the
way `chat_server()` does (shinychat 0.5.1.9000 or later). The browser
only gets what the user saw – the Data Shield output gate applied, tool
cards with gated arguments, no injected `<system-reminder>`. **The store
holds more**, like codeagent’s own session log: the model context each
exchange ended with (raw replies before the output gate, thinking, the
injected reminders with working directory, memories and `on_user_prompt`
context, tool results, the system prompt). That is what lets opening,
editing and retrying continue from the right context; keep the store
server-side, where the session log may live. Typed messages (and the
title) are stored as the Data Shield input gate let them through: a
message with subject identifiers, or one the gate blocked, as a
placeholder; a pasted table the user has not confirmed sending as a
placeholder; other protected values as the redacted text the model got.
Without a shield they are stored as typed. codeagent’s session id and
the canvas are saved with every exchange. With a Data Shield
`title = "auto"` is turned off (a model-written title would be shown
ungated) and the title is the first user message; a host title
`function(recorded_turns)` is kept with or without a shield and receives
the turns without the injected `<system-reminder>` blocks, so a title
built from the first user message (e.g. `"<study> | <first message>"`)
is the user’s words. Under a shield the title it returns passes the
output gate; if the gate would change it, the title is the first user
message. Without a shield, an `"auto"` title is written by the model
from the first exchange as recorded. When the last reply did not finish
(the R process died mid-reply), shinychat refuses a typed message there;
codeagent shows “The last reply did not finish. Retry or edit your last
message to continue.” above the composer until Retry, Edit or New chat.
`codeagent_chat_ui(history = FALSE)` (the default) never waits for a
history owner;
[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md)
without a shinychat history also releases a UI built with
`history = TRUE`.

``` r

codeagent_chat_ui(greeting = "Hi!", history = TRUE)
codeagent_server(input, output, session, client,
  history = shinychat::history_options(
    restore_mode = "none", scope = function(session) session$user,
    store = shinychat::FileConversationStore$new(dir = "/shared/app/history")),
  greeting = "Hi!")
```

That is the setup for a **deployed app**: shinychat keeps its records in
the store you choose. A host that calls
[`shinychat::chat_server()`](https://posit-dev.github.io/shinychat/r/reference/chat_app.html)
itself can give its store the same protections with
`codeagent_history_store(store, data_shield =)`: stored user messages
filtered by the Data Shield as above, values that cannot be read back
taken out of recorded turns, and a schema-1 conversation backed up to
`v1_backup/` before shinychat rewrites it as schema 2.
`codeagent_history_restore_v1(dir)` puts those backups back (stop the
app first; `dry_run = TRUE` only reports) for a rollback to an older
shinychat. For **personal use**, `codeagent_history_options(cwd)` gives
the same history selector with a `FileConversationStore` under
codeagent’s project directory
(`<CODEAGENT_HOME>/projects/<project>/history/`), conversations
partitioned by user and titled by their first message (no extra model
call). `codeagent_app(ui_layout = "dsh")` uses it. Its `max_store_mb`
defaults to `NULL` (no limit). Conversations saved by earlier codeagent
versions through the session-log store are not listed there; they remain
in the session log
([`list_sessions()`](https://kaipingyang.github.io/codeagent/reference/list_sessions.md),
`codeagent run --resume`). If the R process dies mid-turn, the
conversation reopens usable: a finished but unsettled reply normally, an
interrupted one as failed with Retry once it is older than `stale_after`
seconds (`codeagent_history_options(stale_after =)`, or
`options(codeagent.history_stale_after =)` for any store; default 600).

**codeagent’s own list**: put
[`codeagent_sessions_ui()`](https://kaipingyang.github.io/codeagent/reference/codeagent_sessions_ui.md)
in the page (a sidebar, an accordion) and pass `history = "codeagent"`
to
[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md).
Users see their earlier conversations (newest first, by the first
message), restore one with a click – tool cards and the canvas included
– or start a new one; the page always opens on a new conversation and
keeps the host’s greeting. Conversations are saved per turn under
`CODEAGENT_HOME`, keyed by the client’s `cwd`: give each user a fixed
`cwd` (not a temp dir) so the list survives an app restart and holds
only that user’s conversations.

Session files are append-only logs (format version 2): each new turn is
one entry with its display text and its lossless record, chained by
`uuid` / `parentUuid`. When compaction, `/rewind` or `/clear` changes
the context, a `compact_boundary` entry with a snapshot of the new
context is appended (`parentUuid: null`, `logicalParentUuid` to the
entry before it) – the same shape as Claude Code’s public session log.
The model resumes from the last boundary on; a restored conversation
still shows every earlier turn, with a note where the context was
compacted. Version 1 files are read as before and migrated on their next
save.

Workspace tabs: put
[`codeagent_workspace_ui()`](https://kaipingyang.github.io/codeagent/reference/codeagent_workspace_ui.md)
where results should show and pass
`workspace = workspace_options(kinds = ...)` to
[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md).
Each opened thing gets its own tab, keyed by `(kind, content_id)` –
opening it again only focuses it. Built-in kinds are `result` (opening a
tool card in the chat opens it) and `file`; declare your own with
`codeagent_workspace_kind(kind, render, title, pinned)`. Tabs can be
closed (also with a middle click), closed except one, or pinned from the
right-click menu; past `max_tabs` the least recently viewed tab closes.
A tab’s content renders once and stays mounted while hidden, so an
iframe does not reload. The layout is saved with the conversation (a
`workspace-state` entry in the session log) and comes back when it is
opened.

``` r

tfl <- codeagent_workspace_kind("tfl",
  render = function(id, session) htmltools::tags$iframe(src = paste0("out/", id, ".html")),
  title  = function(id) id)
srv <- codeagent_server(input, output, session, client,
  workspace = workspace_options(kinds = list(tfl), max_tabs = 12))
srv$ws$open("tfl", "t_dm")    # from the host's own code
```

`codeagent_workspace_toggle_ui("ca_ws")`, placed after a
[`bslib::layout_sidebar()`](https://rstudio.github.io/bslib/reference/sidebar.html)
with the chat in the sidebar and the workspace in the main area, shows
or hides the workspace beside the chat (a “Hide” button at the right of
the tab strip, this button in the chat’s corner to bring it back;
opening a tool card brings it back on its tab). Layouts narrower than
`narrow` px (default 840) show the chat alone and open the workspace as
a drawer.

`codeagent_app(ui_layout = "dsh")` uses the same workspace in its
drawer.

Permission mode switch:
`codeagent_mode_ui(c("Ask before changes" = "default", "Run without asking" = "bypass"))`
in the page and the same `modes =` in
[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md).
The approval bar also offers “Always allow” (this tool) (for the rest of
the session). `on_tool_open = function(result)` is called when the user
opens a tool card in the chat (live or restored), with that card’s
result, so the host can show it in its own panel. Pass
`themes = list(default = bslib::bs_theme(version = 5), dsh = "dsh")`
with
[`codeagent_theme_ui()`](https://kaipingyang.github.io/codeagent/reference/codeagent_theme_ui.md)
in the page to let the user switch the page’s look while the session
runs (structure, chat and tabs stay); `on_theme = function(name)` lets
the host remember it. A host tool that knows what to ask can show the
AskUserForm card itself with `codeagent_ask_form(title, fields)` (same
field types, e.g. a `grouping` field with the arms from the data) and
continue from the promised `list(submitted, values)`. A long-running
host tool can report its progress with `codeagent_progress(label)`: call
it when the tool starts and use the handle’s `update(step, typical =)`
and `done()`; the chat shows one line per running tool above the input
(step, seconds elapsed, usual duration), after 3 seconds and until the
turn ends. `on_restore = function(chat)` lets the host refresh its own
panels when a saved conversation is opened.
`on_user_prompt = function(text)` runs before each turn reaches the
model and may add context to it or block it (the host side of the
`UserPromptSubmit` hook). When the context is still being prepared it
may return a promise of the text instead: the first model request waits
for it at most `prompt_wait` seconds (default 30) and goes on without it
after that. A promise can only add context, not block the turn. With
`context_first = TRUE` that context goes before the date/time reminder
and the user’s text, so a context that is the same in every conversation
(what the project contains) is cached by the provider across
conversations.

`AskUserQuestion` asks one question (`question`, optional `choices`) or,
like Claude Code’s public tool, 1-4 questions at once (`questions`: each
with a short `header`, 2-4 `options` with `label` and `description`, and
`multiSelect`); the user can always answer “Other” with their own text.
The answers come back as `"question"="answer"` pairs.

`AskUserForm` collects or confirms several values at once: the model
sends a title and fields (`text`, `textarea`, `number`, `select`,
`multiselect`, `checkbox`, `date`, `grouping`, with `default`,
`required`, `help`), the form opens in the chat’s interaction area, and
the tool returns `{"submitted": true|false, "values": {...}}`. A
`grouping` field puts each of its `choices` (e.g. treatment arms) into a
group the user names; its value is `{group: [choices]}` and its
`default` presets groups as `"Group A: x, y; Group B: z"`. Fields may
also carry `placeholder`, `min`/`max`/`step`, `allow_other` (type a
value not in `choices`), `search` (a type-to-filter box on a select /
multiselect; on by default past 7 choices), `pattern` + `pattern_hint`,
and `section` (a group heading). The form lays itself out to the
available width – short fields side by side, long text and lists across
– and a refused submit says why next to the buttons and marks the
fields.

How the fields are drawn is the host’s choice, `form_widgets =` on
[`codeagent_app()`](https://kaipingyang.github.io/codeagent/reference/codeagent_app.md)
/
[`codeagent_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_server.md):
Shiny’s own controls by default, built-in presets `"shiny.element"` and
`"shinyWidgets"` in priority order, your own presets (a named list of
type -\> `function(id, label, value, choices, field)`), or one type at a
time:

``` r

codeagent_app(client, form_widgets = "shiny.element")
codeagent_app(client, form_widgets = list("shiny.element", date = shinyWidgets::airDatepickerInput))
```

A widget returns its value as `input[[id]]` in the shape of Shiny’s
control for that type, so validation and the tool result do not depend
on it.

### Generative UI canvas

In
[`codeagent_app()`](https://kaipingyang.github.io/codeagent/reference/codeagent_app.md)
the model can draw on a **Canvas** tab in the Output workspace with
every component shinygenui provides: value boxes, sortable tables,
scatter plots and histograms built from data frames in the R session,
plain markdown notes, and `card_row` containers that group components
side by side (nested at most two levels). Components come from
[shinygenui](https://github.com/nanxstats/shinygenui) (optional; install
it with `pak::pak(c("nanxstats/shinygenui", "ggplot2", "DT"))`), but
codeagent keeps the chat, the system prompt, the streaming, the
permission gate, Data Shield and the session: only shinygenui’s pure
functions are used, never `genui_server()`.

``` r

# Per-session apps (bare Chat or client_factory): on by default when installed.
codeagent_app(ellmer::chat_openai_compatible(...))

# A pre-built client shared by the app gets a canvas only when asked for by name.
client <- codeagent_client(chat, tools = c("files", "shell", "genui"))
codeagent_app(client)

# Turn it off.
codeagent_client(chat, disallowed_tools = "genui")
```

Choose the components with
[`canvas_options()`](https://kaipingyang.github.io/codeagent/reference/canvas_options.md)
– any subset of shinygenui’s own, plus your own built from any Shiny
output or htmlwidget:

``` r

boxplot_card <- canvas_component_output(
  "boxplot", "Box plot of a numeric column by group.",
  args = list(y = ellmer::type_string("Numeric column."),
              by = ellmer::type_string("Grouping column.")),
  output = shiny::plotOutput,
  render = function(args, data) shiny::renderPlot(
    boxplot(reformulate(args$by, args$y), data = data())))

map_card <- canvas_component_widget(
  "map", "Map of points with lat/lng columns.",
  args = list(lat = ellmer::type_string(), lng = ellmer::type_string()),
  widget = function(args, data)
    leaflet::addMarkers(leaflet::addTiles(leaflet::leaflet(data)),
                        lat = data[[args$lat]], lng = data[[args$lng]]))

codeagent_app(chat, canvas = canvas_options(
  components = list(boxplot_card, map_card),
  starter    = c("data_table", "card_row"),   # TRUE (all), FALSE, or names
  csp        = FALSE))  # the map loads tiles from another origin
```

A runnable walkthrough – sample data, a base-graphics and a plotly host
component, suggested prompts – is in
`inst/examples/demo_10_genui_canvas.R`
(`Rscript inst/examples/demo_10_genui_canvas.R`).

Your components are trusted code: codeagent registers them as read-only
canvas tools behind the permission gate and runs them through the same
executor, Data Shield scanning and strict restore, and leaves what they
render to you. Two switches loosen the defaults when your components
need it: `csp` (`TRUE`, `FALSE` or your own policy string; the default
allows images, media and frames from the app itself only, and it applies
to the whole host page) and `validate_text` (set `FALSE` when the model
must pass URLs to a component).

The model calls one tool per component
(`canvas_histogram(dataset = "mtcars", column = "mpg")`,
`canvas_card_row(title = "Engine")`, then children with
`parent_id = "c1"`) plus `canvas_update` / `canvas_remove` /
`canvas_clear` / `canvas_state` / `canvas_refresh`. A component is
admitted only if every argument type is one shinygenui re-validates
completely on replay. Every call is checked before anything reaches the
browser: the central gate (canvas tools are `read`), Data Shield
argument scrubbing, shinygenui’s own argument and column validation
against the real data, a canvas-output check that rejects markup, links,
URL schemes and control characters, and quotas (changes per turn, live
components, history length, argument size). Rejections come back as tool
errors that tell the model what to fix. Create and update are
transactional: a component whose server fails is removed again, and a
failed update restores the previous arguments. Each mount runs in its
own Shiny module scope, destroyed with `session$destroy()` on removal,
so observers do not outlive their component.

The canvas is saved in the same session file write as the conversation
and restored with it (New, Delete, load, auto-continue, fork). Restore
is strict: every saved change is replayed through validation, bound to
the tool request that made it, and checked against the component catalog
– names, argument types, the components’ ui/server/check implementations
and the shinygenui version – so anything that no longer fits, including
an upgraded component implementation, leaves an empty canvas and a
notice rather than a partial one. `/rewind` and `/clear` roll the canvas
back together with the turns they remove, and a cancelled turn accepts
no further canvas changes. The per-turn reminder lists live component
ids, so they survive compaction. Components show their data as it was
when drawn: after a turn that changed a data frame a component shows,
the component carries a “Data changed” badge and the reminder tells the
model, which can call `canvas_refresh`; the Canvas tab’s **Refresh
data** button does the same for the user. Restoring a session whose data
has changed since the save draws the current data and says so. Plots
follow dark mode. When the canvas is available the page carries a
Content Security Policy that blocks images, media, frames and plugins
from other origins. A pre-built client opened in two browser sessions
disables its canvas rather than share it.

## Configuration reference

Precedence (low → high): package defaults → trusted user settings →
non-sensitive `.codeagent/settings.json` values → environment variables.
Project settings cannot select credentials or endpoints, mutate the
process environment, weaken permissions/sandbox policy, install
hooks/MCP, or expand the tool set. Put those settings in the user config
outside the repository or pass them explicitly to
[`codeagent_client()`](https://kaipingyang.github.io/codeagent/reference/codeagent_client.md).
Project JSON uses a strict non-security allowlist and is ignored as a
whole when duplicate top-level keys are present.

``` json
{
  "provider": "openai_compatible",
  "model": "main",
  "env": {
    "CODEAGENT_BASE_URL": "https://YOUR-WORKSPACE/serving-endpoints",
    "CODEAGENT_MODEL":       "your-main-endpoint",
    "CODEAGENT_HEAVY_MODEL": "your-heavy-endpoint",
    "CODEAGENT_FAST_MODEL":  "your-fast-endpoint"
  },
  "permissions": {
    "allow": [],
    "deny":  [],
    "ask":   [],
    "defaultMode": "default"
  },
  "effortLevel": "high",
  "hooks": {}
}
```

> **API key:** keep `CODEAGENT_API_KEY` in `~/.Renviron`, not in
> `settings.json`.

## Supported providers

| Provider                                       | `"provider"` value    |
|------------------------------------------------|-----------------------|
| OpenAI-compatible (Databricks, Azure, vLLM, …) | `"openai_compatible"` |
| Anthropic                                      | `"anthropic"`         |
| OpenAI                                         | `"openai"`            |
| Google Gemini                                  | `"google_gemini"`     |
| Ollama                                         | `"ollama"`            |
| Posit AI                                       | `"posit"`             |
| AWS Bedrock                                    | `"aws_bedrock"`       |
| Azure OpenAI                                   | `"azure_openai"`      |

## Related

- [ellmer](https://ellmer.tidyverse.org) — LLM client for R
- [btw](https://btw.posit.co) — R-environment tools for LLMs
- [shinychat](https://posit-dev.github.io/shinychat/) — Chat UI
  components

## License

MIT
