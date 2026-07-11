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
  ## Mount a freshly-generated IR document (used by the native shell after a successful
  ## generate). Invalid IR surfaces its pathed error instead of crashing.
  try:
    let ir = parseIRString($t)
    renderer = newRenderer(ir, "root")
  except CatchableError as e:
    setRootError("Invalid IR: " & e.msg)

proc boot() =
  let ir = parseIRString(irJson)
  renderer = newRenderer(ir, "root")
  {.emit: "window.__setTheme = function(t){ `setThemeHook`(t); };".}
  {.emit: "window.__mountIR = function(t){ `mountIRHook`(t); };".}
  {.emit: "window.__ready = true;".}

boot()
