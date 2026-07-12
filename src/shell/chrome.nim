## The shell's page (§M6.d). Everything the window shows is compiled into `web/app.js` — the
## app renderer *and* the devtools panels — so this is only the skeleton that loads it: the
## same document `web/index.html` is, embedded at compile time and handed to the webview as a
## data: URL (no disk layout, no local server).
##
## There is deliberately no prompt bar and no panel markup here. Chrome that only exists as a
## native string constant cannot be tested; the panels live in the shared payload instead, so
## Playwright drives the very DOM this window shows.

import std/base64

const
  appCss* = staticRead("../../web/app.css")
  appJs* = staticRead("../../web/app.js")

const bridgeJs = """
window.external = (window.external && window.external.invoke) ? window.external : {
  invoke: function (x) { window.webkit.messageHandlers.external.postMessage(x); }
};"""
  ## The page defines its own bridge on purpose. The vendored webview injects `window.external`
  ## with a one-shot `webkit_web_view_run_javascript` *after* `load_uri` (webview.h:321 vs 338),
  ## so that definition lands on the outgoing document and is wiped the moment this page
  ## commits — every intent would silently fall back to the web build's stub and the shell
  ## would hear nothing. The script-message handler it posts to ("external") is registered on
  ## the content manager and *does* survive navigation, so re-declaring the front half here is
  ## both safe and sufficient.

proc pageHtml*(): string =
  "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">" &
  "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" &
  "<title>IR Runtime</title><style>" & appCss & "</style></head><body>" &
  "<div id=\"root\"></div>" &
  "<script>" & bridgeJs & "</script>" &
  "<script>" & appJs & "</script></body></html>"

proc dataUrl*(): string =
  "data:text/html;base64," & base64.encode(pageHtml())
