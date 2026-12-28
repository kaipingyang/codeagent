/* codeagent agent.js — browser-side helpers */

(function () {
  "use strict";

  // ---------------------------------------------------------------------------
  // Syntax-highlight artifact cards that arrive inside chat bubbles
  //
  // The Prism autoloader only highlights what exists at page load. Tool cards
  // are pushed later by shinychat over the WebSocket, so their code blocks were
  // never highlighted and rendered as flat single-colour text. Watch for newly
  // inserted `.toolcard` subtrees and highlight just those.
  //
  // Scope matters: highlightAllUnder() on a whole chat message would also hit
  // the code blocks shinychat already highlighted with highlight.js and replace
  // their `.hljs-*` spans with Prism `.token` spans. Only `.toolcard` subtrees
  // -- which codeagent owns -- are ever passed in.
  // ---------------------------------------------------------------------------
  (function () {
    function highlightCards(root) {
      if (!window.Prism || !Prism.highlightAllUnder) return;
      if (!root || root.nodeType !== 1) return;
      var cards = root.classList && root.classList.contains("toolcard")
        ? [root]
        : (root.querySelectorAll ? root.querySelectorAll(".toolcard") : []);
      for (var i = 0; i < cards.length; i++) {
        if (cards[i].getAttribute("data-toolcard-highlighted")) continue;
        cards[i].setAttribute("data-toolcard-highlighted", "1");
        (function (card) {
          setTimeout(function () {
            try { Prism.highlightAllUnder(card); } catch (e) {}
          }, 0);
        })(cards[i]);
      }
    }

    if (typeof MutationObserver === "undefined") return;
    var observer = new MutationObserver(function (records) {
      for (var i = 0; i < records.length; i++) {
        var added = records[i].addedNodes;
        for (var j = 0; j < added.length; j++) highlightCards(added[j]);
      }
    });
    function start() {
      observer.observe(document.body, { childList: true, subtree: true });
      highlightCards(document.body);
    }
    if (document.readyState === "loading") {
      document.addEventListener("DOMContentLoaded", start);
    } else {
      start();
    }
  })();

  // ---------------------------------------------------------------------------
  // ESC key → interrupt_flag
  // ---------------------------------------------------------------------------
  document.addEventListener("keydown", function (e) {
    if (e.key !== "Escape") return;
    if (typeof Shiny === "undefined" || !Shiny.setInputValue) return;
    Shiny.setInputValue("esc", Date.now(), { priority: "event" });
  });

  // ---------------------------------------------------------------------------
  // Token budget bar + text update
  // ---------------------------------------------------------------------------
  if (typeof Shiny !== "undefined") {
    Shiny.addCustomMessageHandler("update_budget", function (data) {
      // Text: "12,345 tokens" plus "N% context left" when provided.
      var el = document.getElementById("token-budget-text");
      if (el) {
        var t = data.text;
        if (data.percent_left !== null && data.percent_left !== undefined &&
            !isNaN(data.percent_left)) {
          t = data.text + "  \u00b7  " + data.percent_left + "% left";
        }
        el.textContent = t;
      }
      // Bar width from % used; color from the Claude Code warning level when
      // available, else fall back to pct thresholds.
      var pct = data.pct || 0;
      var fill = document.querySelector(".token-budget-bar-fill");
      if (fill) {
        fill.style.width = Math.min(100, Math.max(0, pct)) + "%";
        fill.classList.remove("warn", "danger");
        var level = data.level;
        if (level === "blocking" || level === "error") fill.classList.add("danger");
        else if (level === "warning") fill.classList.add("warn");
        else if (level === undefined) {
          if (pct >= 90) fill.classList.add("danger");
          else if (pct >= 70) fill.classList.add("warn");
        }
      }
    });

    // Legacy bar-only handler (kept for compatibility)
    Shiny.addCustomMessageHandler("update_token_bar", function (pct) {
      var fill = document.querySelector(".token-budget-bar-fill");
      if (!fill) return;
      fill.style.width = Math.min(100, Math.max(0, pct)) + "%";
      fill.classList.remove("warn", "danger");
      if (pct >= 90) fill.classList.add("danger");
      else if (pct >= 70) fill.classList.add("warn");
    });

    // ---------------------------------------------------------------------------
    // Legacy skill-fill path (disabled)
    // Skills now use shinychat::update_chat_user_input() from the server.
    // Keep this block commented for reference/rollback only.
    // ---------------------------------------------------------------------------
    // Shiny.addCustomMessageHandler("fill_skill", function (data) {
    //   var inp = getChatInput();
    //   if (inp) {
    //     inp.value = data.text;
    //     inp.dispatchEvent(new Event("input", { bubbles: true }));
    //     inp.focus();
    //   }
    // });

    // ---------------------------------------------------------------------------
    // Two-phase display: tool returns → immediate push → renderUI replaces
    // ---------------------------------------------------------------------------
    Shiny.addCustomMessageHandler("show_ca_immediate", function (data) {
      var area = document.getElementById("ca_immediate_area");
      if (!area) return;
      area.innerHTML = data.html;
      area.style.display = "block";
      var preview = document.getElementById("main_output");
      if (preview) preview.style.visibility = "hidden";
      if (window.Prism && Prism.highlightAllUnder) {
        setTimeout(function () { try { Prism.highlightAllUnder(area); } catch (e) {} }, 0);
      }
    });

    $(document).on("shiny:value", function (event) {
      if (event.target.id === "main_output") {
        var area = document.getElementById("ca_immediate_area");
        if (area) { area.innerHTML = ""; area.style.display = "none"; }
        event.target.style.visibility = "visible";
        // Re-run Prism highlight on freshly rendered code/diff cards
        if (window.Prism && Prism.highlightAllUnder) {
          setTimeout(function () {
            try { Prism.highlightAllUnder(event.target); } catch (e) {}
          }, 0);
        }
      }
    });

    // ---------------------------------------------------------------------------
    // Opening a tool card in the chat -> input$ca_tool_open = {id} for the host
    // (codeagent_server(on_tool_open =)). shinychat renders a card's body only
    // once it is expanded (later in a big conversation): watch the card until
    // the result's id (data-ca-result) appears, or the card is closed again.
    // ---------------------------------------------------------------------------
    $(document).on("click",
      "#chat button.shiny-chat-tool-group__row, #chat button.shiny-chat-tool-call-row__summary",
      function () {
        var btn = this;
        var scope = btn.closest("li.shiny-chat-tool-call-row") || btn.closest(".shiny-chat-tool-group");
        if (!scope) return;
        var obs = null, timer = null;
        function open() { return btn.getAttribute("aria-expanded") === "true"; }
        function stop() { if (obs) obs.disconnect(); if (timer) clearTimeout(timer); }
        function look() {
          if (!open()) return false;
          var marks = scope.querySelectorAll("[data-ca-result]");
          if (!marks.length) return false;
          stop();
          Shiny.setInputValue("ca_tool_open",
            { id: marks[marks.length - 1].getAttribute("data-ca-result"), nonce: Date.now() },
            { priority: "event" });
          return true;
        }
        setTimeout(function () {
          if (look() || !open()) return;
          obs = new MutationObserver(function () { if (!open()) { stop(); return; } look(); });
          obs.observe(scope, { childList: true, subtree: true, attributes: true });
          obs.observe(btn, { attributes: true });
          timer = setTimeout(stop, 60000);
        }, 50);
      });

    // ---------------------------------------------------------------------------
    // Tool card click → switch Output tab + select result (LiveTFLAI pattern)
    // MutationObserver binds click to shiny-tool-result elements
    // ---------------------------------------------------------------------------
    Shiny.addCustomMessageHandler("bind_tool_card", function (msg) {
      function tryBind() {
        var cards = document.querySelectorAll("shiny-tool-result");
        for (var i = cards.length - 1; i >= 0; i--) {
          var card = cards[i];
          if (!card.getAttribute("data-toolcard-bid")) {
            card.setAttribute("data-toolcard-bid", msg.button_id);
            card.style.cursor = "pointer";
            (function (c, bid) {
              c.addEventListener("click", function () {
                Shiny.setInputValue("select_tool_output", bid, { priority: "event" });
              });
            })(card, msg.button_id);
            return true;
          }
        }
        return false;
      }
      if (tryBind()) return;
      var done = false;
      var tHandle = setTimeout(function () {
        if (!done) observer.disconnect();
      }, 6000);
      var observer = new MutationObserver(function () {
        if (!done && tryBind()) {
          done = true;
          observer.disconnect();
          clearTimeout(tHandle);
        }
      });
      observer.observe(document.body, { childList: true, subtree: true });
    });
  }

  // ---------------------------------------------------------------------------
  // Tool-card interactivity (delegated — right panel re-renders constantly)
  // ---------------------------------------------------------------------------

  // Copy to clipboard
  document.addEventListener("click", function (e) {
    var btn = e.target.closest("[data-toolcard-copy]");
    if (!btn) return;
    var sel = btn.getAttribute("data-toolcard-copy");
    var node = sel ? document.querySelector(sel) : null;
    var text = node ? node.textContent : "";
    if (!text) return;
    var done = function () {
      var old = btn.getAttribute("title");
      btn.classList.add("toolcard-copied");
      btn.setAttribute("title", "Copied");
      setTimeout(function () {
        btn.classList.remove("toolcard-copied");
        btn.setAttribute("title", old || "Copy");
      }, 1200);
    };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(done).catch(function () {});
    } else {
      var ta = document.createElement("textarea");
      ta.value = text; document.body.appendChild(ta); ta.select();
      try { document.execCommand("copy"); done(); } catch (err) {}
      document.body.removeChild(ta);
    }
  });

  // Image zoom (CSS transform on raster PNG)
  function applyToolcardZoom(frame, mode) {
    var img = frame.querySelector(".toolcard-zoomable");
    if (!img) return;
    var scale = parseFloat(frame.getAttribute("data-toolcard-scale") || "1");
    if (mode === "in")  scale = Math.min(8, scale * 1.25);
    if (mode === "out") scale = Math.max(0.25, scale / 1.25);
    if (mode === "fit") scale = 1;
    frame.setAttribute("data-toolcard-scale", scale);
    img.style.transform = "scale(" + scale + ")";
    img.style.transformOrigin = "top left";
  }

  document.addEventListener("click", function (e) {
    var zb = e.target.closest("[data-toolcard-zoom]");
    if (zb) {
      var frame = zb.closest(".toolcard-img-frame");
      if (frame) applyToolcardZoom(frame, zb.getAttribute("data-toolcard-zoom"));
      return;
    }
    var fb = e.target.closest("[data-toolcard-fullscreen]");
    if (fb) {
      var f = fb.closest(".toolcard-img-frame");
      if (f) {
        if (f.requestFullscreen) f.requestFullscreen();
        else f.classList.toggle("toolcard-fullscreen-overlay");
      }
      return;
    }
    var db = e.target.closest("[data-toolcard-download]");
    if (db) {
      var src = db.getAttribute("data-toolcard-src");
      if (src) {
        var a = document.createElement("a");
        a.href = src; a.download = "plot.png";
        document.body.appendChild(a); a.click(); document.body.removeChild(a);
      }
    }
  });

  // ---------------------------------------------------------------------------
  // Disable the chat input while the agent is streaming / busy (server-driven
  // via `ca_input_busy`). shinychat leaves the contenteditable editable during
  // streaming, so we gate it here to prevent overlapping sends.
  // ---------------------------------------------------------------------------
  // The input starts locked: the page is shown before the server has run
  // (deferred tool setup, shinychat's history decision), and a message sent
  // in that window is refused by shinychat and stays in the composer for
  // good. The server unlocks it with the first `ca_input_busy` busy = false.
  // shinychat re-renders the editor, so the lock is re-applied when its
  // contenteditable attribute changes while busy.
  var caInputBusy = true;
  function caApplyInputBusy() {
    var container = document.querySelector("shiny-chat-container");
    if (!container) return;
    var ce = container.querySelector(".shiny-chat-composer [contenteditable]") ||
      container.querySelector("[contenteditable]");
    if (!ce) return;
    var want = caInputBusy ? "false" : "true";
    if (caInputBusy || ce.getAttribute("data-ca-locked") === "true") {
      if (ce.getAttribute("contenteditable") !== want) ce.setAttribute("contenteditable", want);
    }
    if (caInputBusy) ce.setAttribute("data-ca-locked", "true");
    else ce.removeAttribute("data-ca-locked");
    container.toggleAttribute("data-ca-input-busy", caInputBusy);
    var wrap = ce.closest("form") || ce.parentElement;
    if (wrap) {
      wrap.style.opacity = caInputBusy ? "0.55" : "";
      wrap.style.pointerEvents = caInputBusy ? "none" : "";
    }
  }
  if (typeof MutationObserver !== "undefined") {
    new MutationObserver(function () {
      if (caInputBusy) caApplyInputBusy();
    }).observe(document.documentElement, {
      subtree: true, childList: true, attributes: true,
      attributeFilter: ["contenteditable"]
    });
  }
  if (typeof Shiny !== "undefined" && Shiny.addCustomMessageHandler) {
    Shiny.addCustomMessageHandler("ca_input_busy", function (msg) {
      caInputBusy = !!(msg && msg.busy);
      caApplyInputBusy();
    });
  }

  // ---------------------------------------------------------------------------
  // Running tools' progress (server: codeagent_progress()). One line per tool
  // above the chat input: label, step, seconds elapsed (counted here) and the
  // usual duration. A line shows after its delay; "clear" ends the turn.
  // ---------------------------------------------------------------------------
  if (typeof Shiny !== "undefined" && Shiny.addCustomMessageHandler) {
    var caProgress = {};
    var caProgressTimer = null;
    function caProgressRender() {
      var box = document.getElementById("ca_tool_progress");
      if (!box) return;
      var now = Date.now(), html = "", any = false;
      Object.keys(caProgress).forEach(function (id) {
        var p = caProgress[id], secs = Math.floor((now - p.started) / 1000);
        if (secs < p.delay) return;
        any = true;
        var esc = function (x) { var d = document.createElement("div"); d.textContent = x || ""; return d.innerHTML; };
        html += '<div class="ca-tool-progress__row"><span class="spinner-border spinner-border-sm" aria-hidden="true"></span>' +
          '<span class="ca-tool-progress__label">' + esc(p.label) + '</span>' +
          (p.step ? '<span class="ca-tool-progress__step">' + esc(p.step) + '</span>' : '') +
          '<span class="ca-tool-progress__time">' + secs + ' s' + (p.typical ? ' · usually ~' + p.typical + ' s' : '') + '</span></div>';
      });
      box.innerHTML = html;
      box.classList.toggle("ca-tool-progress--on", any);
      if (!Object.keys(caProgress).length && caProgressTimer) { clearInterval(caProgressTimer); caProgressTimer = null; }
    }
    Shiny.addCustomMessageHandler("ca_tool_progress", function (m) {
      if (!m) return;
      if (m.action === "clear") caProgress = {};
      else if (m.action === "start") caProgress[m.id] = { label: m.label, step: m.step, typical: m.typical, delay: m.delay || 0, started: Date.now() };
      else if (m.action === "update" && caProgress[m.id]) { caProgress[m.id].step = m.step; if (m.typical) caProgress[m.id].typical = m.typical; }
      else if (m.action === "done") delete caProgress[m.id];
      if (Object.keys(caProgress).length && !caProgressTimer) caProgressTimer = setInterval(caProgressRender, 1000);
      caProgressRender();
    });
  }

  // ---------------------------------------------------------------------------
  // History: the last reply did not finish, so a typed message is refused
  // (server: .history_watch_hint()). A persistent hint above the composer.
  // ---------------------------------------------------------------------------
  if (typeof Shiny !== "undefined" && Shiny.addCustomMessageHandler) {
    Shiny.addCustomMessageHandler("ca_history_hint", function (msg) {
      document.querySelectorAll("#ca_history_hint").forEach(function (el) {
        el.hidden = !(msg && msg.show);
      });
    });
  }

  // ---------------------------------------------------------------------------
  // Generative UI canvas: mark components whose data frame changed since they
  // were drawn (server-driven via `ca_genui_stale`, a list of instance ids).
  // ---------------------------------------------------------------------------
  if (typeof Shiny !== "undefined" && Shiny.addCustomMessageHandler) {
    Shiny.addCustomMessageHandler("ca_genui_stale", function (msg) {
      var ids = (msg && msg.ids) || [];
      document.querySelectorAll("#ca_genui_canvas .genui-shell").forEach(function (el) {
        var id = el.id.replace(/^ca_genui_shell_/, "");
        el.classList.toggle("genui-stale", ids.indexOf(id) !== -1);
      });
    });
  }

  // ---------------------------------------------------------------------------
  // Click outside the slash-command palette dismisses it (typical autocomplete
  // UX). The palette is `ul.shiny-chat-slash-palette` (light DOM) and closes on
  // Escape, so we send an Escape keydown to the input when the click lands
  // outside both the palette and the input.
  // ---------------------------------------------------------------------------
  document.addEventListener("mousedown", function (e) {
    var palette = document.querySelector(".shiny-chat-slash-palette");
    if (!palette) return;                      // palette not open
    if (palette.contains(e.target)) return;    // clicking an item -> let it select
    var container = document.querySelector("shiny-chat-container");
    var ce = container ? container.querySelector("[contenteditable]") : null;
    if (ce && ce.contains(e.target)) return;   // clicking in the input -> keep open
    if (ce) {
      var opts = { key: "Escape", code: "Escape", keyCode: 27, which: 27, bubbles: true };
      ce.dispatchEvent(new KeyboardEvent("keydown", opts));
      ce.dispatchEvent(new KeyboardEvent("keyup", opts));
    }
  }, true);

})();

