#!/usr/bin/env bash
# M9 acceptance: the bundle — the OS is willing to look inside this app.
#
# M8 proved the runtime side of the capability surface: an intent fired from another process
# reaches the shared store through the same `runIntent` a tap uses, and Swift executes it for
# real. And the app was still invisible to the assistant, because a bare Mach-O at
# build/mealshamer is not a thing LaunchServices can index.
#
# M9 produces the artifact, and this script is where that stops being a claim:
#
#   (a) the bundle is a FUNCTION OF THE DOCUMENT — its identifier is meta.id, and the AppIntents
#       metadata the OS will read names the three intents the document declares;
#   (b) the signature verifies;
#   (c) LAUNCHSERVICES ITSELF returns the bundle — the assertion is the OS's answer, not ours;
#   (d) M8 does not regress: a separate process still moves the store the bundled app reads.
#
# What this script does NOT claim: that the words leaving your mouth are verified by an exit
# code. "Hey Siri, mark a meal cooked" is a human act against a system service, and no CI script
# can speak it. Everything up to the microphone is below; the last step is hand-verified, and
# this script says so rather than letting a green exit imply it.
set -euo pipefail

export PATH="$HOME/.local/bin:$HOME/.nimble/bin:$PATH"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

step() { printf '\n\033[1m▶ %s\033[0m\n' "$*"; }
ok()   { printf '\033[32m✓ %s\033[0m\n' "$*"; }
die()  { printf '\033[31m✗ %s\033[0m\n' "$*"; exit 1; }

if [ "$(uname -s)" != "Darwin" ]; then
  echo "SKIP: M9 is an Apple bundle. The emitter's laws still ran under m9.b on this host"
  echo "      (tests/test_bundle.nim, both backends); packaging it needs macOS + Xcode."
  exit 0
fi
command -v swiftc >/dev/null 2>&1 || die "no swiftc — M9 cannot build the app binary"
security find-identity -v -p codesigning | grep -q "valid identities found" \
  || die "no codesigning identity on this host — M9 signs, and refuses to ad-hoc sign (see design)"

APP="build/MealShamer.app"
APPID="com.irruntime.meal-shamer"
CONTENTS="$APP/Contents"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister

step "M9.b  the bundle emitter's laws (a plist is a function of the document, on both backends)"
nim c -r --hints:off --path:src tests/test_bundle.nim >/dev/null
nim js --hints:off -d:nodejs --path:src -o:tests/test_bundle.js tests/test_bundle.nim
node tests/test_bundle.js >/dev/null
ok "Info.plist is emitted, golden-equal, deterministic, and escapes a free-text display name"

step "M9.c  build the app: generated intents + AppMain + the shell as a library, signed, registered"
bash scripts/bundle.sh >/dev/null 2>&1 || die "scripts/bundle.sh failed"
ok "$APP ($(du -sh "$APP" | cut -f1)) — built, signed, registered"

step "M9.a  the bundle is a FUNCTION OF THE DOCUMENT (identifier, executable, intent metadata)"
plutil -lint "$CONTENTS/Info.plist" >/dev/null || die "Info.plist does not parse"
GOT_ID="$(plutil -extract CFBundleIdentifier raw "$CONTENTS/Info.plist")"
[ "$GOT_ID" = "$APPID" ] || die "CFBundleIdentifier is '$GOT_ID', not '$APPID' (meta.id)"
# The binary must honour the plist's own claim; otherwise LSMinimumSystemVersion is a lie.
vtool -show-build-version "$CONTENTS/MacOS/MealShamer" | grep -q "minos 13.0" \
  || die "the binary's minimum OS does not match LSMinimumSystemVersion 13.0"
ACTIONS="$CONTENTS/Resources/Metadata.appintents/extract.actionsdata"
[ -f "$ACTIONS" ] || die "no AppIntents metadata in the bundle — the OS would see no capabilities"
for i in MealShamerMarkCookedIntent MealShamerNoteOnMealIntent MealShamerOpenGroceryListIntent; do
  strings "$ACTIONS" | grep -q "$i" || die "$i is absent from the metadata the OS will read"
done
ok "identifier = meta.id; the metadata the OS reads names all three DECLARED intents"

step "M9.c  the signature verifies"
codesign --verify --deep --strict "$APP" 2>/dev/null || die "signature does not verify"
ok "codesign --verify --deep --strict"

step "M9.c  LAUNCHSERVICES returns this bundle — the OS's answer, not ours"
# Buffer the dump rather than piping it into `grep -q`: -q exits at the first match, lsregister
# takes SIGPIPE, and under `set -o pipefail` the pipeline then reports failure on a SUCCESSFUL
# match. That bug had this gate declaring the app unregistered while the OS knew it perfectly
# well — a false negative, but the same class of lie as a false positive.
LSDUMP="$("$LSREGISTER" -dump 2>/dev/null || true)"
grep -q "$APPID" <<<"$LSDUMP" \
  || die "LaunchServices does not know $APPID — the intents are indexed for no one"
ok "the OS's own database has $APPID"

step "M9.d  M8 does not regress: a separate process still moves the bundled app's store"
[ -x build/irstore ] || nim c --threads:on -d:release --hints:off -o:build/irstore src/host/cli.nim >/dev/null
STORE_HOME="$(mktemp -d)"
export IR_RUNTIME_HOME="$STORE_HOME"
rev() { build/irstore get meal-shamer | python3 -c 'import json,sys; print(json.load(sys.stdin)["rev"])'; }
build/irstore init fixtures/meal-shamer.ir.json >/dev/null
BEFORE="$(rev)"
build/irstore dispatch meal-shamer markCooked '{"mealIndex":2}' >/dev/null
AFTER="$(rev)"
unset IR_RUNTIME_HOME
rm -rf "$STORE_HOME"
[ "$AFTER" -eq "$((BEFORE + 1))" ] || die "re-homing main broke M8: rev $BEFORE -> $AFTER"
ok "the shell gave up \`main\` and the cross-process loop is untouched (rev $BEFORE -> $AFTER)"

printf '\n\033[1mNOT PROVEN HERE\033[0m — needs a human and a microphone:\n'
printf '  that SIRI, spoken to, invokes these intents. Everything up to the microphone is above:\n'
printf '  the bundle is signed, LaunchServices has indexed it, and the metadata it indexed names\n'
printf '  the three intents the IR document declares. What a green exit does not show you is a\n'
printf '  person saying the sentence. Open Shortcuts.app and look for them — see README.\n'
