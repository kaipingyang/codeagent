# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working
with code in this repository.

## Project

`codeagent` is an R package — an R-native implementation of Claude Code
CLI capabilities (harness layer), built on `ellmer` + `btw`. It does
**not** wrap the Claude Code CLI subprocess; it reimplements the agent
loop, tools, permissions, compaction, skill system, and Shiny UI from
scratch.

**Reference docs:** `.claude/docs/` contains learning materials. Read
before touching a subsystem.

| File | When to read |
|----|----|
| `ellmer-package.md` | Core Chat API, tool(), type\_\*(), ContentToolResult, S7 internals |
| `ellmer-tool-calling.md` | tool(), type\_\*(), `ContentToolResult` `extra$codeagent$artifact` / `extra$display`, tool_annotations(), on_tool_request/result, stream=“content” |
| `btw-package.md` | btw 1.2.1 overview, client config, skill system |
| `btw-tools.md` | btw 工具组完整参考（10组 + skill系统 + btw_app设计） |
| `shinychat.md` | chat_append(), tool cards, \_intent display, `ContentToolResult` `extra$display` |
| `bslib-shinychat-layout.md` | `chat_ui(fill=TRUE)`、`page_fillable()`、`layout_sidebar()`、`sidebar(fillable=TRUE)` 的真实约束；先读再改聊天布局 |
| `bslib-toolbar-toast.md` | `toolbar()` / `toolbar_input_button()` / `toast()` 在本项目中的推荐用法 |
| `bslib-toast-vs-notification.md` | [`bslib::show_toast()`](https://rstudio.github.io/bslib/reference/show_toast.html) 与 [`shiny::showNotification()`](https://rdrr.io/pkg/shiny/man/showNotification.html) 的选型结论 |
| `shinyAssistantUI-grouping.md` | slash command / action item 的固定 6 分组：`Context` / `Model` / `Customize` / `Slash Commands` / `Settings` / `Support` |
| `btw-package.md` | btw 1.2.1 complete reference: skill system, CLI, agent tools, MCP |
| `shiny-extended-task.md` | ExtendedTask + coro::async streaming pattern used in ui.R |
| `promises-async-r.md` | promises, await(), async/await patterns in Shiny |
| `claude-code-cli-architecture.md` | Claude Code CLI design: compaction, tools, permissions, sessions |

------------------------------------------------------------------------

## Development Rules

**安全铁律 — 绝不提交/推送/打印敏感数据：** 真实 API key / token /
密码，以及具体基础设施端点 （真实
`base_url`、Databricks/serving-endpoint 主机、workspace ID/host 如
`adb-<id>.azuredatabricks.net`、 内网 hostname/IP）**绝不能**出现在被
git 跟踪的文件（源码/测试/示例/文档/模板）里。示例一律用占位符
（`YOUR-WORKSPACE.cloud.databricks.net`、`sk-...`、`<workspace-id>`），真实值只放
`.Renviron`/keyring （git 忽略）。`git add/commit/push` 前扫描
diff（`git diff --cached | grep -iE 'api[_-]?key|token|secret|sk-|ghp_|dapi|azuredatabricks\.net|serving-endpoints'`）；
打印 remote URL 时用 `sed -E 's#//[^@]*@#//***@#g'` 掩码，**绝不回显完整
token**。详见 skill `no-secrets`。

**内部模型名同视为敏感标识（token 是绝对底线，模型名/endpoint
次之但仍规避）：** 公司内部模型代号 （私有 serving-endpoint 名，非公开
OpenAI/Anthropic 模型名）**不得**硬编码进被 git 跟踪的文件或 commit
message。 example/demo/测试里模型一律
`Sys.getenv("CODEAGENT_MODEL", "<通用占位>")`，默认值用通用公开名
（`gpt-4.1`/`gpt-4o-mini`），绝不写真实内部代号。commit message
也不提内部模型名。 运行时产物 `.shinychat/` 会话记录会记真实 model
名——保持 git/Rbuild 忽略，别提交。 **注**：token
全历史零泄露是硬底线；模型名/endpoint 若历史已泄（当前 HEAD
已清）可接受不改历史，往后规避即可。

**知识产权铁律 — 对齐是”对标公开接口/行为”，绝不是”复刻源码”：**
codeagent 的设计参考对象是 Claude Code 和 Claude Agent
SDK，对齐**只**针对它们的**公开接口 / 公开文档 / 公开可观察行为** （如
hook 事件名 `UserPromptSubmit`/`PreToolUse`、公开字段契约
`block`/`additionalContext`、SDK `__init__.py`
导出的公开类型）——这些是官方要求用户在配置里书写的接口契约，复刻接口名/契约不构成侵权
（接口对标，非实现照搬）。**绝不**在代码、注释、commit
message、plan、对话、文档里出现”读/复刻/移植 Claude Code
**源码**”、“反编译/逆向”、“基于源码学习/确认其实现”这类措辞——即使实际只是学习公开行为，
这类字面也有被解读为”照搬源码”的风险。commit message 与文档一律写”**对标
Claude Code / Claude Agent SDK 公开 hooks 接口 /
公开行为**”，不写”源码”。历史遗留的风险措辞发现即修（如需改历史 commit
message， 留备份分支后 rebase reword，本条已于 2026-08-07 清理一例）。

**命名双向对齐 CC + Claude Agent SDK（含历史漂移备案）：**
本项目最早复刻时**先参考 Claude Agent SDK、 后参考 Claude
Code**，故部分历史命名源自 SDK 而非 CC，可能与 CC
现行事件名不完全一致： - `UserMessage`（旧）= CC 公开事件
`UserPromptSubmit`（对齐后应逐步统一到 CC 名）。 -
`AssistantMessage`：**与 Claude Agent SDK 的公开类型 `AssistantMessage`
同名但语义漂移**——SDK 里它是 一个**消息类型**（`Message`
家族），codeagent 里却把它当成一个 **hook 事件**用；CC 的 `HOOK_EVENTS`
里**没有**这个事件（“模型输出后”CC 用 `Stop` + `last_assistant_message`
字段表达）。因有下游消费方 （`ui_customizations.R`），暂保留不废弃，挂
TODO 待未来评估合并进 `Stop`。 - 新增/改名 hook 事件时，优先对齐 CC
公开事件名；若 CC 无对应而 SDK 有，注明来源与语义层级（事件 vs
消息类型）， 避免再次同名漂移。

**每次改完代码必须重装包并更新 codegraph：**

``` bash
bash tools/install-local.sh   # 停 daemon -> pak::local_install(".") -> codegraph sync
```

这确保 `codeagent chat` /
[`codeagent_app()`](https://kaipingyang.github.io/codeagent/reference/codeagent_app.md)
等用安装版运行的入口点使用最新代码。[`devtools::load_all()`](https://devtools.r-lib.org/reference/load_all.html)
只在当前 R session 里生效，launcher（`--vanilla`）和 CLI
用的是已装的包。codegraph 不会自动同步，手动 sync 后 kiro 的 codegraph
审核才能看到新符号。

⚠️ **先停 CodeGraph daemon，再装包** ——
脚本已经帮你做了，但要知道为什么：

daemon 运行时会在 `.codegraph/daemon.sock` 监听一个 **Unix domain
socket**。 这一个节点同时打破两条打包路径，而且 **`.Rbuildignore`
救不了它们**：

| 工具 | 实际发生的事 |
|----|----|
| `pak::local_install(".")` | `pkgdepends:::download_remote_local()` 用 `file.copy(recursive = TRUE)` **先复制整棵树**，发生在任何 `.Rbuildignore` 过滤之前。[`file.copy()`](https://rdrr.io/r/base/files.html) 复制不了 socket → 返回 `FALSE` → 报误导性的 `Failed to download <pkg> from file:///...`（跟网络、缓存都无关） |
| `R CMD build` | 它 **确实** 枚举到了 `.codegraph`（`dir(include.dirs = TRUE)`），**也确实** 被 `^\.codegraph` 匹配上，然后用 `unlink(recursive = TRUE, force = TRUE)` 删 —— 而该调用在含 socket 的目录上 **返回 1（失败）**，返回值又没人检查，于是 `.codegraph/` 静默地活进了 tarball |

隔离最小包 A/B 实验（同一棵树，只差一个 socket）：

``` text
有 socket → pak 失败；tarball 里有 bpkg/.codegraph/ 与 .../daemon.sock/
无 socket → pak 成功；tarball 只剩 5 个预期条目，.codegraph/ 被干净排除
unlink(".codegraph", recursive=TRUE, force=TRUE)  有 socket 时 rc=1，无 socket 时 rc=0
```

**结论：`.Rbuildignore`
写法完全正确，匹配也完全正确；问题在“删不掉”，不在“没匹配”。**
所以不要去改 `.Rbuildignore` 规则，也不要绕路；直接消除 socket 即可。

daemon **只服务 MCP 共享模式**：`codegraph sync` / `explore` 等 CLI
命令不需要它（实测停掉后 仍正常返回结果），MCP 下次连接会自己重建 daemon
或 fallback 到 direct mode，所以停它的代价很小。 想彻底不要 daemon：在
shell 里设 `CODEGRAPH_NO_DAEMON=1`（官方 opt-out，MCP 走 direct mode）。

> **测试无误 = 要装到本地才算数。** 每次改完代码、跑完测试后，务必
> `bash tools/install-local.sh` 把**当前版本装到本地**——`load_all()`
> 只在当前 session 生效，真实验证/CLI/launcher 跑的是已安装的包。

**vignette 的每个 chunk 都必须标 `purl = FALSE`：** R CMD check 的
“checking running R code from vignettes” 会用
[`knitr::purl()`](https://rdrr.io/pkg/knitr/man/knit.html) 把 vignette
**tangle** 成 `.R` 再 source。chunk 的 `eval = FALSE` **挡不住
purl，只有 `purl = FALSE` 能挡** —— 没标的 chunk 会被抽出来、脱离 knit
上下文、且没有 attach 包地独立执行，于是
[`codeagent_client()`](https://kaipingyang.github.io/codeagent/reference/codeagent_client.md)
找不到、`Sys.getenv("MY_BASE_URL")` 为空之类直接变成 check ERROR。28 个
vignette 现在全部 tangle 出 0 行可执行代码，
`tests/testthat/test-vignettes.R` 两条测试守着（一条查 chunk
header，一条真的 purl 一遍断言产物无可执行行）。新增 vignette 照着
`permissions.Rmd` 的 ```` ```{r, purl=FALSE} ```` 写。

**新增功能必须同步更新 README.md：** - 新导出函数/新 feature → 在 README
对应 section 补一行 - 重要行为变更 → 更新 README 相应描述 - README 79
commits 不更新已是教训：每次 commit 前检查 README 是否需要同步

**改代码必须同步更新测试和 example：** - 新增/修改函数 → 对应
`tests/testthat/test-*.R` 补测试 - 修改公开 API（签名/行为）→ 对应
`inst/examples/demo_*.R` 或 `test_databricks.R` 更新 - 新功能 → 加进
`inst/examples/test_databricks.R` 的 section -
**新增任何导出函数，必须同时：① 确认是否需接入
[`.register_all_tools()`](https://kaipingyang.github.io/codeagent/reference/dot-register_all_tools.md)/调用链；②
同步写 `test-*.R` 覆盖主路径和降级路径；③ 加进 `_pkgdown.yml` 的
reference 索引（对应 section 补一行）——否则 pkgdown CI 报
`topic missing from index` 挂掉（血泪：`data_shield_ocr_scanner` 漏加致
pkgdown build 失败）。改完跑
[`pkgdown::check_pkgdown()`](https://pkgdown.r-lib.org/reference/check_pkgdown.html)
应 `No problems found`。**

**不要过度设计 —— 只拦该拦的，其余交给开发者：**
先分清”在防谁”。codeagent 只对
**不可信输入**负责：模型输出（及经由模型进来的提示注入）、用户数据外泄（Data
Shield）、工具权限。
**宿主/开发者传入的代码**（自定义工具、画布组件、hooks、主题）是可信代码，codeagent
提供基础设施 （登记、权限检查、Data Shield
自动套用、事务回滚、会话持久化），**不替开发者做决定**：不要求开发者
逐项声明网络来源、数据量上限、依赖版本这类元数据，需要放宽时给**一个整体开关**，不做逐项白名单。
设计新能力前先问：这条限制防的是模型还是开发者？防开发者的，通常不该做。
（来源：2026-10-21 GenUI 组件扩展接口讨论——原方案为每个组件声明
`network`/`max_rows`/`packages` 并合成 CSP，精简为
`canvas_options(csp=, validate_text=)` 两个开关。）

**样式和脚本放文件，不写成 R 字符串：** 主题的额外规则放
`inst/themes/<name>.scss` （纯
CSS，[`codeagent_theme()`](https://kaipingyang.github.io/codeagent/reference/codeagent_theme.md)
用
[`sass::sass_file()`](https://rstudio.github.io/sass/reference/sass_import.html)
和主题一起编译，只随该主题下发）； 应用级 CSS/JS 放 `inst/www/`，用
`tags$link(href=)` / `tags$script(src=)` 引用。不要
`bs_add_rules(theme, "...")`、`paste(c("css..."))`、`tags$style(...)`、
`tags$script(HTML(...))`。这是成熟 Shiny
组件包的通行做法（shinychat：`htmlDependency()` +
`inst/lib/`；shinyglass：`bs_add_rules(theme, sass_file("inst/scss/glass.scss"))`；
bslib/shinyWidgets：`inst/` 下的组件目录 + `htmlDependency()`）。
`tests/testthat/test-app-theme.R` 有一条源码扫描测试守着。

**工具函数用闭包工厂模式：**

``` r

# 正确：外部资源（connection、checker）通过工厂函数捕获
my_tool <- function(con, mode = "bypass") {
  force(con)
  checker <- .make_permission_checker("MyTool", mode, list(), NULL)
  ellmer::tool(
    fun = function(query) {
      if (!checker(list(query = query))) return("[Permission denied]")
      dbGetQuery(con, query)  # con 在闭包里
    },
    description = "...",
    arguments   = list(query = ellmer::type_string("SQL query"))
  )
}
# 参考：BIP_copilot/R/tool_run_sql.R — tool_run_sql(con) 模式
```

------------------------------------------------------------------------

**codeagent 0.2.0 shared release 基线（2026-08-20）：**

共享发布库：`/usrfiles/shared-projects/users/kaiping_yang/Rlibs/codeagent/R-4.4`。发布与E2E必须让该库先于公共site
library。

- `codeagent` 0.2.0（`main@509835f` / tag `v0.2.0`）
- `ellmer` 0.4.2.9000 @ `19be478ebf1a2e5d2db96a8aeaca71592c8d3f26`
- `btw` 1.4.0.9000 @ `d11591b09d9127b05d673e8c96569d2bbae2ec44`
- `shinychat` 0.4.0.9000 @
  `c1654aa2e13c979e52a16edace094d30680fa4dd`（monorepo；安装源为
  `posit-dev/shinychat/pkg-r`）
- `shiny` 1.14.0（shared stable）
- `bslib` 0.11.0（shared stable）
- `mcptools` \>= 1.0.2.9000（所有 MCP client/server 入口的最低安全版本）
- `httr2` 1.3.0（保持稳定版）

**当前个人默认开发环境（2026-12-15）：**

个人库：`/home/kaiping.yang/R/x86_64-pc-linux-gnu-library/4.4`。

- `ellmer` 0.5.2.9000 @ `62038a38bd0bc832af792e36902dcb5fb37046ae`
- `btw` 1.5.1.9000 @ `e7afd8cf36ab7241875b7c81378dbbfb8d47a26b`
- `shinychat` 0.5.1.9000 @
  `df5f782d42db6500f01e0884a470b87fe5937671`（monorepo：`posit-dev/shinychat/pkg-r`）
  - 这是 PR posit-dev/shinychat#503（修 \#496：history 规范化比较 turn
    改用 `serializeJSON()`，抛错的工具调用存成消息）**合并后**的
    shinychat main commit（2026-12-17 合并；含 \#500 公开
    `chat$history$on_ready()`）。
  - 部署到 Posit Connect 的应用从镜像仓库
    `kaipingyang/shinychat-pkg-r-mirror` 安装 shinychat（Connect 的
    packrat 装不了 monorepo
    子目录）；镜像仓库不在本仓库维护范围，不要改它。
- `shiny` 1.16.0.9000 @ `44441410d0ba7898a7131e5b5d381773a53e09e6`
- `bslib` 0.12.0.9000 @ `20b165f78ca479ffdcf5314a959dcf6f5e64ab10`
- `mcptools` 1.0.3.9000 @ `7166d06c94914a2ff3a66ae26cfec6fce9cae7f5`
- `Rapp` 0.4.1.9000 @ `489655f24945042791ddb083d0d5518c4a905d9f`
- `httr2` 1.3.0.9000 @ `ee2888c280f73a8c2f553ca99758db892e95c604`
- `coro` 1.1.0.9000 @
  `a8efdec66ec547e4697c78286135255429c326ae`（修复每次请求的 JIT
  重编译，约 0.9s/请求；CRAN 1.1.0 未含 r-lib/coro#72）

普通R环境直接使用该个人库，不依赖`/tmp`
candidate或硬编码[`.libPaths()`](https://rdrr.io/r/base/libPaths.html)。
上方0.2.0 shared release保持不变，除非另行执行发布promote。当前工作树
`DESCRIPTION`固定全部九个完整SHA；更换任一SHA后必须同步manifest并重新执行
完整testthat、R CMD check以及classic/page_chat真实Chromium gate。

开发版 `Version` 字符串不能唯一标识构建，必须同时核对完整 `RemoteSha`。
价格数据不在启动或模型请求时自动联网刷新。需要时由用户显式调用：

``` r

price_update <- update_model_prices()
price_update$message
```

该调用只刷新 ellmer 的公开价格快照；网络失败保留现有
cache，custom/private endpoint 更新后仍可能无价格。

``` r

# Document + rebuild NAMESPACE
devtools::document()

# Full R CMD check (target: 0 errors, 0 warnings)
devtools::check()

# Load package interactively
devtools::load_all()

# Run all tests (281 pass as of Batch 3)
devtools::test()

# Run a single test file
testthat::test_file("tests/testthat/test-permissions.R")

# New-style one-shot query (recommended)
library(codeagent)
chat   <- ellmer::chat_openai_compatible(base_url=Sys.getenv("CODEAGENT_BASE_URL"),
           model=Sys.getenv("CODEAGENT_MODEL"), credentials=function() Sys.getenv("CODEAGENT_API_KEY"))
client <- codeagent_client(chat, permission_mode = "bypass")
codeagent(client, "List all .R files in R/")

# Launch Shiny app (new style)
codeagent_app(client, theme = "default")

# From codeagent.md config
client <- codeagent_client_config(alias = "gpt41")
codeagent_app(client)
```

**Non-ASCII in source:** R CMD check rejects non-ASCII characters in R
source files. Use `\uXXXX` escapes only inside string literals — **not**
in roxygen `#'` comments.

**`coro::for` inside
[`coro::async`](https://coro.r-lib.org/reference/async.html):** Write
plain `for (x in gen)` — do not qualify as `coro::for`. Do not wrap in
[`tryCatch()`](https://rdrr.io/r/base/conditions.html) inside the loop.

**No `x <- if (...)` inside a
[`coro::async`](https://coro.r-lib.org/reference/async.html) body:**
coro rewrites `if` as control flow and **cannot assign the result of an
`if` expression** (fails with coro `expr_info`: “Can’t assign the result
of a `if` expression”). Assign inside each branch instead
(`if (cond) { x <- a } else { x <- b }`), or compute the value *before*
the async body. Likewise avoid bare `!!!` splicing inside a coro body —
use [`do.call()`](https://rdrr.io/r/base/do.call.html). Also:
[`coro::async()`](https://coro.r-lib.org/reference/async.html) takes a
**literal** anonymous function (it
[`substitute()`](https://rdrr.io/r/base/substitute.html)s the arg), so
you cannot wrap a dynamically-built function with it — return a
[`promises::then()`](https://rstudio.github.io/promises/reference/then.html)
promise from a plain function instead (ellmer’s `invoke_tools_async()`
awaits any returned promise). See
`lessons/2026-07-03-shiny-async-interaction.md` and `R/tools_builtin.R`
`.asyncify_gated_tool()`.

**Streaming latency:** keep `R/stream.R`’s shared
`.run_codeagent_stream` coroutine small. Synchronous dispatch, text
collection, and final/error handling belong in ordinary closures, not in
the generated async state machine. Its `on.exit` balances async-turn
depth even if an error callback throws before the first await. The
coroutine awaits one completion promise; the callback-driven iterator
uses standard promise-domain propagation and awaits asynchronous `close`
in `finally` before releasing the turn. Do not restore per-turn
construction of the large coroutine, or disable JIT/deep-stack tracing
to hide its compilation cost. Shield/citation buffering is a separate
behavior and must retain its output-safety contract.

**[`mirai::mirai_map()`](https://mirai.r-lib.org/reference/mirai_map.html)
常量必须走 `.args`，不能用 `...`：** mirai (\>= 2.x，验证于 2.7.1)
**不会**把 `...` 里的具名参数绑定到 worker 进程 —— worker 里那些参数是
missing，函数报 `argument "x" is missing, with no default`，mirai 返回
`miraiError` 对象而非你的返回值。
正确写法：`mirai_map(items, fn, .args = list(k1 = v1, k2 = v2))`（`.args`
绑定 + 保序）。 另注意
[`is.character()`](https://rdrr.io/r/base/character.html) 对
`miraiError` 返回 **TRUE**，判定 worker 是否失败要用
`inherits(x, "miraiError")` 而非字符串检查。参考 `R/team.R`
[`team_run()`](https://kaipingyang.github.io/codeagent/reference/team_run.md)
与 `R/team_board.R`
[`team_coordinate()`](https://kaipingyang.github.io/codeagent/reference/team_coordinate.md)
的 worker_loop（两处都用 `.args`）。worker 闭包若引用
包内部函数（非导出），把函数的
[`environment()`](https://rdrr.io/r/base/environment.html) 设成
`asNamespace("codeagent")` 即可解析。

**Env vars:** Use `CODEAGENT_BASE_URL`, `CODEAGENT_MODEL`,
`CODEAGENT_API_KEY` (not `OPENAI_*`).

**Shiny layout rule:** Before changing chat/sidebar layout, read
`~/.claude/docs/bslib-shinychat-layout.md`. In particular,
`shinychat::chat_ui(fill = TRUE)` must live inside a truly fillable
parent (for example `bslib::sidebar(fillable = TRUE, ...)`), and extra
wrappers often break sticky-bottom input behavior.

**Shiny component rule:** Prefer
[`bslib::toolbar()`](https://rstudio.github.io/bslib/reference/toolbar.html)
for compact action rows and prefer
[`bslib::show_toast()`](https://rstudio.github.io/bslib/reference/show_toast.html)
over
[`shiny::showNotification()`](https://rdrr.io/pkg/shiny/man/showNotification.html)
for user-facing status feedback. Read
`~/.claude/docs/bslib-toolbar-toast.md` and
`~/.claude/docs/bslib-toast-vs-notification.md` before introducing new
action bars or notifications.

**Shiny state rule:** Use a single
[`shiny::reactiveValues()`](https://rdrr.io/pkg/shiny/man/reactiveValues.html)
for shared session state (see `ui.R` `state <- reactiveValues(...)`). Do
NOT scatter individual `reactiveVal()` objects — consolidate related
reactive state into one `reactiveValues` container. When mutable
cross-module state is needed (e.g. the active client/chat for model
switching), add a slot to the shared `reactiveValues`, not a standalone
`reactiveVal`.

**Shiny promise-in-observer rule (CRITICAL):** Never let a
`promise(...)` call be the **last expression** in an `observeEvent` /
`observe` body. If it is, Shiny treats the observer as an *async
observer* and holds the reactive flush open until the promise settles —
so any UI invalidations triggered inside the observer (e.g. writing
`state$pending_approval`) are never flushed to the browser until the
promise resolves. For “pause and wait for user interaction” patterns:

``` r

# WRONG — flush stalls, UI never updates until promise resolves
observeEvent(input$btn, {
  promise(function(resolve, reject) { state$pending <- list(resolve = resolve) })
})

# CORRECT — assign to throwaway var, end with invisible(NULL)
observeEvent(input$btn, {
  .pr <- promise(function(resolve, reject) { state$pending <- list(resolve = resolve) })
  invisible(NULL)   # observer completes synchronously; UI flushes immediately
})
```

The `resolve` function stored in `state$pending` is called later from an
Allow/Deny observer (which has the correct reactive domain). Never use
[`later::run_now()`](https://later.r-lib.org/reference/run_now.html) to
“pump” the event loop inside a Shiny observer — the reactive graph is
non-reentrant and will block. Never use
[`promises::then()`](https://rstudio.github.io/promises/reference/then.html)
for UI updates in Shiny — `then()` callbacks run in the `later` queue
with NULL reactive domain and cannot write to `reactiveValues`.

**Shiny async tool approval pattern:** For approval/question bars (tool
gate UI in Shiny), use
`chat_ui(footer = tagList(uiOutput("ca_approval_ui"), uiOutput("ca_question_ui")))`
— the `footer=` slot is rendered above the input box. Bars use
`border-top` only (no coloured backgrounds). Reference implementation:
`inst/examples/test_shiny_ask_fn.R`.

------------------------------------------------------------------------

## Architecture

### Entry point / data flow

    User input
      → .preprocess_input()         # detect /skillname
      → load_skill_prompt()         # Level 2 skill load (on demand)
      → agent_loop()                # main agentic turn (was query_loop)
          → .build_system_reminder()  # dynamic per-turn context injection
          → CompactionController$maybe_compact()   # L1-L5
          → ContentReplacementState$maybe_replace()
          → HookRegistry$run_user_message()
          → ellmer Chat$chat() / stream_async(stream="content")
              → tools dispatch (ellmer tool loop)
                  → central gate on `on_tool_request`  # .install_permission_gate:
                      → HookRegistry$run_pre()          #   PreToolUse
                      → .gate_decide(): settings$tools overrides > capabilities >
                        check_permission()              #   7-mode gate; deny -> tool_reject
                      → HookRegistry$run_permission_denied() on deny
                  → tool execution (built mode="bypass"; gate is sole authority)
                  → HookRegistry$run_post() on `on_tool_result`  # PostToolUse
          → verify_fn (optional)    # re-enter if fails
          → HookRegistry$run_assistant_message()
          → save_session()

> **Tool permissions = one central gate** (`R/tools_gate.R`,
> `.install_permission_gate`). All tools (native + btw + Format + MCP)
> are built ungated (`mode="bypass"`) and governed uniformly by ellmer’s
> rejectable `on_tool_request` (sync) / `maybe_on_tool_request_async`
> (Shiny). Fine-grained control via `settings$tools`
> (`sets`/`capabilities`/`overrides`); see README → Tool permission
> control.

### Client object model

``` r

# Step 1: any ellmer Chat (user picks backend)
chat <- ellmer::chat_openai_compatible(...)   # Databricks/Azure
# OR chat <- ellmer::chat_anthropic(...)
# OR chat <- ellmer::chat_ollama(...)

# Step 2: codeagent_client() injects tools + system prompt → CodeagentClient
client <- codeagent_client(chat,
  permission_mode    = "bypass",
  tools              = c("files", "shell", "docs"),  # see Tool selection below
  worktree_isolation = FALSE,
  verify_fn          = NULL
)
# client$chat    — the ellmer Chat
# client$settings — named list with all config

# Step 3: use the client
codeagent(client, "prompt")          # one-shot
agent_loop(user_input, client, ...)  # per-turn (Shiny)
codeagent_app(client, theme="default") # Shiny UI
```

### Tool selection (`tools=` / `disallowed_tools=`)

`tools=` is the single source of truth for *which* tools get registered.
One capability namespace covers codeagent-native groups
(`.CODEAGENT_GROUPS`) and btw groups (`.BTW_GROUPS`) — a group names a
**capability, not an owner**.

| `tools=` value | Meaning |
|----|----|
| `NULL` (default) | register everything (historical behaviour) |
| `FALSE` | register no codeagent tool; tools the host put on the Chat stay |
| `c("files","shell")` | capability groups |
| `c("Read","Bash")` | individual tool names |
| `c("docs","git")` | btw groups — same namespace, no prefix |
| `list("files", my_tool)` | names and `ToolDef` objects mixed |

Five group names exist in both tables, in two distinct shapes:

- **`files`, `web`** — two parallel implementations, selectable with an
  `@` suffix: `files@core` (codeagent’s, any absolute path), `files@btw`
  (btw’s hash-anchored cwd-only Path A), `files@both`. Defaults differ
  on purpose: `files` → `core`, `web` → `both` (both web tools have
  always registered side by side). `files@` feeds the existing
  `settings$file_tools` switch rather than a second mechanism.
- **`run`, `agent`, `skills`** — codeagent owns the capability and
  `.btw_selected_tools()` filters the btw tools out (`RunR` wraps
  `btw_tool_run_r`;
  [`.make_skill_tool()`](https://kaipingyang.github.io/codeagent/reference/dot-make_skill_tool.md)
  replaces `btw_tool_skill`; the Agent owner keeps worktree/async/Data
  Shield semantics). **These three filters are security boundaries, not
  tidying** — `tests/testthat/test-tools-registry.R` pins them.

`disallowed_tools=` carries two meanings in one vector (the Claude Agent
SDK’s public contract): a bare name (tool or group) removes the
definition so the model never sees it; a scoped entry such as
`"Bash(rm *)"` keeps the tool and becomes an ordinary deny rule,
absolute in every mode including `bypass`.

**Building only what can be kept (2026-11-27).** Two builds are skipped
when the spec cannot keep their tools: btw’s tool list
([`btw::btw_tools()`](https://posit-dev.github.io/btw/reference/btw_tools.html),
0.3-0.6 s per session, and its once-per-process GitHub check) runs only
for the btw groups the spec selects, and RunR (~1 s on a process’s first
session) only when `RunR` is selected (`.spec_may_keep()`,
`.spec_btw_groups()`). The subtraction below stays the authority: a skip
can only leave a tool out, never let one in. A test builds each spec
both ways and compares the registered names.

**Implementation shape — selection is a subtraction, applied last.**
[`.register_all_tools()`](https://kaipingyang.github.io/codeagent/reference/dot-register_all_tools.md)
runs every `register_*()` call unchanged and only then calls
`.apply_tool_spec()` / `.apply_disallowed_tools()`. The btw integration
path is therefore untouched and a `NULL` spec is a strict no-op, so the
default cannot regress. The selection also travels in the worker
security snapshot (`tool_config$tools_spec`), so a sub-agent does not
build tools the parent was not given; `allowed_tools` remains the
authority a worker can never exceed.

Unknown names are an error listing the valid groups. A name that is
valid but registers nothing (a btw group whose optional dependency is
missing, or one also passed to `disallowed_tools`) warns and names the
entry — btw reports such a drop only as a once-per-session note that
never says which request it defeated.

`btw_groups=` is superseded by `tools=`; supplying both is an error. It
still works alone, and `settings$btw_groups` is still the field the
UI/CLI/worker snapshot read.

**btw drift guards.** `.BTW_GROUPS` must cover every group the installed
btw ships, and every native tool must declare a capability group — both
asserted by tests. This caught `.BTW_GROUPS` still describing btw 1.2.1
under btw 1.5.0 (`run` and `skills` missing). btw tool capability comes
from each tool’s own `read_only_hint` rather than a prefix regex that
drifts; only `exec` is relaxed to `read`, since `net` (reaching the
network) is an independent dimension.

### Subsystems

**`query.R`** —
[`codeagent_client()`](https://kaipingyang.github.io/codeagent/reference/codeagent_client.md)
is the primary factory; builds `CodeagentClient` S3 object.
[`codeagent()`](https://kaipingyang.github.io/codeagent/reference/codeagent.md)
dispatches new/legacy style.
[`agent_loop()`](https://kaipingyang.github.io/codeagent/reference/agent_loop.md)
is called per-turn (was `query_loop`).
[`.register_all_tools()`](https://kaipingyang.github.io/codeagent/reference/dot-register_all_tools.md)
wires all tool groups. `.handle_agent_error()` classifies
PTL/rate-limit/network/auth errors with backoff.
[`verify_r_tests()`](https://kaipingyang.github.io/codeagent/reference/verify_r_tests.md)
is a built-in verify function.

**`permissions.R`** — **Seven-mode** gate:
`default / plan / accept_edits / bypass / dont_ask / auto / bubble`.
`bubble` returns `"ask"` to bubble permission up to parent agent
(sub-agent mode). `auto` uses haiku ML classifier. `DenialTracker` emits
warnings.

> **Read-only is decided by capability, not by a name list.**
> [`check_permission()`](https://kaipingyang.github.io/codeagent/reference/check_permission.md)
> takes an optional `capability=`; `is_readonly` is
> `tool_name %in% .READONLY_TOOLS` **OR** resolved capability
> `== "read"`. Three defects once made
> `register_tool_meta(capability="read")` a dead end and must not come
> back: (1)
> [`check_permission()`](https://kaipingyang.github.io/codeagent/reference/check_permission.md)
> deciding read-only from the hard-coded name list alone, which
> contradicted `.gate_decide()`’s own plan branch — two layers, opposite
> answers, the stricter one winning; (2) `.gate_decide()` overwriting
> the capability its caller resolved from the live `ToolDef` (that
> lookup can see annotations a name-only lookup cannot); (3)
> [`register_tool_meta()`](https://kaipingyang.github.io/codeagent/reference/register_tool_meta.md)
> defaulting to set `"C"` while the default policy enabled only
> `c("A","B")`, denying a declared host tool in **every** mode including
> `bypass`, with no diagnostic. Default sets are now
> `.DEFAULT_TOOL_SETS = c("A","B","C")` — that registry is populated
> only by an explicit host call, and an undeclared tool is still denied
> on `known = FALSE` before any set check. Built-in `.TOOL_META` stays
> authoritative, so a host declaring `Bash` as `"read"` still resolves
> `exec`.

**`hooks.R`** — `HookRegistry` with **12 lifecycle events** via
`HookEvent$*`: tool events (`PreToolUse`, `PostToolUse`,
`PostToolUseFailure`), permission events (`PermissionDenied`,
`PermissionRequest`), message events (`UserMessage`,
`AssistantMessage`), and lifecycle events (`SessionStart`, `Stop`,
`PreCompact`, `SubagentStart`, `SubagentStop`). Mount points:
`agent_loop` fires SessionStart(iter 1)/Stop(all terminal
returns)/PreCompact(before maybe_compact); `agent_tool` fallback fires
SubagentStart/Stop. Legacy `register_pre()`/`register_post()` still
work.

**`tools_builtin.R`** — 8 core tools (Bash, Read, Write, Edit,
MultiEdit, Glob, Grep, LS). All return `ContentToolResult` with
`extra$display` (HTML title + markdown) for shinychat tool cards. All
have `_intent` parameter for card display.

**`tools_spec.R`** — resolves `tools=` / `disallowed_tools=` (see **Tool
selection** above). `.resolve_tool_spec()` parses into
`{all, native, btw_groups, backends, requested}`; `.apply_tool_spec()` /
`.apply_disallowed_tools()` subtract from the Chat after every
`register_*()` call; `.rehydrate_tool_spec()` /
`.rehydrate_disallowed_tools()` restore a spec from the worker
snapshot’s JSON (`fromJSON(simplifyVector=FALSE)` turns character
vectors into lists). `.report_unfulfilled_tools()` names entries that
registered nothing. Only the removal half of `disallowed_tools` travels
in the snapshot — its scoped entries became deny rules in
`settings$rules` already.

**`tools_r.R`** — Wraps
[`btw::btw_tools()`](https://posit-dev.github.io/btw/reference/btw_tools.html)
with explicit ownership, and holds both group tables: `.BTW_GROUPS` (btw
group -\> tool-name prefix; must cover every group the installed btw
ships) and `.CODEAGENT_GROUPS` (capability group -\> native tool names).
`.tool_group()` resolves a tool to its group, native winning over the
btw prefix scan. Full-client/UI registration filters raw
`btw_tool_agent_*`; the dedicated Agent owner selects exactly one
foreground implementation (shield/async/worktree → codeagent Agent,
plain sync → upstream agent). Runtime btw-group changes build a target
snapshot and call `set_tools()` atomically, preserving
core/MCP/skill/file-owner tools; failures restore the old snapshot and
wrappers. `btw_tool_skill` remains owned by the skill system.

**`tool_run_r.R`** —
[`run_r_tool()`](https://kaipingyang.github.io/codeagent/reference/run_r_tool.md)
wraps
[`btw::btw_tool_run_r()`](https://posit-dev.github.io/btw/reference/btw_tool_run_r.html)
(arbitrary R execution, no sandbox) behind the **permission gate** under
tool name `"RunR"`. `destructive_hint=TRUE`, never read-only → `default`
mode resolves to `"ask"` (user confirms each call), `plan`/`dont_ask` →
`deny`, `bypass` → allow. btw excludes `btw_tool_run_r` from default
`btw_tools()`, so the gated wrapper is the only execution path.
`.runr_to_tool_result()` is a special case of the `tool_display.R`
adapter.

**`tool_display.R`** — **versioned cross-UI artifact contract + official
shinychat adapter**. The primary UI-neutral source is
`extra$codeagent$artifact = {schema="codeagent.tool-artifact",version=1,kind,status,icon,title,payload}`
(web provenance remains in `extra$codeagent$sources`). Public
[`tool_result_artifact()`](https://kaipingyang.github.io/codeagent/reference/tool_result_artifact.md)
and
[`tool_result_value()`](https://kaipingyang.github.io/codeagent/reference/tool_result_value.md)
let any UI consume supported artifacts and fall back to model-safe text;
`codeagent_stream_async(on_tool_result=)` exposes both plus the optional
shinychat `display`. `.artifact_tool_result()` projects artifacts
through
[`shinychat::tool_result_display()`](https://posit-dev.github.io/shinychat/r/reference/tool_result_display.html);
rich artifacts request official `open_style = "framed"`.
[`.tool_result2()`](https://kaipingyang.github.io/codeagent/reference/dot-tool_result2.md)
is compatibility-only and no longer defines a second protocol. The right
panel renders on demand from the artifact, so no `right_output`
duplicate is stored.
[`.adapt_tool_result()`](https://kaipingyang.github.io/codeagent/reference/dot-adapt_tool_result.md)
upgrades unversioned/legacy artifacts to v1, preserves future versions,
normalizes native/btw/MCP results without dropping `request`, and keeps
replay migration presentation-only.

`render_artifact(artifact, mode=)` is the single renderer for both
surfaces and the branch is real: `mode="bubble"` (in-chat, fed to
`display$html`) drops the card frame and header because the surrounding
shinychat tool card already draws the icon, title, argument preview and
chevron — it keeps only the copy action, positioned like shinychat’s own
`.code-copy-button`; `mode="panel"` (right Output workspace) renders the
full standalone card. Rendering a panel card inside a chat bubble
produces a card-in-a-card with two headers and two copy buttons, so
never pass `"panel"` on a `display$html` path.

**Code blocks use shinychat’s surface, not our own.** `.code_block()`
emits `<pre><code class="hljs [language-*]">` so `pre:has(> code.hljs)`
supplies the background, foreground and the light/dark pair (Atom One).
Prism’s classic **theme stylesheet is deliberately not loaded**
(`R/ui_panels.R`): it targets every `code[class*="language-"]` on the
page, including the blocks shinychat renders inside chat messages,
forcing pure black text, a white emboss `text-shadow` and Consolas over
the Atom One palette — unreadable in dark mode. Prism’s **JS** is still
vendored and drives highlighting; token colours live in `styles.css`
scoped to `.toolcard` (Prism emits `.token.*`, shinychat colours
`.hljs-*`, so the palette cannot simply be reused). `agent.js`
highlights freshly inserted `.toolcard` subtrees via MutationObserver —
chat bubbles arrive over the WebSocket long after the Prism autoloader
has run, and the observer is scoped to `.toolcard` so it never
re-tokenizes shinychat’s own hljs blocks.

**`tools_agent.R`** — Dedicated Agent ownership prevents duplicate
foreground subagent tools. Shielded foreground subagents inherit the
same live `DataShield`, gate the reply before hooks/callbacks/parent
results, and do not persist raw sidechains; shielded background agents
fail closed. `codeagent_mcp_server(..., session_tools=FALSE)` calls
[`mcptools::mcp_server()`](https://posit-dev.github.io/mcptools/reference/server.html)
directly, requires mcptools \>= 1.0.2.9000, and rejects session tools on
non-loopback HTTP because those controls bypass the Chat permission
gate/Data Shield.

**`mcp_client.R`** — External MCP registration and generated server
subprocesses enforce mcptools \>= 1.0.2.9000. An old client warns and
registers zero tools; an old server stops. stdio and loopback HTTP keep
`session_tools=FALSE` unless explicitly enabled. Config remains a JSON
path or inline `mcpServers` list; OS/container sandboxing is still host
responsibility.

**`compaction.R`** — **Five-level** compaction: - L1 `snip_old_tools`:
replace large old tool results with placeholder - L2
`session_memory_compact`: summarise early turns via compact model - L3
`full_compact`: fork agent → 9-section `<summary>` - L4 `ptl_fallback`:
drop oldest turns on 413 errors - L5 `context_collapse`: read-time
projection (truncate all tool result values)

> **Current adaptive flow:** the live request-boundary pipeline is cheap
> resource replacement → budget-aware micro snip → rebuild persisted
> history plus the original pending turn → fresh structural recount. It
> calls incremental summary, then full summary fallback, only when the
> rebuilt request remains over the unified model-aware threshold and
> full compaction is enabled. Both summary levels consume the same
> structured, tool-aware serialization; successful history writes are
> rebuilt and validated again before the request proceeds. PTL recovery
> drops complete historical API rounds, validates tool request/result
> pairing, and retries once.
>
> Turn-boundary compaction runs before each `chat$chat()`. Per-request
> coverage uses ellmer’s `on_request_start`, which fires for every model
> request including internal tool-loop rounds. The callback’s outgoing
> `turns` include the pending turn; history mutations use
> `chat$get_turns()` / `chat$set_turns()`, and the original pending turn
> is appended exactly once only for structural recount. Initial
> accounting may conservatively include prior provider usage, while any
> post-mutation recount deliberately excludes that stale lower bound.
>
> Token accounting remains zero-implicit-network:
> `token_count_with_estimation(chat, allow_network=FALSE)` includes
> `cached_input` from the last usage and otherwise uses the heuristic.
> Compaction, context-left, teardown and Shiny never call remote token
> counting; only an explicit future action may pass
> `allow_network=TRUE`.

**`tools_web.R` / `web_citations.R`** — WebSearch/WebFetch return legal
`ContentToolResult`s plus validated source records in
`extra$codeagent$sources`. Citation mode is opt-in
(`"off" | "shiny_aside"`) and buffers the final answer. Custom tools use
model markers (`[[cite:SOURCE_ID|visible claim]]`); ellmer
provider-native `ContentCitation` / `WebSource` objects are converted to
opaque server-owned refs whose grounded spans never enter marker syntax.
Both paths accept only current-turn registry entries, scan
claim/grounded span/title/quote/URL, escape untrusted values, revalidate
URLs, and rebuild the same fixed `<shiny-aside>` allowlist before the
browser sees anything. Replay rebuilds from the lossless original turn
rather than trusting shinychat-generated provider markup. Web fetches
allow only public http/https, reject userinfo/private/reserved/mixed
DNS, re-authorize every redirect, and pin the validated address with
curl resolve to prevent DNS rebinding.

**`genui.R` / `genui_runtime.R` / `genui_wiring.R`** — generative UI
canvas over shinygenui’s **pure functions only** (`genui_dispatch` /
`genui_catalog` / `genui_prompt`; never `genui_server()`, never
`shinygenui:::`). `GenUIAdapter` (R6, one per browser session, lazy
`prepare()` under the init overlay) owns catalog, state, trace and
executor; `.genui_*` pure functions hold dataset lookup, canvas-output
validation, quota, output discovery, trace fold. Executor touches Shiny
only via an injectable `ops` list (tests use `helper-genui.R` fakes);
each mount gets its own module scope (`ca_genui_<id>[_n]`) destroyed
with `session$destroy()` (fallback: null outputs). Activation:
`.genui_wanted()` — per-session app + `tools=NULL` on when installed,
shared client only if named, `disallowed_tools="genui"` off, CLI never.
Registered inside
[`.register_all_tools()`](https://kaipingyang.github.io/codeagent/reference/dot-register_all_tools.md)
from `settings$genui`; prompt section via `.prompt_genui()` /
`.sync_genui_prompt()`; reminder carries the canvas summary. Each trace
op records `tool_context()$request@id` — rewind/clear/cancel roll back
by vanished request ids; `save_session(genui_state=)` writes the canvas
in the same atomic file; restore is strict (digest + request binding +
full re-dispatch, fail closed). Admitted = everything shinygenui
provides (starter pack + `card_row` container; `markdown_card` is safe
only because the canvas-output check refuses markup/links/URLs), and
only if every arg type is basic/enum/array/object; the restore digest
covers arg types, ui/server/check implementations, shinygenui version
and `.GENUI_ADAPTER_VERSION`. Host components:
`canvas_options(components, starter, data_env, csp, validate_text)` +
[`canvas_component_output()`](https://kaipingyang.github.io/codeagent/reference/canvas_component_output.md)
/
[`canvas_component_widget()`](https://kaipingyang.github.io/codeagent/reference/canvas_component_widget.md)
(`R/genui_components.R`), passed via `codeagent_app(canvas=)`; host
tools registered read via
[`register_tool_meta()`](https://kaipingyang.github.io/codeagent/reference/register_tool_meta.md)
at prepare; `.genui_mount()` forces args/data and `.genui_data_fn()`
builds per-component accessors (lazy promises in a loop once handed
every component the last one’s args/data). Data freshness: per-instance
data fingerprints (`.genui_fingerprint`), `stale_ids()` / `mark_stale()`
(badge via `ca_genui_stale`), `canvas_refresh` tool + Canvas-tab Refresh
button; refresh is not a trace op; restore reports `changed`. Contract
tests: `test-genui-contract.R` (run first when bumping the shinygenui
SHA). E2E: `tests/e2e/verify-genui.R` (needs `--disable-dev-shm-usage`;
`CODEAGENT_E2E_LIVE=1` for a real-model round). Plans:
`references/plan/41-*.md`, `42-*.md`.

**`skills.R`** — **btw-compatible** skill system. Skill format:
`<name>/SKILL.md` directories (not flat `.md` files). Uses
`btw:::btw_skills_list()` as primary discovery backend. Discovery paths:
codeagent `inst/skills/` + btw paths + `.btw/skills/` +
`.agents/skills/` + `.claude/skills/` + `.codex/skills/`.
[`.make_skill_tool()`](https://kaipingyang.github.io/codeagent/reference/dot-make_skill_tool.md)
registers `use_skill` ellmer tool for LLM semantic auto-trigger; returns
`ContentToolResult` with HTML title card. **Metadata cache (2-tier):**
[`list_skills_meta()`](https://kaipingyang.github.io/codeagent/reference/list_skills_meta.md)
caches parsed metadata in-memory AND on disk (`.skill_cache_read/_write`
under `<config>/cache/skills/`, keyed by cwd + a `SKILL.md` mtime/count
signature `.skill_dirs_mtime_sig`). A disk hit returns *before*
`btw:::btw_skills_list()` runs, so a fresh process skips the slow scan;
atomic temp+rename writes, best-effort I/O (corrupt/missing cache → full
rescan). Two trigger paths: user `/name` →
[`load_skill_prompt()`](https://kaipingyang.github.io/codeagent/reference/load_skill_prompt.md)
inject; LLM semantic match → `use_skill` tool call. User custom skills:
use `~/.btw/skills/` (not `~/.codeagent/skills/`).

**`client_config.R`** — `codeagent_client_config(alias=)` reads
`codeagent.md` / `.codeagent/config.md`. Supports single client spec
(`"openai/model"`) or alias maps with interactive selection.
[`use_codeagent_md()`](https://kaipingyang.github.io/codeagent/reference/use_codeagent_md.md)
creates template.

**`memory.R`** — **auto-memory (M6)**. Persistent agent memory under
`~/.codeagent/memory/<slug>.md` (YAML front-matter
`name`/`description` + body) + `MEMORY.md` index.
`write_memory/list_memories/recall_memories/delete_memory`. The
`remember` tool (`register_memory_tool`) lets the LLM persist durable
facts;
[`recall_memories()`](https://kaipingyang.github.io/codeagent/reference/recall_memories.md)
is injected into `.build_system_reminder` on iteration 1 (not every turn
— model retains it after). Survives across sessions.

**`model_switch.R`** — **verified lossless model switch**. Route A is
strictly name-only: provider configuration and Model params/extra_args
must be unchanged, then public `set_model()` is verified and rolled back
on failure. Provider/endpoint/credentials/API-arg changes use Route B,
which rebuilds a client while preserving history, tools, hooks, budgets,
MCP settings and the same live Data Shield. Shiny keeps its captured
Chat identity and therefore rejects Route-B targets with guidance to
start a new session/app; picker, `/model`, and modal share this rule and
reject changes while streaming. Direct private provider replacement is
forbidden because it caused Provider/Model split-brain.

**`settings.R`** — Priority: env vars \> `~/.codeagent/settings.json` \>
`.codeagent/settings.json` \> defaults.
[`.build_system_reminder()`](https://kaipingyang.github.io/codeagent/reference/dot-build_system_reminder.md)
injects ephemeral per-turn context (date/iteration/cwd) into user
message (not system prompt) to preserve prompt cache.

**`query.R` / `stream.R` / `server_chat.R`** — All terminal paths use
the pure `.map_finish_reason()` mapping. Fixed order is final
response/retry → map raw finish reason → append static note → output
gate → visible callback/AssistantMessage hook → save → Stop hook. Sync,
stream and Shiny therefore agree on
completed/truncated/filtered/incomplete-tool-use semantics while
retaining the raw provider reason.

**`compaction.R` `.make_compact_chat()`** — When `CODEAGENT_BASE_URL`
set, uses `chat_openai_compatible` with the configured compact model;
otherwise `chat_anthropic`.

**`ui.R`** — Built-in theme rules are files:
`inst/themes/{ios,aurora,dsh}.scss`, loaded by
`.codeagent_theme_rules()`.
[`codeagent_app()`](https://kaipingyang.github.io/codeagent/reference/codeagent_app.md)
keeps instant startup: tool/skill registration is deferred behind the
initialization overlay, and input remains disabled until ready. Citation
mode is explicitly opt-in and buffer-then-show; ordinary streaming is
unchanged. Both UI layouts now resolve from the official
`page_chat_theme()` Bootstrap foundation through exported
[`codeagent_theme()`](https://kaipingyang.github.io/codeagent/reference/codeagent_theme.md);
`theme="ios"` adds an iOS grouped canvas/white-card layer,
`theme="aurora"` adds static blue-indigo-purple ambient light with
selective navigation/composer glass and high-opacity content surfaces,
`theme="glass"` is entirely the optional exact-pinned `shinyglass` (\>=
0.5.0, which styles shinychat and follows `input_dark_mode()` itself;
codeagent’s former surface rules + dark-mode bridge were removed because
they doubled the composer and greyed the workspace under 0.5.0; the two
large cards carry `data-glass-no-refract`), and caller-supplied bslib
themes pass through unchanged. `ui_layout="page_chat"` uses one
top-level `page_chat()`/one chat root, a persistent global dark-mode +
Workspace toolbar (`toolbar_input_button()`), a supported
[`bslib::sidebar()`](https://rstudio.github.io/bslib/reference/sidebar.html),
and `chat_drawer()` for the Output / Files / File artifact workspace.
Its chat width is explicitly `100%` of the available main column;
sidebar/drawer sizing still constrains that column. Classic retains
shinychat’s embedded-chat width and explicitly disables its unused
native drawer/history presentation. The four official drawer server APIs
are centralized in `.shinychat_drawer_action()`; tool/file events call
show and the toolbar calls toggle. Files may stage the current file with
`chat_attachment()` + `update_chat_user_input()`. Skill prompts are
wrapped as `ContentSlashCommand` only after Data Shield and reminder
injection, preserving provider text and `/skill args` replay.
`chat_server()` remains unregistered because codeagent owns streaming,
permissions, hooks, sessions, and Data Shield; `chat_enable_history()`
is defunct in shinychat 0.5.1.9000, whose `chat_ui()`/`page_chat()`
default to `history = TRUE` (send box locked until a history owner
announces itself). So every chat UI passes `history =` explicitly:
classic/page_chat and
[`codeagent_chat_ui()`](https://kaipingyang.github.io/codeagent/reference/codeagent_chat_ui.md)
without history use `FALSE`; `ui_layout="dsh"` and
`codeagent_server(history = shinychat::history_options())` use `TRUE`
and attach shinychat’s exchange-tree owner the way `chat_server()` does
(`R/history_shinychat.R`, through `enable_history()` /
`resolve_history_owner()` / `bind_stream()` /
`chat_append_stream(ownership=)` internals pinned by
`tests/testthat/test-shinychat-contract.R` – run it first when bumping
the shinychat SHA; it fails unless the installed shinychat’s `RemoteSha`
is the SHA pinned in `DESCRIPTION`). Every shinychat internal is reached
only through the adapter `R/shinychat_adapter.R` (`.sc_*()`: attach,
store, owner state/callbacks, bind/stream/cancel/admit/fail,
settle/conclude); no other file names an internal or calls an owner’s or
a receipt’s methods (a source scan in the contract test enforces it).
The owner gets the real Chat (no presentation clone). `start_turn()` in
[`server_chat()`](https://kaipingyang.github.io/codeagent/reference/server_chat.md)
binds the admitted exchange first and everything the turn shows (tool
cards, gated text, finish note, notes, block / request-failed / Not-sent
messages, host suggestions) goes through that one bound stream, so every
exchange concludes; Edit/Retry enter through `response_hooks$start`,
Stop calls `.sc_cancel()` (the owner’s `cancel_stream()`) then the
stream controller. History node values carry `codeagent_history = 2`,
`codeagent_session_id` (one append-only session log per conversation; a
branch switch is logged as a rewind) and the canvas snapshot
`codeagent_genui`; records without the version (earlier
presentation-copy history) continue the model from the session log on
open only (on Edit/Retry/branch switch the owner’s parent context is
kept). The restore callback learns the operation from the owner’s phase
(`.history_operation()`: staging / replaying / restoring_values), puts
codeagent’s current system prompt back (shinychat writes the recorded
one), and resets per-conversation state only when another conversation
opens. The history store holds the model’s context (raw replies,
thinking, reminders, system prompt), like the session log; typed
messages and the title are stored as the Data Shield input gate let them
through (`.history_scrubber()`: placeholder for identifiers / blocked /
unconfirmed pasted tables, redacted text otherwise; as typed without a
shield); only the browser gets the gated display. Every exchange is
concluded (`.history_conclude_closed()`, page already closed) and
settled (`.history_settle_now()`) as its stream drains, so a page closed
right after a reply never leaves a `candidate`/`pending` last exchange.
Records are read through `.HistoryRepairStore`, which repairs a stale
tail left by a dead process (`ok`+candidate -\> valid; pending older
than `stale_after`, default 600 s, -\> failed with Retry) unless this
process is answering it (`.history_live`). Every shinychat internal
codeagent uses is listed in `references/shinychat-internals.md` (grouped
by adapter function) and pinned in the contract test; keep the adapter,
that list and the test in sync. Typeahead local commands are echoed
under history (`.slash_command_defs(local_echo = TRUE)`) and admitted
like typed input. With a Data Shield, `title = "auto"` becomes `NULL`.
[`codeagent_history_options()`](https://kaipingyang.github.io/codeagent/reference/codeagent_history_options.md)
uses
[`shinychat::FileConversationStore`](https://posit-dev.github.io/shinychat/r/reference/FileConversationStore.html)
under `<project dir>/history/`. The greeting uses
`chat_greeting(..., persistent=TRUE)` and resets via
`chat_clear(greeting=TRUE)` before New/Delete/session restore. The three
static workspace tabs remain unchanged; do not reintroduce per-file
dynamic tabs. Tool-group and permission mutation are rejected while
streaming and applied atomically otherwise.

**`sessions.R / mutations.R`** — Sessions remain lossless JSONL
(`contents_record` → gzip → base64) with text presentation lines for
UI/legacy fallback. Citation mode saves only the finalized, gated
deterministic presentation text while retaining lossless tool/source
metadata. Replay clones a presentation Chat, migrates legacy display
only on that copy, and never changes provider-facing values,
request/result IDs, turn ordering, or the original Chat.
`session_id=NULL` continues the most recent session.

### Key design decisions

- **[`codeagent_client()`](https://kaipingyang.github.io/codeagent/reference/codeagent_client.md)
  is the central factory**: takes any ellmer Chat, injects tools +
  system prompt, returns `CodeagentClient`. Both
  [`codeagent()`](https://kaipingyang.github.io/codeagent/reference/codeagent.md)
  and
  [`codeagent_app()`](https://kaipingyang.github.io/codeagent/reference/codeagent_app.md)
  accept `CodeagentClient` as first arg; old flat params still work for
  backward compat.
- **Tool results use official display + private metadata**:
  `extra$display` is built with shinychat’s official
  constructor/fallback fields; typed artifacts and source provenance
  live under `extra$codeagent`. LLM-facing `value` remains
  provider-safe.
- **WebSearch backends**: `BRAVE_API_KEY` env var enables Brave Search
  API; without it falls back to DuckDuckGo (entity queries only). Never
  rely on DDG for general questions.
- **btw as tool layer**: codeagent is the harness
  (loop/permissions/compaction/hooks/skills); btw provides the
  R-environment tool set (docs/git/pkg/env/etc). They compose, not
  compete.
- **Skill format is `name/SKILL.md`** (btw/Claude Code compatible).
  Never use flat `.md` files.
- **Tool result normalization is explicit**: known complex results
  become legal `ContentToolResult`s; unknown classes deterministically
  error or degrade to safe text rather than relying on ellmer’s
  deprecated complex-return coercion.
- **S7 slot access is fragile**: wrap in `tryCatch`.
- **`%||%` null-coalescing**: defined in `utils.R`.
- **shinyAssistantUI canonical groups**: when mimicking the slash menu,
  use the 6 fixed sections from `shinyAssistantUI` examples/source —
  `Context`, `Model`, `Customize`, `Slash Commands`, `Settings`,
  `Support`. Do not invent ad-hoc group names for the UI prototype
  unless the user explicitly asks.

### Runtime directories

| Path | Purpose |
|----|----|
| `~/.codeagent/settings.json` | User-global settings |
| `~/.codeagent/projects/<hash>/` | Session JSONL files |
| `~/.codeagent/tool-results/` | L2 large-result disk cache |
| `~/.codeagent/skills/` | User-global custom skills |
| `.codeagent/skills/` | Project-local skill overrides |
| `.codeagent/config.md` | Project-local multi-client config |
| `codeagent.md` | Project-local multi-client config (alt location) |
| `exec/codeagent.R` | Rapp CLI entry point |

------------------------------------------------------------------------

## What is implemented

All core subsystems are complete. 281 tests pass.

- ✅ Agent loop
  ([`agent_loop()`](https://kaipingyang.github.io/codeagent/reference/agent_loop.md))
  with max_turns, budget, compaction, hooks
- ✅ 7-mode permission system (includes `bubble`)
- ✅ 12-event hook system (`HookEvent$*`) —
  tool/permission/message/lifecycle
- ✅ 5-level compaction (L1-L5)
- ✅ Skill system (btw-compatible `name/SKILL.md`, dual trigger)
- ✅ btw integration (10 tool groups + skill + subagent + MCP)
- ✅ Worktree isolation for sub-agents
- ✅ Verification loop (`verify_fn`)
- ✅ system-reminder dynamic injection
- ✅ Enhanced error recovery (PTL/rate-limit/network/auth)
- ✅ Shiny app (3 themes, accordion sidebar, tool cards)
- ✅ Session management (save/load/fork/tag/rename)
- ✅ codeagent.md multi-client config
- ✅ Rapp CLI (`exec/codeagent.R`) —
  `run`(–model/–continue/–resume/–stream) + `chat`/`repl`(交互式
  REPL：readline loop + /model//compact//clear//help 斜杠命令 + 流式) +
  app/skills/mcp/info
- ✅ MCP server
  ([`codeagent_mcp_server()`](https://kaipingyang.github.io/codeagent/reference/codeagent_mcp_server.md)) +
  MCP client
  ([`register_mcp_client()`](https://kaipingyang.github.io/codeagent/reference/register_mcp_client.md),
  stdio)

------------------------------------------------------------------------

## Backlog（后续计划）

对标 Claude Code
的已知缺口，按价值排序。实现前先确认上游（ellmer/btw/shinychat）是否已有原生支持。

> **状态核对（2026-08-18）**：P4/P5
> 已实现，下移到”已完成”。仅语音输入待上游。

### 已完成（曾在 backlog，现已实现）

- ✅ **Shiny ask_fn 工具审批 UI**（原 P1）—
  `R/server_interaction.R`：`.shiny_ask_fn`（promise-returning， :26）+
  `ask_fn` 接线（:244）+ `ca_tool_allow`/`ca_tool_deny` 按钮 +
  observeEvent。`ui.R:385-388` 把
  `shiny_ask_fn`/`shiny_ask_question_fn`/`egress_ask` 三条审批线全注入
  session。footer inline bar 版 （`chat_ui(footer=)`），promise +
  `.resolve_pending` 桥接。**三条审批线**：权限
  Allow/Deny、AskUserQuestion 问答、数据盾
  egress（redact/block/raw-once）。
- ✅ **AskUserQuestion 工具**（原 P2）—
  `R/tools_ask_user.R`：[`ask_user_tool()`](https://kaipingyang.github.io/codeagent/reference/ask_user_tool.md) +
  [`register_ask_user_tool()`](https://kaipingyang.github.io/codeagent/reference/register_ask_user_tool.md)
  （query.R:705 注册）。CLI 走 `readline`/test 覆盖，Shiny 走
  `.shiny_ask_question_fn` 异步 promise。
- ✅ **工具并发执行**（原 P3）— ellmer 已原生支持，codeagent
  `tool_mode="concurrent"` 默认透传
  `chat$stream_async(tool_mode=)`（stream.R:74/133）。并发只加速 async
  工具（如子agent），同步 CLI 工具仍串行 （ellmer
  语义）。不自实现调度，直接受益上游。
- ✅ **`@path` import in CLAUDE.md**（原 P4）— `R/settings.R`
  `.expand_claude_md_imports()`： 只把**整行**匹配 `^@(.+)$`
  的行当作导入（正文/邮箱里的 `@` 不误伤），复用
  [`.load_claude_md()`](https://kaipingyang.github.io/codeagent/reference/dot-load_claude_md.md)
  已有的 `seen` 去重集做跨文件循环保护，另加 `max_depth`（默认
  5）兜底长链。支持 `~` 展开和绝对路径； 找不到/为空/命中循环/超深度都留
  `<!-- @import ... -->` 注释说明，不静默吞掉也不报错中断。
- ✅ **Dollar budget**（原 P5）— `R/budget.R`
  `BudgetTracker$should_stop()` 新增 `current_cost_usd`/
  `max_budget_usd` 参数：dollar cap 独立于 token 启发式，一旦
  `chat$get_cost()`（`.current_cost_usd()` 封装）读到的花费 ≥
  上限即硬停（不等 `.BUDGET_MIN_ITERATIONS`），子agent 豁免同 token
  budget 一致。 接线：`codeagent_client(max_budget_usd=)` /
  `CODEAGENT_MAX_BUDGET_USD` env / `settings.json` `max_budget_usd`
  三处任一设置生效（函数参数优先，NULL
  时保留已加载值）。**已知局限**：ellmer 对未注册 价格的自定义端点（如
  Databricks/Azure serving-endpoint）`get_cost()` 可能恒返回
  `$0`，此时上限永不触发—— 这不是
  bug，是“没有价格表就没法算钱”的固有限制。已提供显式
  [`update_model_prices()`](https://kaipingyang.github.io/codeagent/reference/update_model_prices.md)
  刷新 ellmer 公开价格快照；它从不在启动或模型请求中自动调用，且
  custom/private endpoint 刷新后仍可能无匹配价格。

### 语音输入

**等上游**：JamesHWade 的 shinychat `feature/audio-input`
分支（`audio_input="transcribe"` 参数）完成后，codeagent 只需在
`ui_panels.R`
加一个参数。不自己实现。进展跟踪：<https://github.com/posit-dev/shinychat/issues/146>
