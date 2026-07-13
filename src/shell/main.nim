## Native webview shell (§M4, rearchitected §M6.a). A single self-contained binary: the web
## assets (renderer + devtools panels, built by `nim js`) are embedded at compile time and
## served as a base64 data: URL — no disk layout dependency, no local server.
##
## The one ownership rule, from which the rest of this file follows:
##
##     **`webviewEval` is called from the main (GTK) thread only.**
##
## M4 ran the whole generate+repair loop inside `onInvoke`, i.e. on the UI thread, so the
## window could not repaint until the HTTP round-trip — and up to 6×65 s of rate-limit
## back-off — had finished. Observability was not a missing feature; it was unreachable by
## construction. Here a worker thread runs the loop and posts serialized `GenEvent`s to a
## `Channel`, waking the UI thread through `webview_dispatch` (thread-safe: it hands the call
## to GTK's idle queue). The UI thread drains the channel, forwards each event to the page,
## and owns everything else: the graph, the history files, and every `eval`.
##
## Cancel does not abort the socket (non-goal). It bumps a generation counter: the UI is free
## immediately, and the worker's eventual result is dropped as stale by both sides.
##
## Build: nim c --threads:on -d:release -d:ssl --opt:size.

when defined(js):
  {.error: "shell/main is the native target".}

import std/[json, os, strutils, times, atomics, httpclient]
import ../gen/provider
import ../gen/history
import ./chrome

# --- webview binding (old struct-based C API) ------------------------------

{.passc: "-DWEBVIEW_STATIC -DWEBVIEW_IMPLEMENTATION".}
{.passc: "-I" & currentSourcePath().parentDir.}
when defined(linux):
  {.passc: "-DWEBVIEW_GTK=1".}
  {.passc: staticExec("pkg-config --cflags gtk+-3.0 webkit2gtk-4.1").}
  {.passl: staticExec("pkg-config --libs gtk+-3.0 webkit2gtk-4.1").}
elif defined(macosx):
  {.passc: "-DWEBVIEW_COCOA=1 -x objective-c".}
  {.passl: "-framework Cocoa -framework WebKit".}

const wvHeader = currentSourcePath().parentDir / "webview.h"

type
  ConstCstring {.importc: "const char *", nodecl.} = cstring
    ## The header types the invoke callback's argument as `const char *`. Nim's `cstring`
    ## is `char *`, which clang rejects as an incompatible function-pointer type when the
    ## Cocoa backend compiles this as Objective-C. Naming the const form keeps both
    ## backends' signatures exact rather than silencing the diagnostic.

  WebviewObj {.importc: "struct webview", header: wvHeader, bycopy.} = object
    url {.importc.}: cstring
    title {.importc.}: cstring
    width {.importc.}: cint
    height {.importc.}: cint
    resizable {.importc.}: cint
    debug {.importc.}: cint
    externalInvokeCb {.importc: "external_invoke_cb".}: proc(w: ptr WebviewObj, arg: ConstCstring) {.cdecl.}
  Webview = ptr WebviewObj
  DispatchFn = proc(w: Webview, arg: pointer) {.cdecl.}

proc webviewInit(w: Webview): cint {.importc: "webview_init", header: wvHeader.}
proc webviewLoop(w: Webview, blocking: cint): cint {.importc: "webview_loop", header: wvHeader.}
proc webviewEval(w: Webview, js: cstring): cint {.importc: "webview_eval", header: wvHeader.}
proc webviewDispatch(w: Webview, fn: DispatchFn, arg: pointer) {.importc: "webview_dispatch",
                                                                 header: wvHeader.}
proc webviewExit(w: Webview) {.importc: "webview_exit", header: wvHeader.}

# --- state -----------------------------------------------------------------

var
  evChan: Channel[string] ## worker → UI, serialized events. The only thing that crosses.
  activeGen: Atomic[int]  ## bumped on every submit and on cancel; older events are stale.
  wv: Webview             ## read by the worker solely to wake the UI thread

  ## main thread only:
  prov: Provider
  session: Graph
  histDir: string
  logFile: string
  busy = false

# --- talking to the page (main thread only) --------------------------------

proc evalJs(w: Webview, fn, jsonArg: string) =
  discard webviewEval(w, cstring(fn & "(" & $(%jsonArg) & ")"))

