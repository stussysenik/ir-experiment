## `nim js` web entry (§M2). Embeds the reference IR at build time (no server / no
## fetch needed — works from file://), mounts it, and exposes runtime hooks used by
## the theme-swap demo and the Playwright suites.

when not defined(js):
  {.error: "app.nim is the JS entry; build with `nim js`".}

import ir/parse
import renderer/dom

const irJson = staticRead("../fixtures/meal-shamer.ir.json")

var renderer: Renderer

proc setRootError(msg: string) {.used.} =
  {.emit: "document.getElementById('root').textContent = `msg`;".}

proc setThemeHook(t: cstring) =
  if renderer != nil:
    setTheme(renderer, $t)

proc mountIRHook(t: cstring) =
  ## Mount a freshly-generated IR document with RESET semantics (first generation): a fresh
  ## store from the new IR's `state`. Invalid IR surfaces its pathed error instead of crashing.
  try:
    let ir = parseIRString($t)
    renderer = newRenderer(ir, "root")
  except CatchableError as e:
    setRootError("Invalid IR: " & e.msg)

proc remountIRHook(t: cstring) =
  ## Morph the running app into a new IR while PRESERVING overlapping state (§M5.b): a
  ## second prompt reshapes structure/theme without wiping the user's data.
  try:
    let ir = parseIRString($t)
    renderer = remountIR(renderer, ir, "root")
  except CatchableError as e:
    setRootError("Invalid IR: " & e.msg)

proc boot() =
  let ir = parseIRString(irJson)
  renderer = newRenderer(ir, "root")
  {.emit: "window.__setTheme = function(t){ `setThemeHook`(t); };".}
  {.emit: "window.__mountIR = function(t){ `mountIRHook`(t); };".}
  {.emit: "window.__remountIR = function(t){ `remountIRHook`(t); };".}
  {.emit: "window.__ready = true;".}

boot()
