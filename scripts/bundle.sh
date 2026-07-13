#!/usr/bin/env bash
# §M9 — build MealShamer.app: the artifact the OS is willing to look inside.
#
# Every step here exists because of one fact: an App Intent is a *type the OS looks up inside an
# app bundle's main executable*. So the Swift binary carrying the generated intents has to BE the
# app, the Nim shell is linked into it as a library, and the intent metadata has to be extracted
# into the bundle where LaunchServices will find it.
#
# No .xcodeproj. The extraction below is driven with bare swiftc + the toolchain's
# appintentsmetadataprocessor, which keeps the build a reviewable script and keeps the emitted
# artifacts a diffable function of the IR document.
#
# Usage: scripts/bundle.sh [<ir.json>]        (default: fixtures/meal-shamer.ir.json)
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.local/bin:$HOME/.nimble/bin:$PATH"

IR="${1:-fixtures/meal-shamer.ir.json}"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macos13.0"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
TOOLCHAIN="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain"
AIMP="$TOOLCHAIN/usr/bin/appintentsmetadataprocessor"
XCODE_BUILD="$(xcodebuild -version | sed -n 's/^Build version //p')"

# The app's name and identifier are functions of the document, so ask the emitter, don't guess.
APP_NAME="$(python3 -c "
import json,sys
i = json.load(open('$IR'))['meta']['id']
print(''.join(p.capitalize() for p in i.split('-')))")"
APP="build/${APP_NAME}.app"
CONTENTS="$APP/Contents"

echo "==> emitting the capability surface and the bundle's Info.plist from $IR"
rm -rf "$APP" build/intents
nim c --hints:off -o:build/emit src/gen/emit.nim
build/emit "$IR" build/intents "$CONTENTS/Info.plist"

echo "==> building the shell as a static library (it no longer owns main)"
# The deployment target is pinned to match the Swift side. Without it clang builds the Nim
# objects for the host's macOS and the linker warns that they are newer than the 13.0 target —
# which would make `LSMinimumSystemVersion 13.0` in the emitted plist a false claim. The plist is
# a function of the document; the binary has to actually honour it.
nim c --app:staticlib --threads:on -d:release --opt:size --hints:off \
  --passC:-mmacosx-version-min=13.0 --passL:-mmacosx-version-min=13.0 \
  -o:build/libirshell.a src/shell/lib.nim

echo "==> compiling the app binary: generated intents + AppMain + libirshell"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
# -wmo + -emit-const-values-path is what makes the intents *extractable*: swiftc records the
# compile-time-known values of every type conforming to the AppIntents protocols listed in
# schema/appintents-protocols.json, and the metadata processor reads exactly that.
swiftc -c -wmo -parse-as-library -O \
  -target "$TARGET" -sdk "$SDK" \
  -module-name "$APP_NAME" \
  -emit-const-values-path "build/${APP_NAME}.swiftconstvalues" \
  -Xfrontend -const-gather-protocols-file -Xfrontend schema/appintents-protocols.json \
  build/intents/IRRuntimeSupport.swift \
  build/intents/MealShamerIntents.swift \
  scripts/swift/AppMain.swift \
  -o "build/${APP_NAME}.o"

swiftc -target "$TARGET" -sdk "$SDK" \
  "build/${APP_NAME}.o" build/libirshell.a \
  -framework Cocoa -framework WebKit \
  -o "$CONTENTS/MacOS/${APP_NAME}"

echo "==> extracting AppIntents metadata into the bundle"
printf '%s\n%s\n' "$PWD/build/intents/IRRuntimeSupport.swift" \
                  "$PWD/build/intents/MealShamerIntents.swift" > build/aimp-sources.txt
echo "$PWD/build/${APP_NAME}.swiftconstvalues" > build/aimp-constvals.txt
"$AIMP" \
  --output "$CONTENTS/Resources" \
  --toolchain-dir "$TOOLCHAIN" \
  --module-name "$APP_NAME" \
  --sdk-root "$SDK" \
  --xcode-version "$XCODE_BUILD" \
  --platform-family macOS \
  --deployment-target 13.0 \
  --target-triple "$TARGET" \
  --source-file-list build/aimp-sources.txt \
  --swift-const-vals-list build/aimp-constvals.txt \
  --force

echo "==> signing"
# A development identity, not Developer ID: this is a local demo on the build host, and signing
# it as though it were distributable would be a claim M9 is not making. Ad-hoc (`-s -`) is
# deliberately NOT used — LaunchServices indexes ad-hoc bundles' AppIntents inconsistently, and a
# gate that goes green on an artifact the assistant would reject is worse than no gate at all.
IDENTITY="${IR_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk 'NR==1 {print $2}')}"
[ -n "$IDENTITY" ] || { echo "no codesigning identity on this host"; exit 1; }
codesign --force --sign "$IDENTITY" --timestamp=none "$APP"

echo "==> registering with LaunchServices"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister
"$LSREGISTER" -f "$PWD/$APP"

echo "built $APP"
