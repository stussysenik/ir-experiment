# M10 design — the cold invocation

## What is actually being proven

There is exactly one link left between "the OS knows this app's intents exist" (M9) and "you
speak and the app moves" (the demo). Strip the microphone off the front of that sentence and
what remains is a mechanical claim with a yes/no answer:

> Given a *resolved* intent — the object Siri produces after it has understood speech — will the
> OS launch this bundle from cold and run `perform()` inside it, and will the state move?

M8 already proved the second half in isolation: `perform()` reaches the store by `dlopen`ing
`libirruntime`, replays under the lock, and the state moves **regardless of the app's
cooperation**. What M8 could not prove — because it invoked `perform()` from a test harness — is
that the *OS* is the one who launches the process. That is the whole of M10: move the trigger
from our hand to the system's, and watch the same store move.

The distinction is not pedantic. "Our code called a function and state changed" is a unit test.
"The operating system, resolving a capability the document declared, launched a signed bundle it
indexed and ran the document's action" is the product. The diff between those two sentences is
the moat, and it is worth a milestone to turn it into an exit code.

## The trigger: three mechanisms, highest fidelity first

The spike settles which of these the host actually supports. They are ordered by how closely they
mimic Siri's real hand-off; the gate's assertions (store moved, OS launched the process) are
identical whichever one lands, so the choice is about fidelity and honesty, not about the claim.

1. **`shortcuts run` against the `AppShortcut` phrase.** The emitter already ships an
   `AppShortcutsProvider` whose `autoShortcuts` carry `phraseTemplates`
   (`"Mark a meal cooked in ${applicationName}"`), and the extracted metadata marks them
   `isDiscoverable: true`. If the `shortcuts` CLI resolves an app-provided shortcut by that
   phrase/short-title, this is the cleanest possible trigger: the exact string Siri would resolve
   to, run by the OS's own Shortcuts engine. Unknown, and the first thing the spike checks:
   `shortcuts list` shows only *user* shortcuts, not app-provided ones, so it is not certain
   `shortcuts run` reaches them either.

2. **A saved-shortcut fixture wrapping the intent (the fallback in the proposal).** If (1) cannot
   reach app-provided shortcuts, we generate a one-time `.shortcut` whose single action is the
   declared intent, keyed by the intent identifier from `extract.actionsdata` — a function of the
   document, checked in as a golden fixture, not hand-drawn. `shortcuts run "<name>"` invokes it.
   Slightly lower fidelity (a saved shortcut, not the raw AppShortcut) but the OS still launches
   the bundle and runs the document's intent; our harness still never calls `perform()`.

3. **A signed AppIntents client that resolves-and-performs by identifier.** A ~30-line Swift tool
   linking `AppIntents` that looks the intent up by its stable identifier and asks the framework
   to perform it, forcing the OS's launch-to-service path. Lowest fidelity (closest to M8's
   direct call, though still through the framework's resolver rather than a raw instantiation) and
   used only if 1 and 2 both fail — recorded so a green gate never over-claims which path it took.

`m10.sh` records in its output which mechanism it used, so the gate is never read as claiming more
fidelity than it delivered.

## The `NSApplication` fork, and why it is conditional

M9's proposal predicted the failure mode precisely: `webview.h` drives Cocoa from a bare `main`,
the AppIntents runtime expects a conventional app lifecycle, and it was "not certain this binary
will service a cold invocation cleanly." The spike answers this directly — trigger the intent
cold and observe.

- **If it services cleanly:** item 2 of the proposal closes as "not needed," and that is a
  *stronger* result than the fix — it means the shell's unconventional entry point is already
  OS-compatible. Recorded as such.
- **If it does not:** `AppMain.swift` gets a conventional `NSApplication` — `@main` or an
  `NSApplicationMain` equivalent — and opens the shell's window from
  `applicationDidFinishLaunching(_:)`. The Nim shell already surrendered `main` in M9 (it is
  `libirshell.a` behind `ir_shell_main()`); this change decides *who calls it and when*, moving
  that call from a bare Swift `main` into the app-lifecycle callback. The IR, the emitter, the
  store, and the standalone dev binary are untouched — the dev loop keeps its bare-`main`
  `webview.h` path; only the *bundled* app's entry changes. This is the surgical boundary M9 drew,
  honored.

## The gate's honesty budget

The three prior "not proven here" blocks (M6's window, M8's repaint, M9's microphone) set the
standard: a green exit states exactly what it did and did not establish. M10 keeps it and narrows
it. The block `m10.sh` prints shrinks to a single line — *speech recognition mapping your words to
the phrase is Apple's ASR and is not gated here* — because everything downstream of the resolved
intent is now an assertion. That narrowing is itself the deliverable: the size of the remaining
asterisk is the honest measure of how much of the moat is proven.

## Invariants (SPEC §5) this change must not violate

- **No app-specific behavior in the runtime.** The trigger names the intent by identifier/phrase
  drawn from the document's own metadata; `m10.sh` hard-codes no MealShamer knowledge that a
  second document would not also satisfy. A different IR yields a different app with different
  intents, and the gate's shape holds.
- **SPEC / schema / types agree at the boundary.** No schema or IR-type change is in scope — M10
  adds no capability to the document; it proves one the document already declares. SPEC §M10 folds
  in what landed, what the gate asserts, and the final asterisk's exact size.
- **The emitter stays a pure function of the document.** Any `.shortcut` fixture (fallback path)
  is emitted from intent identifiers, golden-tested byte-for-byte, same law as the Swift emitter
  and the `Info.plist`.
