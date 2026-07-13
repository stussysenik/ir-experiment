# M9 design — the bundle

## The one forced decision: Swift owns `main`

An AppIntent is not a message the OS delivers to a running process. It is a **type the OS looks
up inside an app's main executable**, having found it through metadata indexed from that app's
bundle. That single fact fixes the architecture and leaves nothing to taste:

- The generated `MealShamerIntents.swift` must be **compiled into `Contents/MacOS/MealShamer`**.
- Therefore the app's main executable is a Swift binary.
- Therefore the Nim shell — which currently *is* the executable — must stop owning `main`.

The shell does not otherwise change. `src/shell/main.nim` keeps its window, its webview, its
generator worker, its `Channel` + `webview_dispatch` ownership rule, and its store watcher. It
grows one export and loses its `isMainModule` entry point:

```
src/shell/main.nim   proc runShell()                  # everything it already did
src/shell/lib.nim    proc ir_shell_main() {.exportc.} # NimMain(); runShell()
```

Built with `nim c --app:staticlib` → `build/libirshell.a`. Swift links it, and takes over the
`{.passl.}` frameworks the Nim binary used to pass itself (`-framework Cocoa -framework WebKit`).

`build/mealshamer` (the standalone Nim exe) **stays**, built from the same `runShell()`. It is
the dev loop — no signing, no bundle, instant `nim c && run` — and m1–m8's gates keep pointing at
it unchanged. M9 adds an artifact; it does not replace one. Two entry points over one body is the
cheap, honest shape here, and it means M9 cannot regress the eight milestones underneath it.

## Metadata extraction, without an `.xcodeproj`

Spiked and confirmed on this host (Xcode 26.4) **before this design was written** — the pipeline
is not a hope:

```
swiftc -c -wmo -parse-as-library \
       -emit-const-values-path MealShamer.swiftconstvalues \
       -Xfrontend -const-gather-protocols-file -Xfrontend protocols.json \
       IRRuntimeSupport.swift MealShamerIntents.swift

appintentsmetadataprocessor \
       --module-name MealShamer --target-triple <arch>-apple-macos13.0 \
       --source-file-list sources.txt --swift-const-vals-list constvals.txt \
       --output Contents/Resources --force
```

→ `Metadata.appintents/{extract.actionsdata, version.json}`, and the spike's `extract.actionsdata`
contained `MealShamerMarkCookedIntent`, `MealShamerNoteOnMealIntent`,
`MealShamerOpenGroceryListIntent`. `protocols.json` is a fixed list of the AppIntents protocols to
gather (`AppIntent`, `AppShortcutsProvider`, `AppEntity`, …) — checked in, not generated: it
describes *Apple's framework*, not our document, so it is not the emitter's business.

The gate asserts the three intent names appear in `extract.actionsdata`. That is the assertion
that matters, because it can only pass if the metadata was derived from the *generated* Swift,
which was derived from the *document*.

## The bundle is a function of the document

```
build/MealShamer.app/Contents/
  Info.plist                          # CFBundleIdentifier = meta.id, CFBundleName = meta.title
  MacOS/MealShamer                    # Swift main + generated intents + libirshell.a
  Resources/Metadata.appintents/      # extracted from the generated Swift
```

`Info.plist` is emitted by `src/gen/bundle.nim` from the parsed IR, next to `src/gen/intents.nim`
which already emits the Swift. Nothing in the bundle is hand-authored per-app; a different
document yields a different app. This is the project's whole thesis applied to packaging, and it
is why the plist is generated rather than committed — a committed plist would be a lie about
where the app comes from.

`LSUIElement` is **not** set: the app has a window, and the assistant launching it to service an
intent is expected to be able to show it (`openGroceryList` navigates the UI — a background-only
app would make that intent meaningless, the same hollow-capability trap §M8 caught with `screen`).

## Signing and registration

`codesign --force --sign <Apple Development identity> --identifier <meta.id>` — a development
identity, not Developer ID: this is a local demo on the build host, and claiming otherwise would
be a distribution story M9 is not telling. `lsregister -f` registers it; the gate then greps
`lsregister -dump` for the bundle path, so the passing assertion is **the OS's answer**, not ours.

Ad-hoc signing (`-s -`) is deliberately *not* used: unsigned/ad-hoc bundles are indexed
inconsistently by LaunchServices for AppIntents, and a gate that passes on an artifact the
assistant would reject is worse than no gate.

## What this design refuses to do

- **No `.xcodeproj`.** The spike proved it is unnecessary. Adding one would move the build
  description into a binary blob no one reviews and make the emitter's output un-diffable.
- **No second interpreter, no new IPC.** M8's `dlopen` → `ir_dispatch` → shared store path is
  untouched. M9 adds packaging around code that already works; if it needed to change the runtime,
  the runtime would have been wrong.
- **No `.entitlements` beyond what signing requires.** Siri/Shortcuts discovery of AppIntents does
  not need one; adding entitlements speculatively would be cargo cult.
