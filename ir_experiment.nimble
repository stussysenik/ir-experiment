# Package
version       = "0.1.0"
author        = "IR Experiment"
description    = "IR Runtime v0 — declarative JSON app runtime with a pure Nim core."
license       = "MIT"
srcDir        = "src"

# Dependencies
requires "nim >= 2.0.0"
# The native shell (M4) vendors the MIT zserge webview.h under src/shell/ and links
# webkit2gtk-4.1 directly — no nimble webview dependency, no disk/asset layout at runtime.

task test, "Run the core + emitter suites on both the C and JS backends":
  exec "nim c -r --hints:off tests/test_core.nim"
  exec "nim js --hints:off -d:nodejs -o:tests/test_core.js tests/test_core.nim"
  exec "node tests/test_core.js"
  exec "nim c -r --hints:off tests/test_intents.nim"
  exec "nim js --hints:off -d:nodejs -o:tests/test_intents.js tests/test_intents.nim"
  exec "node tests/test_intents.js"
  exec "nim c -r --hints:off tests/test_bundle.nim"
  exec "nim js --hints:off -d:nodejs -o:tests/test_bundle.js tests/test_bundle.nim"
  exec "node tests/test_bundle.js"
