# IR Runtime v0

A universal app runtime: a declarative JSON **IR** describing an app (screens, layout,
state, derived collections, actions, theme), interpreted live by a tiny **Nim** core
that compiles to both the JS backend (webview renderer today) and native C (the path to
a native renderer later — no rewrite).

Reference app: **Mamma's Meal Shamer**, a Wes-Anderson meal planner.

See `SPEC.md` for the contract. `scripts/verify.sh mN` is the only definition of done.
`docs/PITCH.md` is the positioning: what this is, the one diagram, and the demo script.

---

## Ecosystem Lineage & Production Platforms

This repository is the initial **Nim IR & AST Experiment** for Valoric:

- **[`~/Desktop/valoric`](file:///Users/s3nik/Desktop/valoric)** — The main Haxe / Rust / Native Metal & WebGPU production substrate (`verify.sh`, `exe.sh`).
- **[`~/Desktop/valoric-typescript`](file:///Users/s3nik/Desktop/valoric-typescript)** — The TypeScript harness, generative quality loop, breakterapy store catalog, and web proof bench (`pnpm check`, `npx tsx ts/test.ts`).
- **[`~/Desktop/ir-experiment`](file:///Users/s3nik/Desktop/ir-experiment) (This Repo)** — The foundational Nim IR schema ([`SPEC.md`](SPEC.md)), Playwright e2e harness, and C/JS cross-compilation runtime.

---

## Layout
- `schema/ir.schema.json` — canonical JSON Schema (drives LLM output)
- `fixtures/` — hand-authored reference app + invalid docs + alternate theme + morph target
- `src/ir/` — pure, platform-agnostic core: types, parse, state, actions
- `src/renderer/`, `src/app.nim` — JS DOM renderer (M2)
- `src/shell/` — native webview shell (M4)
- `src/gen/` — generation: `core` (provider-agnostic validate/repair + event stream), `client`
  (Anthropic), `cerebras`, `provider` (selection), `graph` (the edit graph), `history`
  (append-only session storage), `scorecard`
- `src/renderer/panels.nim` — the medium's devtools (activity, timeline, inspector)
- `tests/` — core, genloop, graph (C and JS backends), history
- `e2e/` — Playwright specs

## Editor setup (Nim + Lean 4 LSP)

This is a Nim codebase; for Lean 4 work the same pattern applies. You want a language
server (diagnostics, completions, go-to-definition), not just a highlighter.

**The trust model, the short version:** VS Code extensions are **not sandboxed** — they run
with full Node.js privileges and can read every file in your workspace. Writing your own
extension does not fix that, because the real attack surface is the **language server binary**
the extension spawns (`nimlangserver`), not the editor glue. So the secure move is: verified
publisher for the thin wrapper, and **build the language server from source** so you own the
binary. Full model, per-editor setup, and the reasoning are in **`docs/TOOLING.md`** — read
it before installing anything.

```sh
# 1. Nim compiler + package manager (Homebrew — signed, auditable, version-pinned):
brew install nim
# 2. Build the language server from source (the binary every editor will run):
nimble install nimlangserver
# 3. Install the editor glue from the Marketplace (signed), never by hand:
code --install-extension nim-lang.nim        # publisher: nim-lang (verified)
code --install-extension leanprover.lean4    # publisher: leanprover (verified)
```

**Never download a `.vsix` through your browser** — the binary gets decoded as text in
transit and arrives corrupted (the "unicode binary error" you hit), and hand-downloading is
also how unsigned, tampered builds land. Install through the editor's store or its CLI.

`.vscode/extensions.json` pins this repo's recommended extensions. Pin versions, disable
auto-update, and update deliberately. Verify your setup against policy with
`scripts/audit_tooling.sh`.

## Live generation demo (M5)

A prompt box wired to a fast LLM materialises a working app in seconds; a second prompt
**morphs** it without losing its data.

```sh
# secrets live in .env.local (gitignored); read from the environment, never inlined
echo 'CEREBRAS_API_KEY=sk-...' > .env.local     # optional: CEREBRAS_MODEL, IR_GEN_PROVIDER

scripts/verify.sh m5      # build web payload + native shell, run the mechanism tests,
                          # the morph e2e, and the Cerebras scorecard (>= 7/10)
build/mealshamer          # opens the window
```

In the window: type a prompt (e.g. *"a habit tracker"*) → spinner → the app renders.
Type a **second** prompt (e.g. *"add a notes screen"*) → the app reshapes while any state
whose keys overlap (your ticked habits, entered text) survives the morph.

- **Provider** — `resolveProvider()` picks Cerebras when `CEREBRAS_API_KEY` is set, else
  Anthropic when `ANTHROPIC_API_KEY` is set; force with `IR_GEN_PROVIDER=cerebras|anthropic`.
  Cerebras uses OpenAI-compatible JSON mode; correctness comes from the Nim parser + the
  ≤2-attempt repair loop, not a schema-constrained decoder.
- **Model** — Cerebras default is `gpt-oss-120b` (~1 s / ~1400 tok/s per app, 7/10 on the
  scorecard); override with `CEREBRAS_MODEL`. The transport waits out `429`s (free tier is
  ~5 req/min), so the scorecard self-paces.
- **Mount vs morph** — first generation `__mountIR` (reset); later prompts `__remountIR`
  (carry overlapping top-level `state` keys forward). `__setTheme` still does pure restyle.

## The session as an edit graph, and its devtools (M6)

```sh
scripts/verify.sh m6      # everything above, plus the event stream, the edit-graph laws
                          # (C + JS), session persistence, and the devtools e2e
build/mealshamer          # the threaded shell
```

Generation runs on a **worker thread**, so the window stays live while the model is thinking:
attempts, validation errors and rate-limit waits stream into the activity panel as they
happen, and **Cancel** works mid-flight (it discards the result — the socket is not aborted).

Every accepted app becomes an immutable **version** in a persistent edit graph under
`gen/history/` (append-only, one file per version, plus a git-style `HEAD`). The run to try:

1. Type *"a water intake tracker with a daily goal"* → watch attempt 1 fail validation with a
   pathed error and attempt 2 repair it → **v1** renders.
2. Type *"add a screen showing this week's totals"* (mode defaults to **Morph** once an app is
   running) → **v2**, a child of v1: new structure, your data intact.
3. Click **v1** in the timeline → the app time-travels back to exactly as v1 was generated.
4. Type *"make it dark and minimal"* → **v3**, a *second* child of v1. You have branched.
   Nothing in the code implements branching: editing from a non-leaf head is what a branch is.
5. Quit and relaunch → the session reloads and remounts `HEAD`.

The three panels are the devtools of this medium, and they exist because it cannot borrow
anyone else's: an app here is an IR document plus a live store, so a browser inspector can
only ever show you the rendered projection of it.

| panel | is the medium's… | shows |
|---|---|---|
| Activity | build log | every attempt, its latency, its pathed error, rate-limit waits |
| Timeline | version control | the version forest, head highlighted; click a node to check it out |
| Inspector | view-source + elements | **State**: the live store and derived collections (read-only). **IR**: the head version's document *as generated* — acting on the app moves state, it never rewrites the version |

An **edit mode** is exactly two functions — *produce* (what the request carries: `morph` sends
the parent's IR so the model reshapes rather than reinvents) and *mount* (`new` resets the
store; `morph` carries overlapping state forward). That pair is the extension point: a future
`theme` or `patch` mode registers the two functions and appears in the graph, the storage and
the timeline with no change to any of them.

## The app has a capability surface, and it compiles (M7)

```sh
scripts/verify.sh m7      # everything above, plus the intent contract on both backends,
                          # the __runIntent e2e, golden Swift, and swiftc -typecheck
```

Until M7, every action in the IR lived inline in a `button.onTap` — anonymous, reachable only
by tapping a pixel. Siri, a widget, a hardware button, a background job had nothing to call.
So the IR gained **`intents`** (SPEC §3.7): named entry points with typed parameters, which
arrive in scope as `$params.<name>` and ride the binding machinery that was already there.

```json
"markCooked": {
  "title": "Mark a meal cooked",
  "params": { "mealIndex": { "type": "int" } },
  "run": [ { "do": "set", "path": "meals[$params.mealIndex].cooked", "value": true } ]
}
```

**The demo, from the console of a running app** — no UI interaction at all:

```js
__runIntent("markCooked", { mealIndex: 2 })   // "" on success, a pathed error otherwise
```

Wednesday's gold star appears, the shame message clears, and the grocery list — a *derived*
collection — drops that meal's eggs. An external caller mutated the one store the UI renders
from, and the renderer never learned that intents exist. That is `e2e/intents.spec.ts`, an
automated check, not a slide.

The same document compiles to native App Intents:

```sh
build/emit fixtures/meal-shamer.ir.json build/intents   # → MealShamerIntents.swift + IRRuntimeSupport.swift
```

`src/gen/intents.nim` is a pure function of the document (no I/O, no clock, no randomness), so
its output is compared byte-for-byte against `fixtures/golden/intents/` on **both** backends —
and on a Mac, `swiftc -typecheck` compiles it against Apple's real `AppIntents` framework. The
`@Parameter` types come from the IR's *declared* contract; nothing is inferred from a sample
value. Types are the one thing a runtime like this must never guess.

**What is not claimed (at M7):** Siri does not yet invoke these in a shipping app.
`IRRuntime.dispatch` has a frozen signature and an empty body. M7 proves the compiler, and the
typechecker is what makes that proof binary. Closing the body is M8.

## The store leaves the page, and the loop closes (M8)

```sh
scripts/verify.sh m8      # everything above, plus the store's laws under 8 racing processes,
                          # cross-process dispatch, and Swift compiling → linking → RUNNING it
```

M7's gap was structural, not a missing feature: **the store lived in the webview's JS heap.** An
App Intent runs in another process — usually while the app is not running at all — so there was
no address it could write to. M8 moves the authority onto disk (SPEC §3.8):

```
~/Library/Application Support/IRRuntime/meal-shamer/
  app.ir.json    the head version's document — the intents that are installed
  store.json     {"rev": 7, "screen": "grocery", "state": {…}}   ← the authority
```

The renderer is now a **projection** of that file. Every writer — a finger, a Siri phrase, a cron
job — serializes through one lock and lands with an atomic rename.

**The demo, with no app running at all:**

```sh
build/irstore init fixtures/meal-shamer.ir.json        # install the app + its capability surface
build/irstore dispatch meal-shamer markCooked '{"mealIndex":2}'
build/irstore get meal-shamer                          # rev 1 — Wednesday is cooked
build/mealshamer                                       # NOW open the window: the star is there
```

Then, while the window is open, run the dispatch again from another terminal — the star appears,
the shame message clears and the grocery list drops the eggs, **in a window nobody touched**. A
200 ms watcher notices the file moved and pushes the snapshot in; the renderer commits it through
the same signal a tap raises. (That last step is the one thing the gate cannot prove for you — it
needs a display — so `scripts/m8.sh` says so instead of implying its green exit covers it.)

`IRRuntime.dispatch` is no longer empty, and its **signature never changed** — `dispatcher` was
always the seam a host was meant to fill:

```swift
public static func dispatch(_ intent: String, _ argsJSON: String) -> Bool {
    let dispatcher = self.dispatcher ?? IRSharedStore.install()   // dlopen → ir_dispatch
    return dispatcher(intent, argsJSON)
}
```

Lazy install is what makes a **cold** invocation work, and cold is the common case for an
assistant: Siri fires when the app isn't running, so there was no launch in which a host could
have installed anything. The intent process mutates the file and exits; the app renders it when
it next opens. An IPC-to-the-running-app design would simply fail that case.

Two writers, and the asymmetry is the design. An **intent** is replayed against the freshest state
under the lock, so it can always be applied — it never loses a race. A **tap** cannot be replayed
(its actions ran against `$item`/`$index` scope the file knows nothing about), so it is offered
with a compare-and-swap on `rev` and *yields* to the authority if it lost. Lost updates are
impossible in either direction. `tests/test_store.nim` proves it with **8 real OS processes**
racing for the lock — and removing the lock makes that test fail, which is the only reason it is
worth having.

M8's gap was packaging: `build/mealshamer` is a bare Mach-O, and **LaunchServices cannot index a
bare Mach-O**, so the intents the document declared were offered to no one.

## M9 — the bundle: the OS is willing to look inside

```sh
scripts/verify.sh m9      # runs m1–m8, then builds, signs and registers the app
scripts/bundle.sh         # just the bundle: build/MealShamer.app
```

An App Intent is not a message delivered to a running process — it is a **type the OS looks up
inside an app bundle's main executable**. So Swift takes `main` (it carries the generated
intents), and the Nim shell — window, webview, generator, store watcher — becomes
`libirshell.a`, entered through one exported symbol. It gave up `main` and nothing else;
`build/mealshamer` still runs the same `runShell()`, so m1–m8 point at it unchanged.

`Info.plist` is **emitted from the document** (`src/gen/bundle.nim`), under the same law as the
Swift: pure, deterministic, golden-tested by byte equality on both backends. A hand-written plist
would have made the bundle the one artifact you had to author per app — quietly falsifying the
thesis that an app is a function of its document.

The AppIntents metadata is extracted with bare `swiftc` + the toolchain's
`appintentsmetadataprocessor` — **no `.xcodeproj`** (spiked before the design was written; if it
had needed one, the design would have been different). Then a development-identity signature, then
`lsregister`.

The gate's load-bearing assertion is the one it cannot author: **`lsregister -dump` returns the
bundle — the OS's answer, not ours** — and the metadata the OS indexed names all three declared
intents, carrying the document's own Siri phrases (`"Mark a meal cooked in ${applicationName}"`).

**What is still not claimed:** that **the words leaving your mouth** are verified by an exit code.
"Hey Siri, mark a meal cooked" is a human act against a system service; no CI script can speak it,
and no macOS CLI enumerates app-provided `AppShortcuts` either. Everything up to the microphone is
green. **Hand-verify:** open **Shortcuts.app** and look for *Mark a meal cooked* / *Leave a note on
a meal* / *Open the grocery list*; run one; the window moves. `scripts/m9.sh` prints what it did
not prove rather than letting its green exit imply it — as M6 did for "the window stays alive" and
M8 did for the repainting window.

One risk was recorded in the proposal before building and is **not fully closed**: the webview
binary is not an idiomatic `NSApplication`, and whether the OS will launch *it* to service a
**cold** invocation is exactly what only a spoken sentence can answer. The app does launch, run,
and take a cross-process write while running — but that last question stays open until someone
says the sentence.
