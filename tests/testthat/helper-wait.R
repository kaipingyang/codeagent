# Run the later event loop (and, with `flush`, a test session's reactive
# flush) until `cond()` is TRUE or `timeout` seconds have passed. The default
# condition waits until the later queue is empty. Returns, invisibly, whether
# the condition was met; a caller that needs it asserts on that.
# `tolerate_errors`: ignore an error from a stray callback another test left
# in the shared global loop.
wait_until <- function(cond = function() later::loop_empty(), timeout = 5, step = 0.01,
                       flush = NULL, tolerate_errors = FALSE) {
  deadline <- Sys.time() + timeout
  repeat {
    if (tolerate_errors) tryCatch(later::run_now(step), error = function(e) NULL)
    else later::run_now(step)
    if (is.function(flush)) flush()
    if (isTRUE(cond())) return(invisible(TRUE))
    if (Sys.time() >= deadline) return(invisible(FALSE))
  }
}
