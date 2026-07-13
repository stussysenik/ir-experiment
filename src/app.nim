## `nim js` web entry (§M2, extended §M6.d). Embeds the reference IR at build time (no
## server / no fetch needed — works from file://), mounts it, brings up the devtools panels,
## and exposes the runtime hooks the shell and the Playwright suites drive.

when not defined(js):
  {.error: "app.nim is the JS entry; build with `nim js`".}

import std/json
import ir/parse
import renderer/dom
import renderer/panels

const irJson = staticRead("../fixtures/meal-shamer.ir.json")

var renderer: Renderer

proc setRootError(msg: string) {.used.} =
  {.emit: "document.getElementById('root').textContent = `msg`;".}

proc setThemeHook(t: cstring) =
  if renderer != nil:
    setTheme(renderer, $t)

proc adopt(r: Renderer, ir: string) =
  ## Every mount hands the devtools the two artifacts of this version: the live store (State)
  ## and the document that produced it (IR) — the latter as *generated*, never as mutated.
  renderer = r
  attachStore(r.store)
  setHeadIR(parseJson(ir))

proc mountIRHook(t: cstring) =
  ## Mount a freshly-generated IR document with RESET semantics (a `new` edit, and the mount
  ## side of a checkout): a fresh store from that version's `state`. Invalid IR surfaces its
  ## pathed error instead of crashing.
  try:
    let ir = parseIRString($t)
    adopt(newRenderer(ir, "root"), $t)
  except CatchableError as e:
    setRootError("Invalid IR: " & e.msg)

proc remountIRHook(t: cstring) =
  ## Morph the running app into a new IR while PRESERVING overlapping state (§M5.b): a
  ## `morph` edit reshapes structure/theme without wiping the user's data.
  try:
    let ir = parseIRString($t)
    adopt(remountIR(renderer, ir, "root"), $t)
  except CatchableError as e:
    setRootError("Invalid IR: " & e.msg)

proc runIntentHook(id: cstring, argsJson: cstring): cstring =
  ## §M7.b — the capability surface, addressable from outside the app. Whatever calls this
  ## (a shortcut, a widget, a background job, the console) is not touching the UI: it names
  ## an intent and hands over arguments, and the store the UI renders from moves. Returns ""
  ## on success, or the runtime's pathed error — a bad call is reported, never half-applied.
  try:
    if renderer == nil: return cstring("no app is mounted")
    dispatchIntent(renderer, $id, parseJson($argsJson))
    cstring("")
  except CatchableError as e:
    cstring(e.msg)

proc boot() =
  mountPanels()
  let ir = parseIRString(irJson)
  adopt(newRenderer(ir, "root"), irJson)
  {.emit: "window.__setTheme = function(t){ `setThemeHook`(t); };".}
  {.emit: "window.__mountIR = function(t){ `mountIRHook`(t); };".}
  {.emit: "window.__remountIR = function(t){ `remountIRHook`(t); };".}
  {.emit: """window.__runIntent = function(id, args){
    var json = (typeof args === 'string') ? args : JSON.stringify(args === undefined ? {} : args);
    return `runIntentHook`(id, json);
  };""".}
  {.emit: "window.__ready = true;".}
  notifyReady()

boot()