proc pushEvent(w: Webview, ev: JsonNode) = evalJs(w, "window.__genEvent", $ev)
proc pushTimeline(w: Webview) = evalJs(w, "window.__timeline", $session.timelineJson)
proc notice(w: Webview, msg: string) =
  ## The shell's own voice, on the same stream as the loop's — so it lands in the activity
  ## log too, instead of in a status line that the next event overwrites without trace.
  pushEvent(w, %*{"ev": "notice", "msg": msg})

proc mountVersion(w: Webview, mode: EditMode, ir: JsonNode) =
  ## The *mount* half of an edit mode (§M6.c) — the only place a mode is interpreted:
  ##   new    → reset the store from the version's own state
  ##   morph  → carry overlapping top-level state forward (§M5.b)
  ## A checkout mounts with `new` semantics on purpose: time travel must be deterministic,
  ## so you land on the version as it was generated, not as some later store left it.
  let hook = case mode
             of emNew: "window.__mountIR"
             of emMorph: "window.__remountIR"
  evalJs(w, hook, $ir)

proc missingKeyName(): string =
  case prov.name
  of "cerebras": "CEREBRAS_API_KEY"
  of "anthropic": "ANTHROPIC_API_KEY"
  else: "CEREBRAS_API_KEY or ANTHROPIC_API_KEY"

# --- draining the worker (main thread; woken by webview_dispatch) ----------

proc handleEvent(w: Webview, msg: string) =
  var ev: JsonNode
  try: ev = parseJson(msg)
  except CatchableError: return
  if ev{"gen"}.getInt != activeGen.load:
    return ## a cancelled or superseded run still talking — its result no longer exists
  case ev{"ev"}.getStr
  of "__accepted":
    ## Persist first, then mount, then say so: a crash can leave a version on disk that was
    ## never rendered, but never a rendered version that was never recorded.
    busy = false
    let mode = try: parseEnum[EditMode](ev{"mode"}.getStr) except ValueError: emNew
    let ir = ev{"ir"}
    var id: string
    try:
      id = session.addVersion(ev{"parent"}.getStr, mode, ev{"prompt"}.getStr,
                              prov.name, prov.model,
                              now().format("yyyy-MM-dd'T'HH:mm:ss"), ir)
      saveVersion(histDir, session[id])
    except CatchableError as e:
      notice(w, "could not record this version: " & e.msg)
      return
    mountVersion(w, mode, ir)
    pushEvent(w, %*{"ev": "accepted", "attempts": ev{"attempts"}.getInt, "versionId": id})
    pushTimeline(w)
  of "failed":
    busy = false
    pushEvent(w, ev)
  else:
    pushEvent(w, ev) ## attemptStart / rateLimited / attemptResult, verbatim

proc drain(w: Webview) =
  while true:
    let (ok, msg) = evChan.tryRecv()
    if not ok: break
    handleEvent(w, msg)

proc onDispatch(w: Webview, arg: pointer) {.cdecl.} =
  drain(w)

# --- the worker ------------------------------------------------------------

proc worker(payload: string) {.thread.} =
  ## Everything here is derived from the payload string or from the environment — no GC'd
  ## globals cross the boundary, and nothing here touches the page.
  let job = try: parseJson(payload) except CatchableError: return
  let gen = job{"gen"}.getInt
  let prov = resolveProvider() ## resolved here, not shared: keeps the thread arg pure strings

  proc post(ev: JsonNode) =
    var e = ev
    e["gen"] = %gen
    {.cast(gcsafe).}:
      evChan.send($e)
      if wv != nil: webviewDispatch(wv, onDispatch, nil)

  proc sink(ev: JsonNode) =
    ## The loop's terminal events are held back: the UI thread re-emits them once the version
    ## has an id, so "Rendered v4" cannot appear before v4 exists.
    if ev{"ev"}.getStr notin ["accepted", "failed"]: post(ev)

  let o = prov.call(prov.key, job{"prompt"}.getStr, job{"context"}.getStr,
                    job{"logFile"}.getStr, sink)

  {.cast(gcsafe).}:
    if activeGen.load != gen: return ## cancelled while we were talking to the model
  if o.valid:
    post(%*{"ev": "__accepted", "attempts": o.attempts, "ir": o.ir,
            "mode": job{"mode"}, "parent": job{"parent"}, "prompt": job{"prompt"}})
  else:
    post(%*{"ev": "failed", "errors": %o.errorPaths})

