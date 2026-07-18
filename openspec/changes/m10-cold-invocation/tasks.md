# M10 tasks

## 10.a — The spike: can the OS be asked to run the intent without a microphone?
- [ ] From cold (app not running, store seeded to a known value), attempt mechanism (1):
      `shortcuts run` against the `AppShortcut` phrase/short-title. Record whether the CLI
      resolves an app-provided shortcut at all.
- [ ] If (1) fails, attempt mechanism (2): generate a `.shortcut` fixture whose single action is
      one declared intent (keyed by identifier from `extract.actionsdata`), `shortcuts run` it.
- [ ] If (1) and (2) fail, attempt mechanism (3): a signed AppIntents client that resolves the
      intent by identifier and asks the framework to perform it.
- [ ] Record the winning mechanism and its fidelity in `design.md` (append a "Spike result"
      section) — this is the M9-style "spiked and proven before we build the gate" step.

## 10.b — Cold-launch hardening (conditional on 10.a)
- [ ] Observe, during 10.a, whether the OS cold-launches the non-`NSApplication` binary and
      `perform()` runs. Record the answer.
- [ ] **If it does not:** `scripts/swift/AppMain.swift` gains a conventional `NSApplication`
      lifecycle; the shell window opens from `applicationDidFinishLaunching(_:)`; `ir_shell_main()`
      is called from there, not from a bare `main`. IR / emitter / store / standalone dev binary
      untouched.
- [ ] **If it does:** close this item as "not needed," recorded in SPEC §M10 — a stronger result
      than the fix.
- [ ] Regression: `build/mealshamer` (standalone dev binary) still builds and runs; its
      `webview.h`-drives-Cocoa bare-`main` path is unchanged.

## 10.c — Any emitted fixture stays a function of the document (only if 10.a lands on mechanism 2)
- [ ] `.shortcut` fixture is emitted from intent identifiers, not hand-authored.
- [ ] Golden: re-emitting from an unchanged document reproduces it byte for byte (same law as the
      `Info.plist` and Swift emitters).
- [ ] A second document yields a shortcut naming that document's intents, not MealShamer's.

## 10.d — The gate
- [ ] `scripts/m10.sh`:
  - [ ] (a) Seed the store to a known value with the app **not running**; trigger the intent via
        the mechanism 10.a settled on; assert the shared store advanced to the intent's result —
        a write from a process `m10.sh` did not spawn.
  - [ ] (b) Assert the bundle's executable was launched by the OS/`launchd` to service the call
        (checked against the system process list, not a PID we hold).
  - [ ] (c) M9 does not regress: `lsregister -dump` returns the bundle; `codesign --verify --deep
        --strict` passes; the standalone dev binary builds and runs.
  - [ ] Print the **NOT PROVEN HERE** block, now one line: speech recognition mapping spoken words
        to the phrase is Apple's ASR and is not gated here. Everything downstream is above.
  - [ ] Record which trigger mechanism was used, so the gate never over-claims fidelity.
- [ ] `scripts/verify.sh m10` runs m1–m9 then m10; skips cleanly on non-macOS hosts.

## 10.e — Record it
- [ ] SPEC §M10 + README: what landed, which trigger mechanism proved it, whether the
      `NSApplication` fix was needed, and the exact size of the one remaining hand-verified step
      (ASR only).
- [ ] Archive `openspec/changes/m10-cold-invocation/` → `openspec/archive/`.
- [ ] **The remaining human step, now minimal:** say the phrase to Siri and confirm it resolves.
      This is ASR, not launch-and-service — the launch-and-service link is green above. The demo's
      money-shot beat is now backed by an exit code up to the microphone.
