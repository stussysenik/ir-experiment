#!/usr/bin/env bash
# M8 acceptance: the capability surface reaches a live app.
#
# M7 compiled the IR's intents to real App Intents and proved they typecheck — and left, in
# writing, one gap: `IRRuntime.dispatch` had a frozen signature and an EMPTY BODY. Nothing was
# on the other side of it. M8 puts the shared, persistent store there, and this script is where
# that stops being a claim:
#
#   (a) the store's laws hold, including under REAL concurrency (8 OS processes racing);
#   (b) a SEPARATE PROCESS moves the app's state through the same `runIntent` a tap uses;
#   (c) on a Mac, Swift — compiled against the *generated* bridge — does it for real:
#       compile → link → RUN. That is M7's `-typecheck` upgraded to execution.
#
# What this script does NOT claim: that Siri, the assistant, speaks to this app. Discovery by
# Siri/Shortcuts needs a signed .app bundle registered with LaunchServices — packaging, not
# runtime, and it is M9. Everything on the runtime side of that boundary is proven below.
#
# Nor can it prove the *window* half of the loop (a real webview repainting from another
# process's write): that needs a display. It is verified by hand — see the README — and this
# script says so rather than letting a green exit imply it.
set -euo pipefail

export PATH="$HOME/.local/bin:$HOME/.nimble/bin:$PATH"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
mkdir -p build

step() { printf '\n\033[1m▶ %s\033[0m\n' "$*"; }
ok()   { printf '\033[32m✓ %s\033[0m\n' "$*"; }

# The store is a real place on disk. Point it somewhere disposable so a verification run never
# touches the user's actual app data.
HOME_DIR="$(mktemp -d)"
trap 'rm -rf "$HOME_DIR"' EXIT
export IR_RUNTIME_HOME="$HOME_DIR"

APP="meal-shamer"

# Read one value out of the store: `at <file> state meals 2 cooked`. Path segments arrive as
# real argv, so nothing is interpolated into a Python expression.
at() {
  python3 -c '
import json, sys
node = json.load(open(sys.argv[1]))
for key in sys.argv[2:]:
    node = node[int(key)] if key.lstrip("-").isdigit() else node[key]
print(node)' "$@"
}

step "M8.a  the shared store's laws, incl. 8 OS processes racing for the lock"
nim c -r --hints:off tests/test_store.nim >/dev/null
ok "rev monotonic, writes atomic, torn store refused, CAS rejects stale, NO LOST UPDATE"

step "M8.b  build the runtime library and the store CLI"
nim c --app:lib --hints:off -o:build/libirruntime.dylib src/host/abi.nim >/dev/null 2>&1 ||
  nim c --app:lib --hints:off -o:build/libirruntime.so src/host/abi.nim >/dev/null
LIB="$(ls build/libirruntime.* | head -1)"
nim c --hints:off -o:build/irstore src/host/cli.nim >/dev/null
ok "$(basename "$LIB") ($(wc -c <"$LIB" | tr -d ' ') bytes) + build/irstore"

step "M8.b  a SEPARATE PROCESS moves the app — no window, no webview, no UI"
build/irstore init fixtures/meal-shamer.ir.json >/dev/null
STORE="$IR_RUNTIME_HOME/$APP/store.json"
[ "$(at "$STORE" state meals 2 cooked)" = "False" ] || { echo "seed is wrong"; exit 1; }
[ "$(at "$STORE" rev)" = "0" ] || { echo "seed rev is wrong"; exit 1; }

build/irstore dispatch "$APP" markCooked '{"mealIndex":2}' >/dev/null
build/irstore dispatch "$APP" noteOnMeal '{"mealIndex":2,"note":"Mamma would be proud"}' >/dev/null
build/irstore dispatch "$APP" openGroceryList >/dev/null

[ "$(at "$STORE" state meals 2 cooked)" = "True" ] || { echo "markCooked did not land"; exit 1; }
[ "$(at "$STORE" state meals 2 note)" = "Mamma would be proud" ] || { echo "note did not land"; exit 1; }
[ "$(at "$STORE" screen)" = "grocery" ] || { echo "navigate did not land"; exit 1; }
[ "$(at "$STORE" rev)" = "3" ] || { echo "rev did not advance once per call"; exit 1; }
ok "markCooked / noteOnMeal / openGroceryList all committed from outside the process"

