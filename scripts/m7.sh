#!/usr/bin/env bash
# M7 acceptance: the IR has a capability surface, and it compiles.
#
#   (a) the contract + dispatch hold on BOTH backends (the intent runtime is core, not a
#       renderer feature);
#   (b) the emitter is a pure function of the document — re-emitting the reference app
#       reproduces the committed golden Swift byte for byte;
#   (c) that Swift is real: it typechecks against Apple's actual AppIntents framework.
#
# (c) is the step that keeps this honest. Without a Swift toolchain the script says so and
# still exits 0 (same graceful skip as the no-API-key scorecard) — but then M7's central
# claim is only *asserted*, not *proven*, on that host, and the message says that too.
#
# What this script does NOT claim: that Siri invokes these intents in a shipping app. The
# emitted `IRRuntime.dispatch` has a frozen signature and an empty implementation; binding it
# to a live, shared store is M9. M7 proves the compiler, not the deployment.
set -euo pipefail

export PATH="$HOME/.local/bin:$HOME/.nimble/bin:$PATH"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
mkdir -p build

step() { printf '\n\033[1m▶ %s\033[0m\n' "$*"; }
ok()   { printf '\033[32m✓ %s\033[0m\n' "$*"; }

GOLDEN="fixtures/golden/intents"
OUT="build/intents"

step "M7.a/b  contract + dispatch on the C backend (nim c -r)"
nim c -r --hints:off tests/test_core.nim >/dev/null
ok "intents parse, params bind, bad calls are pathed errors and never mutate (C)"

step "M7.a/b  the same, on the JS backend"
nim js --hints:off -d:nodejs -o:tests/test_core.js tests/test_core.nim
node tests/test_core.js >/dev/null
ok "same contract, same dispatch, same errors (JS)"

step "M7.c  the emitter is pure and deterministic (C backend)"
nim c -r --hints:off tests/test_intents.nim >/dev/null
ok "golden equality, escaping, declared-not-inferred types (C)"

step "M7.c  the emitter compiles the same bytes on the JS backend"
nim js --hints:off -d:nodejs -o:tests/test_intents.js tests/test_intents.nim
node tests/test_intents.js >/dev/null
ok "which backend compiled the compiler is not observable in its output (JS)"

step "M7.c  emit the reference app's capability surface, and diff it against golden"
rm -rf "$OUT"
nim c --hints:off -o:build/emit src/gen/emit.nim
build/emit fixtures/meal-shamer.ir.json "$OUT"
diff -ru "$GOLDEN" "$OUT"
ok "emitted Swift is byte-identical to $GOLDEN (no drift)"

step "M7.d  typecheck the emitted Swift against the real AppIntents framework"
if ! command -v swiftc >/dev/null 2>&1; then
  echo "SKIP: no swiftc on PATH — the emitted Swift was NOT typechecked on this host."
  echo "      Golden equality still ran, so the compiler is verified; its output is only"
  echo "      asserted to be valid Swift. Run this on macOS with Xcode to close that gap."
elif ! xcrun --show-sdk-version >/dev/null 2>&1; then
  echo "SKIP: swiftc is present but no macOS SDK is available — AppIntents cannot be resolved."
else
  SDK_MAJOR="$(xcrun --show-sdk-version | cut -d. -f1)"
  if [ "$SDK_MAJOR" -lt 13 ]; then
    echo "SKIP: macOS SDK $SDK_MAJOR is older than 13 — AppIntents did not exist yet."
  else
    ARCH="$(uname -m)"
    swiftc -typecheck -parse-as-library -target "${ARCH}-apple-macos13.0" "$OUT"/*.swift
    ok "the generated App Intents typecheck against AppIntents (${ARCH}, macOS 13 target)"
  fi
fi
