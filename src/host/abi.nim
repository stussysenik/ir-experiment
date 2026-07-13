## The C ABI over the IR core (§3.8) — `libirruntime`.
##
## This is the seam Swift crosses. `IRRuntime.dispatch` in the emitted App Intents `dlopen`s
## this library and calls the one function below; the process it runs in may have no window,
## no webview, and no relationship to a running app. That is the point: an assistant invokes a
## capability whether or not you happen to have the app open.
##
##   const char *ir_dispatch(const char *appId, const char *intentId, const char *argsJson);
##     ""  → applied and committed to the shared store
##     msg → the runtime's pathed error; nothing was written
##
## One function, because one function is what the surface needs. The store's location comes
## from the environment inside Nim, so no caller has to know the on-disk layout.

when defined(js):
  {.error: "host/abi.nim is native-only".}

import std/json
import ./dispatch

proc nimMain() {.importc: "NimMain", cdecl.}

var
  booted = false
  lastResult: string ## Owned by the library; valid until the next call. The caller never frees.

proc boot() =
  ## `--app:lib` does not run Nim's initialisation for us: the first call through the ABI must.
  if not booted:
    nimMain()
    booted = true

proc irDispatch(appId, intentId, argsJson: cstring): cstring
               {.exportc: "ir_dispatch", dynlib, cdecl.} =
  boot()
  try:
    let raw = (if argsJson == nil: "" else: $argsJson)
    let args = if raw.len == 0: newJObject() else: parseJson(raw)
    discard dispatchIntent($appId, $intentId, args)
    lastResult = ""
  except CatchableError as e:
    # A bad call is *reported*, never half-applied — `mutate` raised before it wrote.
    lastResult = e.msg
  cstring(lastResult)