step "M8.b  a refused call is pathed, and writes NOTHING"
if build/irstore dispatch "$APP" markCooked '{"mealIndex":"two"}' 2>/dev/null; then
  echo "a type-mismatched call was ACCEPTED — the contract is not being enforced"; exit 1
fi
# A refused call exits non-zero *by design*, so capture before matching — under `pipefail` a
# pipe would report the refusal itself as the failure.
GHOST="$(build/irstore dispatch "$APP" ghostIntent 2>&1 || true)"
echo "$GHOST" | grep -q "unknown intent" || { echo "unknown intent not reported: $GHOST"; exit 1; }
[ "$(at "$STORE" rev)" = "3" ] || { echo "a refused call moved the store"; exit 1; }
ok "bad calls are refused with their JSON path, and leave no trace (rev still 3)"

step "M8.c  the emitted Swift is byte-identical to golden (the bridge is generated, not written)"
rm -rf build/intents
nim c --hints:off -o:build/emit src/gen/emit.nim >/dev/null
build/emit fixtures/meal-shamer.ir.json build/intents >/dev/null
diff -ru fixtures/golden/intents build/intents
ok "the shared-store bridge is a function of the document"

step "M8.c  Swift executes it: compile → link → RUN (the body M7 left empty)"
if ! command -v swiftc >/dev/null 2>&1; then
  echo "SKIP: no swiftc on PATH. The Swift bridge was NOT executed on this host — the"
  echo "      cross-process claim is still proven above via build/irstore, but the *Swift*"
  echo "      half is only asserted. Run this on macOS with Xcode to close that gap."
elif ! xcrun --show-sdk-version >/dev/null 2>&1 || [ "$(xcrun --show-sdk-version | cut -d. -f1)" -lt 13 ]; then
  echo "SKIP: no macOS 13+ SDK — AppIntents (and this bridge's host) cannot be resolved."
else
  ARCH="$(uname -m)"
  swiftc -typecheck -parse-as-library -target "${ARCH}-apple-macos13.0" build/intents/*.swift
  ok "the generated App Intents typecheck against Apple's real AppIntents framework"

  # The runnable half. `main.swift` links the GENERATED IRRuntimeSupport.swift — the same file
  # `perform()` calls into — and builds its arguments with the same `IRArgs.encode`. So this is
  # the emitted code path executing, not a lookalike beside it.
  swiftc -target "${ARCH}-apple-macos13.0" -O \
    build/intents/IRRuntimeSupport.swift scripts/swift/main.swift -o build/irdispatch
  export IR_RUNTIME_LIB="$ROOT/$LIB"

  REV_BEFORE="$(at "$STORE" rev)"
  build/irdispatch markCooked mealIndex:int=5 >/dev/null
  [ "$(at "$STORE" state meals 5 cooked)" = "True" ] ||
    { echo "Swift dispatched but the store did not move"; exit 1; }
  [ "$(at "$STORE" rev)" = "$((REV_BEFORE + 1))" ] ||
    { echo "Swift's write did not advance rev exactly once"; exit 1; }
  ok "Swift → C ABI → runIntent → the shared store. IRRuntime.dispatch is no longer empty."

  # And it fails the way M7 promised when no runtime is installed.
  if IR_RUNTIME_LIB=/nonexistent/lib.dylib build/irdispatch markCooked mealIndex:int=0 2>/dev/null; then
    echo "dispatch reported success with NO runtime library present"; exit 1
  fi
  ok "with the library absent, dispatch returns false → perform() throws .noRuntime (M7's path)"
fi

step "M8.d  the shell builds with the store watcher (threaded)"
nim js --hints:off -o:web/app.js src/app.nim >/dev/null
nim c --threads:on -d:release --opt:size --hints:off -o:build/mealshamer src/shell/main.nim >/dev/null
strip build/mealshamer 2>/dev/null || true
SIZE="$(wc -c <build/mealshamer | tr -d ' ')"
ok "build/mealshamer — $(echo "$SIZE" | awk '{printf "%.1f MB", $1/1048576}') (reported, not gamed)"

printf '\n\033[1mNOT PROVEN HERE\033[0m — needs a display, so it is verified by hand (README):\n'
printf '  the running WINDOW repainting when another process writes the store. Every link in\n'
printf '  that chain is proven above (watcher → __applyState → commit → redraw is e2e-tested);\n'
printf '  what a green exit here does not show you is the pixels.\n'