var workers: seq[ptr Thread[string]]

proc spawnWorker(payload: string) =
  var live: seq[ptr Thread[string]]
  for t in workers: ## reap the finished (including any the user cancelled)
    if t[].running: live.add t
    else:
      joinThread(t[])
      deallocShared(t)
  workers = live
  let t = cast[ptr Thread[string]](allocShared0(sizeof(Thread[string])))
  createThread(t[], worker, payload)
  workers.add t

# --- intents in (main thread) ----------------------------------------------

proc onGenerate(w: Webview, req: JsonNode) =
  if busy:
    notice(w, "One generation at a time — cancel the running one first.")
    return
  let prompt = req{"prompt"}.getStr.strip()
  if prompt.len == 0: return
  if prov.key.len == 0:
    notice(w, "No " & missingKeyName() & " set — cannot generate.")
    return

  var mode = if req{"mode"}.getStr == "morph": emMorph else: emNew
  var parent, context: string
  if mode == emMorph:
    if session.head.len > 0 and session.head in session:
      parent = session.head
      context = $session[session.head].ir ## produce: reshape *this*, do not reinvent
    else:
      mode = emNew ## nothing generated yet — there is nothing to morph
      notice(w, "Nothing to morph yet — generating a new app from this prompt.")

  discard activeGen.fetchAdd(1)
  busy = true
  spawnWorker($ %*{"gen": activeGen.load, "prompt": prompt, "mode": $mode,
                   "parent": parent, "context": context, "logFile": logFile})

proc onCheckout(w: Webview, req: JsonNode) =
  if busy:
    notice(w, "Still generating — cancel first, then check out a version.")
    return
  let id = req{"id"}.getStr
  try:
    session.checkout(id)
  except GraphError as e:
    notice(w, e.msg)
    return
  writeHead(histDir, id)
  mountVersion(w, emNew, session[id].ir)
  pushTimeline(w)
  notice(w, "Checked out " & id & " — generating from here starts a branch.")

proc onReady(w: Webview) =
  pushTimeline(w)
  if session.head.len > 0 and session.head in session:
    mountVersion(w, emNew, session.headVersion.ir)
    notice(w, "Restored " & session.head & " from this session's history.")
  if prov.key.len == 0:
    notice(w, "No " & missingKeyName() & " set — cannot generate.")

proc onInvoke(w: ptr WebviewObj, arg: ConstCstring) {.cdecl.} =
  ## Every intent from the page arrives here, on the UI thread.
  var req: JsonNode
  try: req = parseJson($arg)
  except CatchableError: return
  case req{"cmd"}.getStr
  of "ready": onReady(w)
  of "generate": onGenerate(w, req)
  of "checkout": onCheckout(w, req)
  of "cancel":
    if not busy: return
    discard activeGen.fetchAdd(1) ## whatever is in flight is now answering a dead question
    busy = false
    pushEvent(w, %*{"ev": "cancelled"})
  else: discard

# --- main ------------------------------------------------------------------

proc main() =
  prov = resolveProvider()
  logFile = getEnv("IR_GEN_LOG", "gen/log.jsonl")
  histDir = historyDir()
  session = loadGraph(histDir) ## the session survives a restart
  evChan.open()
  activeGen.store(0)

  ## Prime httpclient's lazily-created global SSL context here, on the main thread, while no
  ## worker exists. Cancel can leave one worker in flight as the next starts, and two threads
  ## racing to create that context is the one data race the gcsafe transports cannot rule out.
  close(newHttpClient())

  let url = dataUrl()
  var win = WebviewObj(
    url: cstring(url),
    title: cstring("IR Runtime"),
    width: 1360, height: 860, resizable: 1, debug: 0,
    externalInvokeCb: onInvoke)
  if webviewInit(addr win) != 0:
    quit("failed to initialize webview (is a display available?)", 1)
  wv = addr win
  while webviewLoop(wv, 1) == 0: discard ## blocking: the worker wakes us via dispatch
  webviewExit(wv)
  evChan.close()

when isMainModule:
  main()
