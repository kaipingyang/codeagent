#' @title Model request errors, in words a user understands
#' @name model_errors
#' @keywords internal
NULL

# What went wrong with a failed model request: "busy" (429, 503, 504, rate
# limit / queue), "timeout", "server" (other 5xx), "auth" (401/403),
# "network", or "other". Works on httr2 conditions (class httr2_http_<code>,
# httr2_failure) and on plain conditions by their message.
.model_error_kind <- function(err) {
  status <- tryCatch(httr2::resp_status(err$resp), error = function(e) NA_integer_)
  if (is.na(status)) {
    cls <- grep("^httr2_http_[0-9]{3}$", class(err), value = TRUE)
    if (length(cls)) status <- as.integer(sub("^httr2_http_", "", cls[[1]]))
  }
  msg <- tolower(paste(tryCatch(conditionMessage(err), error = function(e) ""), collapse = " "))
  if (!is.na(status)) {
    if (status == 429L || status %in% c(503L, 504L)) return("busy")
    if (status %in% c(401L, 403L)) return("auth")
    if (status >= 500L) return("server")
  }
  if (grepl("timeout was reached|timed out|operation too slow", msg)) return("timeout")
  if (grepl("rate limit|too many requests|overloaded|queue", msg)) return("busy")
  if (grepl("could not resolve|failed to connect|connection (refused|reset)|ssl", msg)) return("network")
  "other"
}

.MODEL_ERROR_TEXT <- list(
  en = c(
    busy    = "The model service is busy right now (it may be queueing or rate-limiting requests), so there is no answer this time. Please wait a minute or two and ask again.",
    timeout = "The model service did not respond in time, so there is no answer this time. It may be queueing; please try again shortly. Smaller questions also go faster.",
    server  = "The model service returned an error, so there is no answer this time. Please try again later; if it keeps happening, contact the app's maintainers.",
    auth    = "The credentials for the model service are not working, so there is no answer. Please contact the app's maintainers.",
    network = "The model service cannot be reached right now (network problem). Please try again shortly.",
    other   = "This answer failed. Please try again; if it keeps happening, contact the app's maintainers.",
    slow    = "The model is taking longer than usual -- it may be queueing. Your answer will appear here when it is ready."),
  zh = c(
    busy    = "模型服务现在很忙（可能在排队或被限流），这次没有拿到回答。请等一两分钟再问一次。",
    timeout = "模型服务长时间没有响应（等待超时），这次没有拿到回答。可能正在排队，请稍后再试；问题拆小一点也会更快。",
    server  = "模型服务暂时出错（服务器返回错误），这次没有拿到回答。请稍后再试；如果一直这样，请联系应用的维护人。",
    auth    = "连接模型服务的凭证有问题，暂时无法回答。请联系应用的维护人。",
    network = "暂时连不上模型服务（网络问题），这次没有拿到回答。请稍后再试。",
    other   = "这次回答失败了。请再试一次；如果反复出现，请联系应用的维护人。",
    slow    = "模型响应比平时慢，可能正在排队。回答好了会显示在这里。")
)

.model_error_lang <- function(lang) {
  lang <- if (is.function(lang)) lang() else lang
  if (identical(lang, "zh")) "zh" else "en"
}

#' Say why a model request failed, in plain words
#'
#' Turns the error of a failed model request into a short message for the
#' user: the service is busy or queueing (HTTP 429/503/504), it timed out, it
#' returned a server error, the credentials failed, or the network is down.
#' [codeagent_server()] uses it for failed replies; a host that runs
#' `shinychat::chat_server()` itself can use [codeagent_chat_notices()].
#'
#' @param err A condition, typically from an ellmer / httr2 request.
#' @param lang `"en"` (default) or `"zh"`, or a function returning one.
#' @return Character(1).
#' @examples
#' err <- structure(class = c("httr2_http_429", "httr2_http", "error", "condition"),
#'                  list(message = "HTTP 429 Too Many Requests.", call = NULL))
#' model_error_message(err)
#' @export
model_error_message <- function(err, lang = "en") {
  paste0("⚠️ ", .MODEL_ERROR_TEXT[[.model_error_lang(lang)]][[.model_error_kind(err)]])
}

