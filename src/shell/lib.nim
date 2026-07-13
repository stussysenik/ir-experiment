## §M9 — the shell as a library, so Swift can own `main`.
##
## An App Intent is not a message delivered to a running process: it is a *type the OS looks up
## inside an app bundle's main executable*. So in `MealShamer.app` the main executable is Swift
## (it carries the generated intents), and the shell — window, webview, generator, store watcher —
## is linked into it as a static library and entered through the one symbol below.
##
## The shell's body did not change. `build/mealshamer` still calls the same `runShell()` directly;
## this file adds an entry point, it does not add behaviour.
##
## Build: nim c --app:staticlib --threads:on -d:release -d:ssl --opt:size -o:build/libirshell.a

when defined(js):
  {.error: "shell/lib is the native target".}

import ./main

proc NimMain() {.importc, cdecl.}
  ## Emitted by Nim for `--app:staticlib`. It initializes the runtime (GC, globals, the module
  ## init code every `var` above depends on). Calling into Nim before it has run is undefined —
  ## so this is the first thing the app does, ahead of any window.

proc ir_shell_main() {.exportc, cdecl.} =
  NimMain()
  runShell()
