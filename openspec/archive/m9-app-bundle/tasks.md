# M9 tasks

## 9.a — The shell stops owning `main`
- [x] Refactor `src/shell/main.nim`: body → `proc runShell()`; keep `isMainModule` producing
      `build/mealshamer` exactly as today (m1–m8 must not regress).
- [x] `src/shell/lib.nim`: `ir_shell_main() {.exportc, cdecl.}` → `NimMain()`; `runShell()`.
- [x] Build `build/libirshell.a` (`nim c --app:staticlib --threads:on -d:release`).
- [x] Verify the standalone `build/mealshamer` still builds and runs (regression gate).

## 9.b — The bundle is emitted from the document
- [x] `src/gen/bundle.nim`: pure `emitInfoPlist(doc): string` — `CFBundleIdentifier` = `meta.id`,
      `CFBundleName` = `meta.title`, `CFBundleExecutable`, `LSMinimumSystemVersion` 13.0.
- [x] Golden: `fixtures/golden/bundle/Info.plist`; re-emitting an unchanged document reproduces it
      byte for byte (same law as the Swift emitter).
- [x] `tests/test_bundle.nim` — the emitter is a function of the document; a second document
      yields a second identifier.

## 9.c — Compile, extract, assemble, sign, register
- [x] `scripts/swift/AppMain.swift` — the app's entry point: `ir_shell_main()`.
- [x] `schema/appintents-protocols.json` — the fixed protocol list for const-gathering.
- [x] `scripts/bundle.sh` — swiftc (+ const values) → `appintentsmetadataprocessor` → assemble
      `build/MealShamer.app` → `codesign` → `lsregister`.

## 9.d — The gate
- [x] `scripts/m9.sh`:
  - [x] (a) `Info.plist` parses; `CFBundleIdentifier` == `meta.id`; `extract.actionsdata` names
        `MealShamerMarkCookedIntent`, `MealShamerNoteOnMealIntent`, `MealShamerOpenGroceryListIntent`.
  - [x] (b) `codesign --verify --deep --strict` passes.
  - [x] (c) `lsregister -dump` returns the bundle for `meta.id` — **the OS's answer, not ours**.
  - [x] (d) M8 does not regress: `irstore dispatch markCooked` from another process still moves
        the store that the bundled app reads.
  - [x] Print the **NOT PROVEN HERE** block: the spoken sentence needs a human and a microphone.
- [x] `scripts/verify.sh m9` runs m1–m8 then m9; skips cleanly on non-macOS hosts.

## 9.e — Record it
- [x] SPEC §M9 + README: what landed, what is hand-verified, and the honest state of the risk
      recorded in the proposal (did the non-`NSApplication` binary service a cold invocation?).
- [ ] **NOT DONE — needs a human.** Hand-verify: Shortcuts.app lists the three intents; run one;
      the window moves. No CI script can speak a sentence and no macOS CLI enumerates
      app-provided `AppShortcuts`, so this is the one box a green `verify.sh m9` does not tick.
      The proposal's `NSApplication` risk stays open until it is.