#' Busy / slow / failed-reply notices for a shinychat chat
#'
#' For a host that calls `shinychat::chat_server()` directly. Watches the
#' object it returns and
#' - when a reply fails, appends [model_error_message()] to the chat (after
#'   shinychat's own, often generic, error line);
#' - when a reply has shown no text for `slow_after` seconds, shows a small
#'   notice above the chat that the model is slow and may be queueing, and
#'   removes it as soon as text arrives or the reply ends.
#'
#' The slow notice runs in the browser: while ellmer waits for the model
#' service to answer, the R process is blocked in the request, so a server-side
#' timer could not fire.
#'
#' ellmer gives each request `getOption("ellmer_timeout_s", 300)` seconds and
#' retries up to `getOption("ellmer_max_tries", 3)` times, so by default a
#' stuck request reaches the user as an error only after about 15 minutes; a
#' host may lower both options.
#'
#' @param chat The value returned by `shinychat::chat_server()`.
#' @param id The chat's id, as given to `chat_server()`.
#' @param lang `"en"`, `"zh"`, or a function returning one (e.g. a reactive).
#' @param slow_after Seconds without reply text before the slow notice, or
#'   `NULL` for none.
#' @param session The Shiny session.
#' @return `NULL`, invisibly; called for its observers.
#' @export
codeagent_chat_notices <- function(chat, id = "chat", lang = "en", slow_after = 60,
                                   session = shiny::getDefaultReactiveDomain()) {
  shiny::observeEvent(chat$last_error(), {
    err <- chat$last_error()
    if (is.null(err)) return()
    tryCatch(shinychat::chat_append(id, model_error_message(err, shiny::isolate(.model_error_lang(lang))),
                                    session = session), error = function(e) NULL)
  }, ignoreNULL = TRUE, ignoreInit = TRUE, domain = session)
  if (!is.null(slow_after)) {
    dom_id <- session$ns(id)
    handler <- paste0("ca-slow-notice-", dom_id)
    shiny::insertUI("body", "beforeEnd", immediate = TRUE, session = session,
                    ui = shiny::tags$script(shiny::HTML(.slow_notice_js(
                      dom_id, handler, slow_after,
                      .MODEL_ERROR_TEXT[[shiny::isolate(.model_error_lang(lang))]][["slow"]]))))
    # Language switches later in the session update the text.
    shiny::observe({
      txt <- .MODEL_ERROR_TEXT[[.model_error_lang(lang)]][["slow"]]
      session$sendCustomMessage(handler, list(text = txt))
    }, domain = session)
  }
  invisible(NULL)
}

# Browser side of the slow notice. While a reply is pending shinychat marks the
# input `.shiny-chat-input.disabled`; if that lasts `after` seconds and the last
# message still has no text, a notice appears above the chat input.
.slow_notice_js <- function(dom_id, handler, after, text = "") {
  sprintf('(function(){
  var chatId = %s, after = %d * 1000, text = %s, since = null, box = null;
  if (window.Shiny && Shiny.addCustomMessageHandler)
    Shiny.addCustomMessageHandler(%s, function(m){ text = m.text; if (box) box.textContent = text; });
  function hide(){ if (box) { box.remove(); box = null; } }
  setInterval(function(){
    var chat = document.getElementById(chatId);
    if (!chat) return;
    var busy = chat.querySelector(".shiny-chat-input.disabled");
    var bodies = chat.querySelectorAll(".shiny-chat-message-body");
    var last = bodies.length ? bodies[bodies.length - 1] : null;
    var waiting = busy && (!last || !last.textContent.trim());
    if (!waiting) { since = null; hide(); return; }
    if (since === null) since = Date.now();
    if (!box && Date.now() - since >= after && text) {
      box = document.createElement("div");
      box.className = "ca-slow-notice";
      box.setAttribute("role", "status");
      box.style.cssText = "margin:6px auto;max-width:880px;padding:8px 12px;border-radius:8px;background:#fff7e6;border:1px solid #f5c26b;color:#7a4b00;font-size:0.9em;";
      box.textContent = text;
      var input = chat.querySelector(".shiny-chat-input");
      (input && input.parentNode ? input.parentNode : chat).insertBefore(box, input || null);
    }
  }, 2000);
})();', jsonlite::toJSON(dom_id, auto_unbox = TRUE), as.integer(after),
     jsonlite::toJSON(text, auto_unbox = TRUE), jsonlite::toJSON(handler, auto_unbox = TRUE))
}
