# M9 — The bundle: Siri finds the app

## Why

M8 closed the runtime side of the capability surface. An App Intent invoked from another
process reaches the shared store, `runIntent` replays it under the lock, and the app renders
the result. Every link in that chain is proven by an exit code.

And the app is still invisible to the assistant. M8 said so in writing:

> **What M8 does *not* claim:** that **Siri**, the assistant, speaks to this app. Discovery by
> Siri/Shortcuts needs a signed `.app` bundle whose AppIntents metadata is registered with
> LaunchServices — that is packaging, not runtime, and it is the honest remaining gap
> (**M9 — the bundle**).

The gap is exactly as described: *packaging*. There is no missing runtime capability. What is
missing is an artifact the OS is willing to look inside. Today the shell is a bare Mach-O at
`build/mealshamer` and the generated Swift is compiled into a throwaway test executable
(`build/irdispatch`). Neither is a thing LaunchServices can index, so the intents the IR
declares — which compile, link, run, and move real state — are offered to no one.

M9 produces the artifact. It is the last milestone between the IR and a person saying a
sentence out loud and watching this app move.

## What changes

1. **The Swift binary becomes the app.** This is the one structural change, and it is forced,
   not chosen: the OS launches an app *bundle* and calls the AppIntent types **inside its main
   executable**. The intents cannot live in a side artifact. So `Contents/MacOS/MealShamer` is
   compiled from the *generated* `MealShamerIntents.swift` + `IRRuntimeSupport.swift` plus a
   thin `AppMain.swift`, and the Nim shell — the window, the webview, the generator, the store
   watcher — becomes a **static library** (`libirshell.a`) that Swift calls through one exported
   symbol. Nothing about the shell's behaviour changes; it stops owning `main` and nothing else.

2. **AppIntents metadata is extracted without an Xcode project** (spiked and proven before this
   proposal was written, §Design). `swiftc -c -wmo -parse-as-library -emit-const-values-path`
   emits `.swiftconstvalues`; `appintentsmetadataprocessor` turns those into
   `Contents/Resources/Metadata.appintents`. The repo keeps building with bare `swiftc` and gains
   no `.xcodeproj` — the emitter stays a pure function of the document, and the gate stays a
   shell script.

3. **`Contents/Info.plist` is generated from `meta`**, not hand-written — `CFBundleIdentifier`
   from `meta.id`, `CFBundleName` from `meta.title`. The bundle joins the emitted Swift as
   another artifact that is a *function of the IR document*, which is the property the whole
   project is about. A second document must produce a second app with no hand-editing.

4. **The bundle is signed and registered.** `codesign` with the host's Apple Development
   identity, then `lsregister`. This is what makes the intents *discoverable* rather than merely
   present.

## The claim, and how it becomes an exit code

> **The OS itself — not our test harness — knows this app's intents exist, because we handed it a
> bundle it was willing to index.**

`scripts/m9.sh`, run by `scripts/verify.sh m9` after m1–m8:

- (a) `build/MealShamer.app` is well-formed: `Info.plist` parses, its identifier is `meta.id`,
      and `Contents/Resources/Metadata.appintents/extract.actionsdata` **names all three declared
      intents** — proving the metadata is derived from the document, not from a checked-in blob.
- (b) `codesign --verify --deep --strict` passes on the signed bundle.
- (c) After `lsregister`, the OS's own database returns this bundle for `meta.id` — the assertion
      is made against **`lsregister -dump`, not against a file we wrote**.
- (d) The bundle still *works*: launching `MealShamer.app` opens the window, and
      `build/irstore dispatch markCooked` from a separate process still moves it. M9 must not
      regress M8 while re-homing `main`.

## What M9 will *not* claim

**That the words leaving your mouth are verified by an exit code.** "Hey Siri, mark a meal
cooked" is a *human* act against a *system service*; no CI script can speak it. M9's gate proves
the app is registered and its intents are indexed — everything up to the microphone. The final
step is hand-verified, and `m9.sh` will print what it did not prove rather than letting a green
exit imply it, exactly as M6 did for "the window stays alive" and M8 did for the repainting
window.

## Known risk, recorded before building

The webview shell does not set up an idiomatic `NSApplication`; `webview.h` drives Cocoa itself.
An AppIntent invocation launches the app process, and the AppIntents runtime expects to service
it inside a conventional app lifecycle. **It is not certain this binary will service a cold
invocation cleanly**, and that is the one thing M9 cannot promise in advance.

It is survivable if it bites: `perform()` reaches the store by `dlopen`ing `libirruntime`
(M8's design) and does **not** depend on the app's cooperation, so the state moves regardless;
what could break is the OS's willingness to launch *this particular* binary to run it. If that
happens, the fix is to give the bundle a conventional `NSApplication` entry point and let the
shell's window be opened from it — a change to `AppMain.swift`, not to the IR, the emitter, or
the store. Recording it here so that if M9 lands with an asterisk, the asterisk was predicted
rather than discovered in the summary.
