# M10 — The cold invocation: the OS moves the app, and we watch it happen

## Why

M9 handed the OS a bundle it was willing to index. `lsregister -dump` returns
`com.irruntime.meal-shamer`; `extract.actionsdata` names all three declared intents; the
metadata carries `autoShortcuts` with discoverable phrase templates
(`"Mark a meal cooked in ${applicationName}"`, `isDiscoverable: true`). Everything up to the
microphone is registered.

And M9 closed with one box unchecked, in writing:

> **NOT DONE — needs a human.** Hand-verify: Shortcuts.app lists the three intents; run one;
> the window moves. No CI script can speak a sentence and no macOS CLI enumerates
> app-provided `AppShortcuts`, so this is the one box a green `verify.sh m9` does not tick.
> The proposal's `NSApplication` risk stays open until it is.

That box conflates two very different things, and M10 exists because they are separable:

1. **Speech → phrase.** Siri's ASR turns spoken words into a resolved intent. No script speaks;
   this is genuinely Apple's, genuinely un-gateable, and genuinely *not the engineering risk*.
2. **Resolved intent → cold launch → state moved.** The OS launches *this particular*
   non-`NSApplication` binary from cold and runs the intent's `perform()` against it. This is
   the load-bearing link — the one M9 recorded as an unproven risk — and it is the one the whole
   thesis rests on: *a generated app is a first-class citizen the OS can act on while it isn't
   running.* No prior art in the field reaches this link (SDUI, malleable-software, and every
   commercial code-gen builder stop at rendered output); it is the differentiator, so it is the
   thing that must not stay hand-verified.

M9 assumed link 2 could not be exercised without a microphone. That assumption is untested — an
app-provided `AppShortcut` is resolvable by the OS's own intent machinery, and that machinery is
reachable from a *separate process* without speech. M10's bet is that link 2 becomes an exit
code, shrinking the human's remaining job from "the entire launch-and-service chain" to "confirm
the words you say are recognized" — the ASR, and nothing else.

## What changes

1. **An out-of-process invocation path — the spike, made permanent.** A driver that asks the OS
   to run one declared intent *by its stable identifier / AppShortcut phrase*, the way Siri does
   after ASR: our harness names the intent; the **OS** decides to launch the bundle and call
   `perform()`. No window of ours, no `dlopen` of our runtime — the launch is the OS's act, which
   is the whole point. The mechanism is settled by the spike (§Design), tried highest-fidelity
   first; whichever lands, the assertion is identical.

2. **Cold-launch hardening — conditional, and predicted since M9.** If the spike shows the bare
   `webview.h`-drives-Cocoa binary does not service a cold invocation cleanly, `AppMain.swift`
   gains a conventional `NSApplication` lifecycle and opens the shell's window from
   `applicationDidFinishLaunching` instead of from a bare `main`. This is exactly the fix M9's
   proposal recorded in advance. It touches `scripts/swift/AppMain.swift` and the shell's
   entry ordering **only** — not the IR, not the emitter, not the store. If the spike shows the
   binary already services cold invocations, this item closes as "not needed," recorded.

3. **The gate `scripts/m10.sh`.** From cold — app not running, store at a known value — trigger
   the intent through the OS pathway, then assert the two things that matter and nothing we can't
   prove.

## The claim, and how it becomes an exit code

> **The OS itself launches this generated app from cold and services a declared intent against
> it, moving real state — and our harness only watched. Only the microphone stays human.**

`scripts/m10.sh`, run by `scripts/verify.sh m10` after m1–m9:

- (a) **State moves through the OS, not through us.** With the app not running and the shared
      store seeded to a known value, the intent is triggered via the OS pathway (§Design). The
      store — the same file the bundled app reads and M8's `irstore` writes — advances to the
      value that intent produces. The assertion reads the store *after*, and the write came from
      a process **we did not spawn**.
- (b) **The OS did the launching.** The bundle's executable appears in the process table having
      been started by `launchd`/the OS to service the invocation, not forked by `m10.sh`. The
      assertion is made against the system's process list, not a PID we hold.
- (c) **M9 does not regress.** `lsregister -dump` still returns the bundle; `codesign --verify`
      still passes; the standalone dev binary still builds and runs. M10 must not break the
      artifact underneath it.

## What M10 will *not* claim

**That spoken words are recognized as the phrase.** "Hey Siri, mark a meal cooked" depends on
Apple's speech recognition mapping audio → the `AppShortcut` phrase; that is ASR, it is not our
system, and no CLI speaks. M10 drives the *already-resolved* intent — exactly the state Siri
hands off after it has understood you — and proves everything from there. `m10.sh` prints this
one remaining human step rather than letting a green exit imply it, as M6/M8/M9 did before it.
The asterisk shrinks from M9's "does the whole chain work?" to M10's "does the mic hear you?".

## Known risk, recorded before building

The spike may find that no out-of-process path triggers an *app-provided* `AppShortcut` on macOS
without a user first saving it into Shortcuts.app — the app-shortcut-vs-saved-shortcut
distinction. Fallback, recorded in advance: if `shortcuts run` cannot resolve the `AppShortcut`
phrase directly, M10 provisions a saved shortcut that wraps the intent as a one-time `.shortcut`
fixture derived from the document's intent identifiers — a function of the IR, checked in, not
hand-drawn — which `shortcuts run` *can* invoke. That is still an OS-driven cold launch; it is
still not our harness calling `perform()`. And if even that does not cold-launch the
non-`NSApplication` binary, that is precisely item 2 — which is why item 2 is scoped in rather
than deferred. If M10 lands with an asterisk, the asterisk was predicted here.
