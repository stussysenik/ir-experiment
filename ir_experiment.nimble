# Package
version       = "0.1.0"
author        = "IR Experiment"
description    = "IR Runtime v0 — declarative JSON app runtime with a pure Nim core."
license       = "MIT"
srcDir        = "src"
bin           = @["app"]
installExt    = @["nim"]

# Dependencies
requires "nim >= 2.0.0"
# webview is required only for the native shell (M4); installed on demand by verify.sh m4.

task test, "Run the core test suite on both the C and JS backends":
  exec "nim c -r --hints:off tests/test_core.nim"
  exec "nim js --hints:off -d:nodejs -o:tests/test_core.js tests/test_core.nim"
  exec "node tests/test_core.js"
