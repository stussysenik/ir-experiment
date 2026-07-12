## Native webview shell (§M4).
##
## A single self-contained binary: the web assets (index shell, CSS, the `nim js` build)
## are embedded at compile time with `staticRead` and served to the webview as a base64
## data: URL — no disk layout dependency, no local server. A prompt bar calls back into
## native code, which runs the Claude generation loop and injects the resulting IR via
## `window.__mountIR`.
##
## Uses the vendored MIT zserge webview (src/shell/webview.h) linked against
## webkit2gtk-4.1 (the nimble `webview` package pins 4.0, which is not present here; 4.1
## is API-compatible). Build: nim c -d:release --opt:size -d:ssl.

when defined(js):
  {.error: "shell/main is the native target".}

import std/[json, base64, os, strutils]
import ../gen/provider

# --- webview binding (old struct-based C API) ------------------------------

{.passc: "-DWEBVIEW_STATIC -DWEBVIEW_IMPLEMENTATION -DWEBVIEW_GTK=1".}
{.passc: "-I" & currentSourcePath().parentDir.}
when defined(linux):
  {.passc: staticExec("pkg-config --cflags gtk+-3.0 webkit2gtk-4.1").}
  {.passl: staticExec("pkg-config --libs gtk+-3.0 webkit2gtk-4.1").}

const wvHeader = currentSourcePath().parentDir / "webview.h"

type
  WebviewObj {.importc: "struct webview", header: wvHeader, bycopy.} = object
    url {.importc.}: cstring
    title {.importc.}: cstring
    width {.importc.}: cint
    height {.importc.}: cint
    resizable {.importc.}: cint
    debug {.importc.}: cint
    externalInvokeCb {.importc: "external_invoke_cb".}: proc(w: ptr WebviewObj, arg: cstring) {.cdecl.}
  Webview = ptr WebviewObj

proc webviewInit(w: Webview): cint {.importc: "webview_init", header: wvHeader.}
proc webviewLoop(w: Webview, blocking: cint): cint {.importc: "webview_loop", header: wvHeader.}
proc webviewEval(w: Webview, js: cstring): cint {.importc: "webview_eval", header: wvHeader.}
proc webviewExit(w: Webview) {.importc: "webview_exit", header: wvHeader.}

# --- embedded assets -------------------------------------------------------

const
  appCss = staticRead("../../web/app.css")
  appJs = staticRead("../../web/app.js")

const promptBar = """
<div id="genbar" style="position:sticky;top:0;z-index:9;display:flex;gap:8px;
  align-items:center;padding:12px 16px;background:var(--surface,#eee);
  border-bottom:2px solid var(--muted,#999)">
  <form id="gen-form" style="display:flex;gap:8px;flex:1">
    <input id="gen-input" placeholder="Describe an app… e.g. a habit tracker"
      style="flex:1;padding:8px 10px;font:inherit"/>
    <button type="submit" style="padding:8px 14px;font:inherit">Generate</button>
  </form>
  <span id="gen-status" style="color:var(--muted,#999);font:italic 13px serif"></span>
</div>"""

const glueJs = """
(function(){
  var f=document.getElementById('gen-form');
  if(f) f.addEventListener('submit',function(e){
    e.preventDefault();
    var v=document.getElementById('gen-input').value||'';
    if(!v.trim())return;
    if(window.__genStatus)window.__genStatus('Summoning the runtime…');
    window.external.invoke(JSON.stringify({cmd:'generate',prompt:v}));
  });
  window.__genStatus=function(s){var el=document.getElementById('gen-status');if(el)el.textContent=s;};
})();"""

proc pageHtml(): string =
  "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">" &
  "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" &
  "<title>IR Runtime</title><style>" & appCss & "</style></head><body>" &
  promptBar & "<div id=\"root\"></div>" &
  "<script>" & appJs & "</script><script>" & glueJs & "</script></body></html>"

proc dataUrl(): string =
  "data:text/html;base64," & base64.encode(pageHtml())

# --- native <- JS bridge ----------------------------------------------------

var prov: Provider
var logFile: string
var mounted = false ## first successful generate resets (#root empty); later ones morph.

var busy = false ## generation blocks the UI thread; ignore re-entrant submits while it runs.

proc setStatus(w: Webview, msg: string) =
  discard webviewEval(w, cstring("window.__genStatus(" & $(%msg) & ")"))
  # The generate call below blocks this (the UI) thread, so pump the loop non-blocking
  # until the status actually paints — otherwise the window just looks hung.
  for _ in 1 .. 12: discard webviewLoop(w, 0)

proc missingKeyName(): string =
  ## Name whichever key the resolved provider needs (both, when none is available).
  case prov.name
  of "cerebras": "CEREBRAS_API_KEY"
  of "anthropic": "ANTHROPIC_API_KEY"
  else: "CEREBRAS_API_KEY or ANTHROPIC_API_KEY"

proc onInvoke(w: ptr WebviewObj, arg: cstring) {.cdecl.} =
  ## Receives window.external.invoke payloads from the prompt bar.
  var req: JsonNode
  try: req = parseJson($arg)
  except CatchableError: return
  if req{"cmd"}.getStr != "generate": return
  if busy: return
  let prompt = req{"prompt"}.getStr
  if prov.key.len == 0:
    setStatus(w, "No " & missingKeyName() & " set — cannot generate.")
    return
  setStatus(w, "Asking " & prov.name.capitalizeAscii & " (" & prov.model & ")…")
  busy = true
  let outcome = prov.call(prov.key, prompt, logFile, nil)
  busy = false
  if outcome.valid:
    let irText = $outcome.ir
    # first generation resets; a second prompt morphs the app, preserving overlapping state.
    let hook = if mounted: "window.__remountIR(" else: "window.__mountIR("
    discard webviewEval(w, cstring(hook & $(%irText) & ")"))
    mounted = true
    setStatus(w, "Rendered (attempt " & $outcome.attempts & ").")
  else:
    let why = if outcome.errorPaths.len > 0: outcome.errorPaths[^1] else: "unknown error"
    setStatus(w, "Could not produce valid IR: " & why)

proc main() =
  prov = resolveProvider()
  logFile = getEnv("IR_GEN_LOG", "gen/log.jsonl")
  let url = dataUrl()
  var wv = WebviewObj(
    url: cstring(url),
    title: cstring("Mamma's Meal Shamer — IR Runtime"),
    width: 980, height: 760, resizable: 1, debug: 0,
    externalInvokeCb: onInvoke)
  if webviewInit(addr wv) != 0:
    quit("failed to initialize webview (is a display available?)", 1)
  while webviewLoop(addr wv, 1) == 0: discard
  webviewExit(addr wv)

when isMainModule:
  main()
