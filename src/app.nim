## `nim js` web entry (§M2, extended §M6.d). Embeds the reference IR at build time (no
## server / no fetch needed — works from file://), mounts it, brings up the devtools panels,
## and exposes the runtime hooks the shell and the Playwright suites drive.

when not defined(js):
  {.error: "app.nim is the JS entry; build with `nim js`".}

import std/json
import ir/[types, parse, state]
import renderer/dom
import renderer/panels

const irJson = staticRead("../fixtures/meal-shamer.ir.json")

var renderer: Renderer

proc setRootError(msg: string) {.used.} =
  {.emit: "document.getElementById('root').textContent = `msg`;".}

proc setThemeHook(t: cstring) =
  if renderer != nil:
    setTheme(renderer, $t)

proc sendPersist() =
  ## §3.8 — every commit the page makes (a tap, an input, an in-process intent) is *offered* to
  ## the shared store, tagged with the rev it was based on, and the host compare-and-swaps it.
  ## Offered, not written: a tap cannot be replayed against fresher state (its action list ran
  ## against `$item`/`$index` scope the file knows nothing about), so if it lost a race it must
  ## yield to the authority rather than clobber it.
  if renderer == nil or renderer.applying: return
  sendIntent(cstring($(%*{
    "cmd": "persist",
    "appId": renderer.ir.metaId,
    "rev": renderer.rev,
    "screen": renderer.current,
    "state": renderer.store.state})))

proc sendInstall(mode, irText: string) =
  ## After any mount: hand the host this version's capability surface (the document, so the
  ## installed intents are always the head version's) and the state the *mount semantics* —
  ## `new` resets, `morph` carries forward (§M5.b/§M6.c) — decided it starts from. The file
  ## follows the renderer here, which is what keeps the mount rules in exactly one place.
  if renderer == nil: return
  sendIntent(cstring($(%*{
    "cmd": "install",
    "mode": mode, ## boot | mount | remount
    "appId": renderer.ir.metaId,
    "ir": irText,
    "screen": renderer.current,
    "state": renderer.store.state})))

proc applyStateHook(t: cstring) =
  ## The host handing us the authoritative snapshot: someone moved the shared store — another
  ## process, an assistant, a widget — and this projection has to catch up.
  try:
    if renderer == nil: return
    let snap = parseJson($t)
    applyState(renderer, snap{"rev"}.getInt, snap{"screen"}.getStr, snap["state"])
  except CatchableError as e:
    setRootError("Bad snapshot: " & e.msg)

proc applyRevHook(rev: int) =
  ## The host accepted our write and this is the rev it landed at. No redraw: the projection is
  ## already correct — it only needed a fresh base for the next compare-and-swap.
  if renderer != nil:
    renderer.rev = rev

proc adopt(r: Renderer, ir: string, mode: string) =
  ## Every mount hands the devtools the two artifacts of this version: the live store (State)
  ## and the document that produced it (IR) — the latter as *generated*, never as mutated.
  renderer = r
  attachStore(r.store)
  setHeadIR(parseJson(ir))
  r.store.subscribe(proc() = sendPersist())
  sendInstall(mode, ir)

proc mountIRHook(t: cstring) =
  ## Mount a freshly-generated IR document with RESET semantics (a `new` edit, and the mount
  ## side of a checkout): a fresh store from that version's `state`. Invalid IR surfaces its
  ## pathed error instead of crashing.
  try:
    let ir = parseIRString($t)
    adopt(newRenderer(ir, "root"), $t, "mount")
  except CatchableError as e:
    setRootError("Invalid IR: " & e.msg)

proc remountIRHook(t: cstring) =
  ## Morph the running app into a new IR while PRESERVING overlapping state (§M5.b): a
  ## `morph` edit reshapes structure/theme without wiping the user's data.
  try:
    let ir = parseIRString($t)
    adopt(remountIR(renderer, ir, "root"), $t, "remount")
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
  adopt(newRenderer(ir, "root"), irJson, "boot")
  {.emit: "window.__setTheme = function(t){ `setThemeHook`(t); };".}
  {.emit: "window.__mountIR = function(t){ `mountIRHook`(t); };".}
  {.emit: "window.__remountIR = function(t){ `remountIRHook`(t); };".}
  {.emit: """window.__applyState = function(s){
    `applyStateHook`(typeof s === 'string' ? s : JSON.stringify(s));
  };""".}
  {.emit: "window.__applyRev = function(n){ `applyRevHook`(n); };".}
  {.emit: """window.__runIntent = function(id, args){
    var json = (typeof args === 'string') ? args : JSON.stringify(args === undefined ? {} : args);
    return `runIntentHook`(id, json);
  };""".}
  {.emit: "window.__ready = true;".}
  notifyReady()

boot()