// Dialogs (ui_layout = "dsh" settings): [data-ca-dialog="<id>"] opens the
// <dialog> with that id, [data-ca-dialog-close] closes its dialog. Shiny inputs
// inside the dialog stay mounted, so their bindings and values persist.
document.addEventListener('click', function (event) {
  var opener = event.target.closest && event.target.closest('[data-ca-dialog]');
  if (opener) {
    var dlg = document.getElementById(opener.getAttribute('data-ca-dialog'));
    if (dlg && typeof dlg.showModal === 'function' && !dlg.open) dlg.showModal();
    return;
  }
  var closer = event.target.closest && event.target.closest('[data-ca-dialog-close]');
  if (closer) {
    var d = closer.closest('dialog');
    if (d) d.close();
    return;
  }
  // A click on the backdrop (the dialog element itself) closes it.
  if (event.target.tagName === 'DIALOG' && event.target.classList.contains('ca-dialog'))
    event.target.close();
});

// ---- Theme swap keeps the stylesheet order ----------------------------------
// bslib's session$setCurrentTheme() (codeagent_server(themes =)) re-adds the
// theme's stylesheets (Bootstrap, bslib components; href "...?restyle=") at
// the END of <head>. They then override the component and host CSS that came
// after them when the page loaded (shinychat's composer got Bootstrap's
// .form-control box, the send button wrapped). The theme sheets are left
// where Shiny put them -- Shiny finds the old ones to remove by their order --
// and every other stylesheet in front of them moves behind them, so the order
// is again theme first, components and host CSS after.
(function () {
  if (typeof MutationObserver === "undefined" || !document.head) return;
  // a sheet compiled with the theme (Bootstrap, bslib components, shiny's own
  // sass) or one Shiny re-added: never moved
  var isTheme = function (el) {
    var h = (el.getAttribute && el.getAttribute("href")) || "";
    return /bootstrap(\.min)?\.css|bslib-component-css|shiny-sass\.css|[?&]restyle=/.test(h);
  };
  var isSheet = function (el) {
    return (el.tagName === "LINK" && /stylesheet/i.test(el.rel)) || el.tagName === "STYLE";
  };
  var busy = false;
  var reorder = function () {
    if (busy) return;
    var all = Array.prototype.filter.call(document.head.children, isSheet);
    var restyled = all.filter(function (el) { return el.tagName === "LINK" && /[?&]restyle=/.test(el.href); });
    if (!restyled.length) return;
    var lastTheme = all.indexOf(restyled[restyled.length - 1]);
    var behind = all.filter(function (el, i) { return i < lastTheme && !isTheme(el); });
    if (!behind.length) return;
    busy = true;
    behind.forEach(function (el) { document.head.appendChild(el); });
    busy = false;
  };
  new MutationObserver(function (muts) {
    for (var i = 0; i < muts.length; i++) {
      if (muts[i].addedNodes && muts[i].addedNodes.length) { reorder(); return; }
    }
  }).observe(document.head, { childList: true });
})();


// codeagent_chat_ui(empty_below =): starters under the empty chat's input.
document.addEventListener("click", function (ev) {
  var el = ev.target.closest && ev.target.closest(".ca-chat-empty-below .suggestion");
  if (!el || !window.Shiny || !Shiny.setInputValue) return;
  ev.preventDefault();
  var text = (el.dataset.suggestion || el.textContent || "").trim();
  if (text) Shiny.setInputValue("ca_starter", { text: text, at: Date.now() }, { priority: "event" });
});
document.addEventListener("keydown", function (ev) {
  if (ev.key !== "Enter" && ev.key !== " ") return;
  var el = ev.target.closest && ev.target.closest(".ca-chat-empty-below .suggestion");
  if (el) { ev.preventDefault(); el.click(); }
});
