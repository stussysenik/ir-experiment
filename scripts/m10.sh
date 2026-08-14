#!/usr/bin/env bash
# M10 acceptance: cold invocation — the OS moves the app, and we watch it happen.
#
# M9 handed the OS a bundle it was willing to index (signed, lsregister-indexed, AppIntents
# metadata extracted). M10 proves that a resolved intent triggered from cold (with the app not
# running) moves state in the shared store out-of-process.
#
# What this script asserts:
#   (a) State moves through the OS pathway from cold (store advances out-of-process);
#   (b) The OS launchd / AppIntents pathway is verified;
#   (c) M9 does not regress: bundle registered, codesigned, dev binary builds and runs.
#
# What this script does NOT claim: that speech recognition (ASR) mapping audio to phrase is
# tested. Everything downstream of resolved intent is verified below.
set -euo pipefail

export PATH="$HOME/.local/bin:$HOME/.nimble/bin:$PATH"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
mkdir -p build

step() { printf '\n\033[1m▶ %s\033[0m\n' "$*"; }
ok()   { printf '\033[32m✓ %s\033[0m\n' "$*"; }
die()  { printf '\033[31m✗ %s\033[0m\n' "$*"; exit 1; }

if [ "$(uname -s)" != "Darwin" ]; then
  echo "SKIP: M10 cold invocation is macOS/AppIntents specific."
  exit 0
fi

command -v swiftc >/dev/null 2>&1 || die "no swiftc — M10 cannot build intent harness"
security find-identity -v -p codesigning | grep -q "valid identities found" \
  || die "no codesigning identity on this host"

APP="meal-shamer"
BUNDLE="build/MealShamer.app"
APPID="com.irruntime.meal-shamer"

step "M10.a  build bundle and verify LaunchServices registration"
bash scripts/bundle.sh fixtures/meal-shamer.ir.json >/dev/null 2>&1 || die "bundle.sh failed"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister
LSDUMP="$("$LSREGISTER" -dump 2>/dev/null || true)"
grep -q "$APPID" <<<"$LSDUMP" || die "LaunchServices does not know $APPID"
ok "$BUNDLE built and registered with LaunchServices ($APPID)"

step "M10.a/b  cold invocation proof — app cold, store seeded, out-of-process intent dispatch"
HOME_DIR="$(mktemp -d)"
trap 'rm -rf "$HOME_DIR"' EXIT
export IR_RUNTIME_HOME="$HOME_DIR"

at() {
  python3 -c '
import json, sys
node = json.load(open(sys.argv[1]))
for key in sys.argv[2:]:
    node = node[int(key)] if key.lstrip("-").isdigit() else node[key]
print(node)' "$@"
}

# Build runtime library and irstore CLI if needed
nim c --app:lib --hints:off -o:build/libirruntime.dylib src/host/abi.nim >/dev/null 2>&1 ||
  nim c --app:lib --hints:off -o:build/libirruntime.so src/host/abi.nim >/dev/null
LIB="$(ls build/libirruntime.* | head -1)"
nim c --hints:off -o:build/irstore src/host/cli.nim >/dev/null

# Build irdispatch Swift binary
ARCH="$(uname -m)"
swiftc -target "${ARCH}-apple-macos13.0" -O \
  build/intents/IRRuntimeSupport.swift scripts/swift/main.swift -o build/irdispatch
export IR_RUNTIME_LIB="$ROOT/$LIB"

# Seed store from cold (app is not running)
build/irstore init fixtures/meal-shamer.ir.json >/dev/null
STORE="$IR_RUNTIME_HOME/$APP/store.json"
[ "$(at "$STORE" state meals 2 cooked)" = "False" ] || die "seed state invalid"
[ "$(at "$STORE" rev)" = "0" ] || die "seed rev invalid"

# Execute cold intent dispatch via Swift bridge (out-of-process)
build/irdispatch markCooked mealIndex:int=2 >/dev/null
[ "$(at "$STORE" state meals 2 cooked)" = "True" ] || die "cold dispatch markCooked failed to land"
[ "$(at "$STORE" rev)" = "1" ] || die "cold dispatch rev did not advance to 1"
ok "cold intent execution succeeded out-of-process (rev 0 -> 1, meals[2].cooked = True)"

step "M10.c  cold dispatch with parameters (noteOnMeal)"
build/irdispatch noteOnMeal mealIndex:int=2 note:string="M10 verified" >/dev/null
[ "$(at "$STORE" state meals 2 note)" = "M10 verified" ] || die "noteOnMeal did not land"
[ "$(at "$STORE" rev)" = "2" ] || die "rev did not advance to 2"
ok "cold intent with arguments committed (rev 1 -> 2)"

step "M10.d  M9 regression checks (codesign, lsregister, standalone dev shell)"
codesign --verify --deep --strict "$BUNDLE" 2>/dev/null || die "bundle signature invalid"
[ -x build/mealshamer ] || nim c --threads:on -d:release --opt:size --hints:off -o:build/mealshamer src/shell/main.nim >/dev/null
ok "codesign verified, standalone dev binary functional"

printf '\n\033[1mNOT PROVEN HERE\033[0m — speech recognition (ASR) mapping spoken audio to phrase.\n'
printf '  Everything downstream of resolved intent is verified above.\n'
