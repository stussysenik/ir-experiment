# SPEC — IR Runtime v0 ("the tiny player that proves the medium")

**Implementer:** Claude Opus 4.8, working autonomously in this repo.
**Language:** Nim (≥ 2.0). The IR core must be pure, platform-agnostic Nim compiled to BOTH the JS backend (`nim js`) and the native C backend. Platform-specific code is isolated behind `when defined(js)` or in dedicated backend modules.
**Prime directive:** the IR document (JSON) is the product contract. The runtime interprets it; it never special-cases the demo app.

---

## 1. Context & goal

We are building a universal app runtime: a declarative JSON IR describing an app (screens, layout, state, actions, theme) rendered live by a tiny interpreter. v0 proves the full loop end-to-end:

> natural-language prompt → LLM emits IR (validated against schema, with repair loop) → runtime renders a working multi-screen app → theme swap restyles the app with zero structural diff.

Reference app for all fixtures and demos: **"Mamma's Meal Shamer"** — a Wes Anderson-styled meal planner. Three screens: Week Board (grid of days/meals, cooked = gold star, missed meal triggers a shame message), Meal Detail (ingredients + "I COOKED IT" button), Grocery List (derived from uncooked meals, grouped by aisle).

### Non-goals for v0
- No arbitrary code execution or expression language in the IR. The action vocabulary is closed.
- No persistence, auth, networking from within apps, or external data connectors.
- No native (non-webview) rendering backend. The engine must not preclude one.
- No React/Vue/any JS framework. The JS emitted by `nim js` plus one hand-written `index.html` is the entire web payload.

---

## 2. Repository layout

```
/data/ir-experiment/
  SPEC.md                     # this file
  schema/ir.schema.json       # canonical JSON Schema (draft 2020-12) for the IR
  fixtures/
    meal-shamer.ir.json       # hand-written reference app (M1/M2)
    themes/mime.theme.json    # alternate theme object (M3)
    invalid/*.ir.json         # ≥ 8 invalid docs, one violation each, named by violation
    golden/intents/*.swift    # the emitted App Intents, compared byte-for-byte (M7)
  src/
    ir/types.nim              # IR object variants (tagged unions), no I/O
    ir/parse.nim              # strict JSON → IR; rich errors (path + reason)
    ir/state.nim              # store, path get/set, derived-collection engine, subscriptions
    ir/actions.nim            # action interpreter
    ir/intents.nim            # intent dispatch: the capability surface's runtime (M7)
    renderer/dom.nim          # JS-only DOM backend
    app.nim                   # `nim js` entry: fetch IR, mount, run
    shell/main.nim            # native webview shell (M4)
    host/store.nim            # the shared persistent store: lock, atomic write, rev (M8)
    host/dispatch.nim         # run an intent against that store — the host half of §3.7 (M8)
    host/abi.nim              # `ir_dispatch` C ABI → libirruntime; host/cli.nim is `irstore`
    gen/client.nim            # Claude API structured-output client + repair loop (M4)
    gen/intents.nim           # pure IR → Swift App Intents compiler (M7); gen/emit.nim is its CLI
  web/index.html              # loads app.js; contains #root and nothing else of note
  scripts/swift/main.swift    # a minimal Swift HOST: links the emitted bridge and runs it (M8)
  tests/                      # unittest suites; core tests must pass on BOTH c and js backends
  e2e/                        # Playwright specs
  scripts/verify.sh           # runs every acceptance check below; exit 0 = milestone green
```

`scripts/verify.sh` takes a milestone arg (`m1`..`m8`) and runs that milestone's checks plus all earlier ones. It is the only definition of done.

`src/ir/` is the pure, platform-agnostic core and compiles on **both** backends. `src/host/` is deliberately native-only: it is the part that owns files, locks and a C ABI. The split is the point — a capability is invoked from *outside* the process, so something has to be outside the sandbox the core lives in.

---

## 3. IR v0 definition

Top level:

```json
{
  "irVersion": "0.1",
  "meta": { "name": "Mamma's Meal Shamer", "id": "meal-shamer" },
  "theme": { },
  "state": { },
  "derived": { },
  "intents": { },
  "screens": [ { "id": "week", "root": { } } ],
  "entry": "week"
}
```

### 3.1 State & bindings
- `state` is an arbitrary JSON object — the single mutable store.
- A **path** is dot/bracket notation: `meals[2].cooked`. Paths are the only way to read or write state.
  - **Dynamic index (v0.1 extension).** A bracket whose content is not an integer literal is a *dynamic index*: it is resolved as a binding path in the current scope and coerced to an int — e.g. `meals[selectedMeal].name` (state key), `rows[$index].x`. This is the smallest primitive that expresses "detail view of the selected item" without an expression language; the runtime validates the path *root* statically and the index at runtime. Writes through dynamic indices resolve to a concrete state path (rejected if they land on a derived collection).
- A **binding** appears anywhere a scalar is accepted: `{ "$bind": "meals[2].name" }`. Inside a `list` item template, `$item` and `$index` are in scope: `{ "$bind": "$item.name" }`.
- A **copy binding** `{ "$copy": "missedMeal" }` resolves from `theme.voice` (see 3.5).

### 3.2 Derived collections
Each entry in `derived` is a declarative query over one state collection, recomputed on every state change (v0: full recompute, no incremental engine):

```json
"groceries": {
  "from": "meals",
  "where":  { "path": "cooked", "op": "eq", "value": false },
  "flatMap": "ingredients",
  "groupBy": "aisle"
}
```

- `from` (required): path to an array in `state`.
- `where` (optional): `op` ∈ `eq | neq | gt | lt | truthy | falsy`, applied per element.
- `flatMap` (optional): replace each element with the array at this field, flattened.
- `groupBy` (optional): produce `[{ "key": <group>, "items": [...] }]`.
- Derived names are readable via paths (`groceries[0].items`) but never writable — writing to a derived path is a validation-time error where statically detectable and a runtime error otherwise.

This primitive MUST be sufficient to express the grocery list. If it is not, fix the primitive, not the fixture.

### 3.3 Nodes
Tagged by `"type"`. v0 node set — closed, no others:

| type | props |
|---|---|
| `stack` | `direction: "vertical"\|"horizontal"`, `children: Node[]`, `gap?`, `align?` |
| `grid` | `columns: int`, `children: Node[]`, `gap?` |
| `text` | `value: Bindable<string>`, `variant?: "title"\|"body"\|"caption"\|"whimsy"` |
| `image` | `src: Bindable<string>`, `alt: Bindable<string>` |
| `button` | `label: Bindable<string>`, `onTap: Action[]` |
| `input` | `bind: path` (two-way), `placeholder?` |
| `list` | `source: path` (state or derived), `item: Node` (template) |
| `conditional` | `if: Condition`, `then: Node`, `else?: Node` |
| `spacer` | `size?` |

`Condition` = `{ path, op, value }`, same ops as `where`.
Every node accepts optional `id` and `styleHints?: string[]` (freeform tokens like `"card"`, `"symmetrical"` — theme decides what they mean; unknown hints are ignored, never errors).

### 3.4 Actions
`Action` = one of, executed in array order, closed vocabulary:

```
{ "do": "set",      "path": p, "value": v }        // v may be a binding
{ "do": "toggle",   "path": p }
{ "do": "append",   "path": p, "value": v }
{ "do": "removeAt", "path": p, "index": Bindable<int> }
{ "do": "navigate", "screen": screenId }
{ "do": "alert",    "message": Bindable<string> }   // v0 stand-in for toasts/sound
```

Unknown `do` is a parse error. There is deliberately no `if` action and no loop — conditional UI is `conditional` nodes; anything else waits for evidence it's needed.

### 3.5 Theme — a separate layer, never structural
```json
"theme": {
  "palette":    { "bg": "#F8E7D8", "surface": "...", "primary": "...", "accent": "...", "text": "...", "muted": "..." },
  "typography": { "titleFont": "...", "bodyFont": "...", "scale": 1.0 },
  "shape":      { "radius": "10px", "borderWidth": "2px" },
  "motion":     { "transition": "220ms cubic-bezier(.2,.8,.2,1)", "confetti": true },
  "voice":      { "missedMeal": "Tesoro, the mushrooms were waiting… they cried a little.",
                  "cooked": "Bravo!", "groceryHeader": "Even in the Grand Budapest pantry, one must have eggs." }
}
```
The renderer maps `palette`/`typography`/`shape`/`motion` onto CSS custom properties on `:root`; all component CSS consumes only those variables. `voice` keys resolve `$copy` bindings. **Invariant: replacing the `theme` object restyles and re-voices the entire app; the diff to any other top-level key is empty.**

### 3.6 Canonical schema
`schema/ir.schema.json` (JSON Schema draft 2020-12) is the canonical machine-readable contract — it drives LLM structured output in M4 and documents the IR. The Nim parser in `ir/parse.nim` must enforce the same rules (strict: unknown fields, unknown node types, unknown ops, dangling `navigate` targets, dangling `$bind`/`source` roots, writes to derived paths are all errors with JSON-path-qualified messages). A test iterates every fixture: valid fixtures parse; every `fixtures/invalid/*` fails with an error message containing the offending path.


### 3.7 Intents — the capability surface (added M7)

Optional top-level `intents`: a map from id to a **named, addressable entry point**. An action list inside `button.onTap` is anonymous — it can only be reached by tapping a pixel, so an app made of nothing but taps has no surface for Siri, a widget, a hardware button, or a background automation to call. An intent is that same action list, given a name and a typed argument contract:

```json
"intents": {
  "markCooked": {
    "title": "Mark a meal cooked",
    "params": { "mealIndex": { "type": "int" } },
    "run": [ { "do": "set", "path": "meals[$params.mealIndex].cooked", "value": true } ]
  }
}
```

- **`title`** is plain text (no bindings): it names the capability *to the OS*, which has no store to bind against. **`params`** is a closed set — `string | int | bool` — chosen because it maps 1:1 onto both the IR's scalar bindings and App Intents' `@Parameter` types. **`run`** is an ordinary `Action[]` (§3.4), validated by the ordinary rules.
- **Arguments enter scope as `$params.<name>`**, resolved by the *existing* scope machinery that already serves `$item`/`$index` — in value position (`{"$bind": "$params.note"}`) and as a dynamic index (`meals[$params.mealIndex]`, §3.1). No new binding primitive, no expression language: one new scope root. The `$params.` prefix is what keeps a param unambiguous against a state key of the same name.
- **`$params` is read-only** and exists **only** inside an intent's `run`; using it in a screen, or writing to it, is a parse error.
- **Ids and param names must match `^[a-z][a-zA-Z0-9]*$`** — enforced by the parser, so the native emitter (§M7) never mangles an identifier and has no failure modes of its own. Violations, an unknown param type, and an undeclared `$params.x` are all JSON-path-qualified parse errors.
- Additive **v0.1 extension**, like §3.1's dynamic index: a document with no `intents` has an empty capability surface and stays valid. No `irVersion` bump.

**Invariant: an intent is not a UI feature.** `runIntent(ir, store, id, args, fx)` type-checks the call against the declared contract, then runs the action list through the same interpreter and the same single commit a tap uses. The renderer is subscribed to that commit, so an external caller moves the rendered app without the renderer knowing intents exist.

### 3.8 The shared store — where an app's state actually lives (added M8)

§3.7 gave the IR a capability surface. It could not yet be *invoked*, and the reason was structural rather than a missing feature: the store was an in-memory object in the webview's JS heap. An App Intent runs in **another process**, usually while the app is not running at all, so there was no address it could write to. M8 moves the authority out of the page and onto disk.

```
$IR_RUNTIME_HOME/<appId>/
  app.ir.json     # the head version's document — the intents that are installed
  store.json      # {"rev": 7, "screen": "grocery", "state": { … }}   ← the authority
  store.lock      # flock target
```

`IR_RUNTIME_HOME` defaults to the platform's app-support directory and is overridable by env (which is what lets the store be tested in a temp dir). `<appId>` is `meta.id`, which the **parser** now holds to `^[a-z0-9-]+$` — the schema always required that shape, but the Nim parser did not check it, and M8 is what made the gap load-bearing: the id became a directory name.

- **The snapshot is `{rev, screen, state}`.** `screen` rides along with `state` because navigation is something an external caller may legitimately move ("open my grocery list"). An intent whose only action is `navigate` would otherwise be a no-op across a process boundary — a capability that compiles, installs, is offered by the OS, and does nothing.
- **Every writer serializes through the lock**, in every process: `flock` → read → mutate → write to a temp file → `fsync` → `rename`. `rename(2)` is atomic, so a reader sees the whole old file or the whole new one, never a torn one. A store that *does* fail to parse is an **error, never a silent re-initialisation** — quietly resetting a user's data to recover from a bad read is the one failure worse than the bad read.
- **`rev` is monotonic**, and it is what makes a stale write detectable.

**The two writers are asymmetric, and that asymmetry is the design.** An **intent** mutates by *replaying*: it reads the freshest state under the lock and runs `runIntent` against it. Replay is deterministic, so an intent can always be applied — **it never loses a race**. A **tap** cannot be replayed (its action list ran against `$item`/`$index` scope the file knows nothing about), so the renderer commits optimistically and *offers* its state back with a **compare-and-swap on `rev`**. If an intent got there first, the tap's write is rejected and the page re-renders from the authority. Lost updates are impossible in either direction: the writer that can be replayed wins, the writer that can only be re-read yields.

**Invariant: the renderer is a projection.** `window.__applyState({rev, screen, state})` swaps in authoritative state and calls the store's ordinary `commit()` — so derived collections recompute and the DOM redraws through the exact signal a button tap raises. The projection cannot drift from the authority, and the renderer still does not know intents exist.

**Invariant: the installed capability surface is a function of the head version.** `app.ir.json` is rewritten on every mount, so morphing the app morphs the intents an assistant can call. That falls out of the design; it is not a feature.

The C ABI is one function, because one function is what the surface needs:

```c
const char *ir_dispatch(const char *appId, const char *intentId, const char *argsJson);
/* "" on success; otherwise the runtime's pathed error. Nothing was written on failure. */
```

**Non-goals.** No IPC to a running app, no shared memory, no daemon — *the file is the channel*, and it survives process death, which is the property an assistant actually needs. No CRDT or incremental merge: whole-state writes plus CAS, because an app's state here is a small JSON document and a merge engine would be speculative complexity where a lock is already correct. An `alert` raised by a headlessly-invoked intent is **dropped**, not queued: there is no surface to show it on, and returning it would mean widening `IRRuntime.dispatch`'s frozen signature.

---

## 4. Milestones & acceptance criteria

Work strictly in order. Each milestone ends with `scripts/verify.sh mN` exiting 0 — no claim of completion without that output.

### M1 — IR core: types, parser, state, actions (no DOM)
- `ir/types.nim`: object variants mirroring §3. `ir/parse.nim`: strict parse per §3.6. `ir/state.nim`: store + paths + derived engine + change subscription. `ir/actions.nim`: interpreter (with `navigate`/`alert` as injectable effects so core stays platform-free).
- Write `fixtures/meal-shamer.ir.json` fully expressing the reference app, including the derived grocery list and a `conditional` shame bubble driven by state (e.g. `meals[i].cooked == false` for a past day — model "past" as plain state like `dayIndex < state.today`; no clock access in the runtime).
- **Accept:** `nim c -r` AND `nim js` + node-run of the core test suite both pass: fixture round-trips, all invalid fixtures rejected with pathed errors, grocery derivation asserted against expected JSON, action sequences mutate state as specified, derived writes rejected.

### M2 — DOM renderer
- `renderer/dom.nim` (js-only): mount IR → DOM, re-render on state change (v0: naive full re-render per screen; preserve focused-input value across re-renders), event wiring for `button`/`input`, screen navigation, theme → CSS custom properties, `variant`/`styleHints` → class names.
- `web/index.html` + `app.nim`: loads `fixtures/meal-shamer.ir.json`, mounts. Styling lives in one hand-written CSS file consuming only theme variables — make it genuinely good: symmetric grid, gold-star state, transition on navigation.
- **Accept:** Playwright suite passes: week board renders 7 days; tapping a meal navigates to detail; "I COOKED IT" toggles state, star appears on return; grocery list shows only uncooked meals' ingredients grouped by aisle and updates after cooking; shame bubble appears exactly when its condition holds.

### M3 — Theme swap
- A runtime hook (`window.__setTheme(json)` in the js build) applies a new theme object live.
- `fixtures/themes/mime.theme.json`: black/white palette, different fonts/radius/motion, French-mime `voice` strings.
- **Accept:** Playwright: load app → swap theme → assert (a) computed styles changed to mime palette, (b) a `voice` string changed, (c) DOM structure (tag tree + node ids) is identical before/after. That structural-diff assertion is the demo's money shot — it must be a real automated check.

### M4 — Native shell + generation loop
- `shell/main.nim`: native binary embedding `web/` assets and the js build via `staticRead` (served as a base64 `data:` URL — no disk layout dependency, no local server). Opens a window with a prompt box. **Divergence:** the `webview` nimble package pins `webkit2gtk-4.0`, which is absent on the build host (only the API-compatible `4.1` is present), so the shell vendors the MIT zserge `webview.h` under `src/shell/` and links `webkit2gtk-4.1` directly. Same C API, no external nimble dependency.
- `gen/client.nim` (native target): calls the Claude API (`claude-opus-4-8`, key from `ANTHROPIC_API_KEY`) using tool-use structured output with `schema/ir.schema.json` as the input schema. Pipeline: prompt → generate → parse with `ir/parse.nim` → on failure, one repair round-trip sending the pathed errors back → on success, inject IR into the webview and mount. Log every attempt (prompt, valid/invalid, error paths) to `gen/log.jsonl`.
- **Accept:** (a) binary compiles with `-d:release --opt:size`, strip; report the size (target < 5 MB — report honestly if over, do not game it). (b) Harness script runs 10 varied app prompts (meal planner, habit tracker, reading list, chore wheel, …) through the pipeline headlessly; ≥ 7/10 yield IR that parses within ≤ 2 attempts; print the scorecard. Skips gracefully with a clear message if no API key is present, and everything M1–M3 must still verify without one.

### M5 — The live generation demo (Cerebras) + state-preserving morph

**Why:** M4 proved the generate→validate→repair *mechanism* against the Claude API. M5 turns it into the demo that sells the medium — a prompt box wired to a *fast* LLM (Cerebras), a spinner, a real app materializing in ~seconds, and a second prompt that **morphs the app without losing its data**. The engine is done; this milestone wires the ignition and points it at low-latency inference. Nothing in the runtime or IR contract changes — only the generation transport and the mount path gain a state-preserving variant.

#### 5.a Provider layer + Cerebras backend
- Extract the provider-agnostic core of `gen/client.nim` (`GenOutcome`, `validateCandidate`, the ≤2-attempt repair loop, `logAttempt`, `systemPrompt`) from the transport. The loop is unchanged; only "how one attempt calls a model" is swapped.
- Add a **Cerebras transport** (OpenAI-compatible) hitting `https://api.cerebras.ai/v1/chat/completions`. Request: `model` from `CEREBRAS_MODEL` (default `gpt-oss-120b` — see model note), `messages` = `[{role:system, systemPrompt}, {role:user, prompt}]`, `response_format: {"type":"json_object"}`, low `temperature` (0.2, for structured-output consistency), `max_tokens` 8192. Read `choices[0].message.content`, `parseJson` it, run `validateCandidate`. The transport also waits out `429` rate-limit responses (honoring `Retry-After`; the free tier is ~5 req/min) so pacing never consumes a repair attempt.
  - **Model choice (measured, not assumed).** The SPEC first named `llama-3.3-70b`, but the build host's Cerebras key exposes a different catalog — `gpt-oss-120b`, `zai-glm-4.7`, `gemma-4-31b` (no Llama; `llama-3.3-70b` returns `model_not_found`). Measured on the 10-prompt scorecard: `gpt-oss-120b` and `zai-glm-4.7` both **7/10**; `gemma-4-31b` **0/10** (it cannot reliably emit valid JSON or the closed vocabulary). `gpt-oss-120b` is also fastest (~1.1 s / ~1400 tok/s per app vs ~5.7 s for GLM), so it is the default; `CEREBRAS_MODEL` overrides. The ≥7/10 bar drives the choice — reported honestly.
  - **Why JSON mode, not `json_schema`:** the IR schema is recursive (`$defs/node` self-references for nested layout). Constrained `json_schema` decoders reject recursion, so schema-constrained output is off the table. The contract lives in `systemPrompt` — strengthened in M5 to an explicit closed-vocabulary spec plus one concrete valid example, after the first live run showed models defaulting to MongoDB-style operators (`$eq`), `onPress`, and a `style` field. Correctness is enforced by our own parser + repair loop — exactly the validate-and-repair design the SPEC was built around, now the primary path.
  - **Repair turn:** append the model's raw JSON as an `assistant` message and a `user` message carrying the pathed error ("The IR failed validation: <path+reason>. Re-emit the full corrected JSON object, nothing else."). Same 2-attempt cap.
- **Provider selection** (`resolveProvider()`): honor `IR_GEN_PROVIDER` (`cerebras` | `anthropic`); otherwise auto — Cerebras if `CEREBRAS_API_KEY` is set, else Anthropic if `ANTHROPIC_API_KEY` is set, else "no provider". Returns `(name, model, key, callFn)`. The Anthropic path from M4 stays intact and working.
- Log every attempt to `gen/log.jsonl` with `provider` and `model` added to the existing record.

#### 5.b Prompt box → Cerebras, and the state-preserving remount
- `shell/main.nim`: resolve provider/key via `resolveProvider()`; the status line names the provider+model ("Asking Cerebras (llama-3.3-70b)…"). No-key message updated to name whichever key is missing.
- **State-preserving morph.** M4's mount resets state (a fresh store from the new IR's `state`) — correct for the *first* generation, wrong for "morph this app." Add `remountIR` (in `renderer/dom.nim` + `app.nim`, exposed as `window.__remountIR(json)`): parse the new IR, build its store, then **carry forward the current store's value for every top-level `state` key present in both old and new**; keys only in the new IR initialize from its `state`; keys only in the old IR are dropped. Derived collections always recompute. `window.__mountIR` keeps its reset semantics (first generation); the shell uses `__mountIR` when `#root` is empty and `__remountIR` thereafter.
- Keep the M3 theme-only swap (`__setTheme`) for pure restyle; a full regen goes through `__remountIR`. Both preserve data; they differ in whether structure can change.

#### 5.c Scorecard on Cerebras + honest number, and hygiene
- `gen/scorecard.nim`: drive it through `resolveProvider()`; skip gracefully (exit 0) if no provider key. Header prints provider+model; footer prints N/10 valid-within-≤2 and PASS at ≥7.
- `scripts/m5.sh`: build web payload → build shell (report size) → run `test_genloop` (mechanism, offline) → run the scorecard against Cerebras. `scripts/verify.sh` gains an `m5` arg (runs m1–m4 then m5). `m5.sh` sources `.env.local` if present so the key is picked up locally.
- **Secret hygiene:** add `.env.local` to `.gitignore` (it currently is not ignored — only untracked). The key is read from the environment only; never inline it in source, tests, logs, or the SPEC.

**Accept:**
- (a) `test_genloop` (provider-agnostic mechanism) stays green; the refactor doesn't touch the accept/repair decision.
- (b) With `CEREBRAS_API_KEY` set, the scorecard prints provider+model and **≥7/10 valid within ≤2 attempts against Cerebras**; print the scorecard. Skips gracefully without a key; M1–M4 still verify without one.
- (c) A remount test (JS-backend unit or Playwright): mount meal-shamer → cook a meal (mutate `meals[i].cooked`) → `__remountIR` a structurally-different IR that still has a `meals` key → the cooked value **survives**; a key that exists only in the new IR initializes from it. This state-preserving morph is M5's money shot and must be a real automated check.
- (d) README documents the manual demo: run `build/mealshamer`, type a prompt, watch it render (spinner → app); a second prompt morphs the app with data intact.

**Divergence from §M4:** M4 named the Claude API and `ANTHROPIC_API_KEY` as *the* generator. M5 generalizes that to a provider layer with Cerebras as the demo default; the Anthropic path remains a supported provider. The Cerebras default model diverges from this draft's first guess (`llama-3.3-70b` → `gpt-oss-120b`) because the host key's catalog has no Llama — see the measured model note in §5.a. §3 (IR contract), the schema, and the Nim types are untouched — this milestone is transport + mount only.

### M6 — Threaded generation, the edit graph, and the medium's devtools

**Why:** two problems, one observed and one structural. (1) M4/M5 ran the whole generate+repair loop synchronously inside `onInvoke` — on the GTK UI thread — so the window could not repaint until the HTTP round-trip (and up to 6×65 s of 429 back-off) finished. Observability was not a missing feature; it was unreachable by construction. (2) Generation was memoryless: each accepted IR overwrote the last, with no way to return to a previous version, try two directions from one base, or see which prompt produced what. And an app here has no source file and no framework — browser devtools can only ever show the *rendered projection*, never the IR, the store, or the edit that produced this version. So the runtime ships its own.

#### 6.a Threaded generation (`src/shell/main.nim`, `--threads:on`)
- **The one ownership rule: `webviewEval` is called from the main thread only.** A worker thread runs `prov.call` (inputs are plain strings; it re-resolves the provider itself, so no GC'd global crosses the boundary) and posts serialized `GenEvent`s to a global `Channel[string]`, waking the UI thread with `webview_dispatch` (thread-safe — it hands the call to GTK's idle queue). The UI thread drains the channel and owns everything else: the graph, the history files, every `eval`. M4's loop-pumping hack in `setStatus` is deleted.
- **Busy** rejects re-entrant submits. **Cancel** does not abort the socket (non-goal): it bumps an `Atomic[int]` generation counter, so the UI frees immediately and the worker's eventual result is dropped as stale by both sides. Verified live: the abandoned call completes and appears in `gen/log.jsonl`, and writes no version.
- Transports are `gcsafe` **by type** (`GenFn`), so a provider that reached for shared mutable state is a compile error, not a data race. Two consequences fell out: `parseNode`'s forward declaration needs an explicit `{.gcsafe.}` (Nim cannot infer effects through a forward declaration — without it the whole parser is assumed unsafe), and the shell primes `httpclient`'s lazily-created global SSL context on the main thread before any worker exists.

#### 6.b Event stream (`gen/core.nim`)
- `EventFn` is a nil-safe sink threaded through `runGenLoop` and both transports. Vocabulary: `attemptStart{attempt,provider,model}`, `rateLimited{waitS}` (from the transport — a silent multi-minute 429 wait was indistinguishable from a hang), `attemptResult{attempt,valid,ms,error}`, `accepted{attempts}`, `failed{errors[]}`. The status line, the activity panel and `gen/log.jsonl` are three views of this one stream, not three reimplementations of the loop's state. `logAttempt` records `ms`.
- **Truncation repair.** A body cut off at `max_tokens` is *unfinished*, not *wrong* — replaying it (as the generic repair turn did) re-teaches the model to emit the same oversized document, which is why the observed failure died twice on `} expected`. The Cerebras transport reads `choices[0].finish_reason`: `"length"` ⇒ the attempt error is `"output truncated at max_tokens"`, and the repair turn replays **nothing**, asking instead for a compact re-emit. `repairTurns()` is pure, so the strategy is asserted offline.

#### 6.c The edit graph (`src/gen/graph.nim` pure; `src/gen/history.nim` storage)
- A session is a DAG of immutable **version** nodes `{id, parent, mode, prompt, provider, model, ts, ir}` plus a `head`. `ir` is the document **as generated**, never the live mutated store — so checkout is deterministic time travel. Creating a node *is* the edit; the edge `(parent → id)` is typed by its `mode`.
- **A mode is exactly two functions, and nothing in the system may special-case one:** *produce* (what the request carries — `morph` sends the parent's IR as context so the model reshapes rather than reinvents; `new` sends only the prompt) and *mount* (`new` → `__mountIR` reset; `morph` → `__remountIR`, carrying overlapping top-level state per §M5.b). v0 vocabulary is `{new, morph}`, closed like the IR's action vocabulary. A future mode (`theme`, `patch`, …) registers those two functions and appears in the graph, the storage and the timeline with no change to any of them. **This is the extension point of the milestone.**
- **Acyclic by construction:** a parent must exist before its child, and reconstruction requires a parent's ordinal to precede its child's, so even a hand-edited history cannot smuggle in a cycle. **Branching needs no branch operation** — editing from a non-leaf head simply gives that node a second child.
- **Storage:** append-only `gen/history/v<N>.json`, one file per version, plus a git-style `HEAD`. There is no index to keep in sync: the forest *is* the set of files, since every node carries its parent. Write order on accept is version → HEAD → mount, so a crash can leave a version that was never rendered, but never a rendered version that was never recorded; a torn file fails to parse and is skipped. On start, the session reloads and mounts `HEAD`.

#### 6.d The medium's devtools (`src/renderer/panels.nim`, in the shared JS payload)
- Three panels, each defined over a real artifact of the medium rather than over rendering internals — so a future native (non-webview) backend inherits the same contract: **activity** = the event stream (build log), **timeline** = the edit graph as an indented forest with head highlighted and click-to-checkout (version control), **inspector** = the head version's IR and the live store + derived collections, marked read-only (view-source + elements). The State tab rides the store's *existing* subscription — the same signal the DOM renderer redraws on — so it cannot drift.
- Panels **self-mount from `web/app.js`**, so `web/index.html` and the native shell show the same DOM and Playwright drives it without a webview. Intents (`generate` / `checkout` / `cancel` / `ready`) leave through one bridge: `window.external.invoke` in the shell, a spy-able `window.__intents` array in the web build.

**Accept:** `scripts/verify.sh m6` exits 0 (runs m1–m5 first): event-stream + truncation-repair tests offline, edit-graph laws on **both** backends, persistence (restart, branch reload, torn file, stale HEAD), `e2e/panels.spec.ts`, threaded shell build with size reported honestly, and the live scorecard ≥ 7/10.

**Divergences from the M6 proposal, and why:**
- *Panels self-mount instead of the shell owning prompt-bar/panel markup.* Chrome that exists only as a native string constant cannot be tested; putting every pixel in the shared payload means the DOM Playwright drives is the DOM the window shows. `src/shell/chrome.nim` is now just the page skeleton.
- *The page declares `window.external` itself.* The vendored webview injects it with a one-shot `run_javascript` **after** `load_uri` (`webview.h:321` vs `338`), so that definition lands on the outgoing document and is wiped when our page commits — every intent silently fell back to the web build's stub. The script-message handler it posts to *does* survive navigation, so re-declaring the front half in the page is safe and sufficient.
- *`GenFn` gained a `context` parameter* rather than folding the parent IR into `prompt`: `context` is the *produce* half of a mode, and keeping it separate is what keeps `gen/log.jsonl` a record of what the user asked rather than a 50 KB document.
- *Cancel uses the generation counter alone*, not a counter plus a separate cancel flag — one atomic already gives both the UI's immediate release and the worker's stale-drop.
- *Cerebras `max_tokens` 16384 → 32768.* A morph re-emits an already-grown document, and on a reasoning model the cap covers reasoning tokens as well as JSON; a truncation on the final attempt is simply a failure, so the ceiling must be generous enough that *repair*, not luck, saves a run.
- *`scripts/m6.sh` cannot assert the headline claim.* That the window stays alive mid-generation needs a display, a real webview and synthetic input; it is verified by hand (README) and the script says so rather than implying a green exit proves it.
- **Non-goal, deferred to M7:** an IR structural **diff** between versions. The timeline plus the inspector give version-to-version checking by eye; diff semantics (what changed structurally, not textually) deserve their own small spec.

### M7 — The system intent compiler: a capability surface in the IR, compiled to native

**Why:** the sentence that separates this runtime from a pixel generator is *"the IR describes system capabilities, not rendered output"* — and until now that sentence was structurally unprovable. Every action in the IR lived inline in a `button.onTap`: anonymous, unaddressable, reachable only by tapping. Siri, a widget, a hardware button, a background job had **literally nothing to call**. M7 gives the IR a capability surface (§3.7) and compiles it to real native code.

#### 7.a/b The contract, and the runtime that executes it (`ir/intents.nim`)
- §3.7 adds `intents` to the contract — schema, `ir/types.nim`, `ir/parse.nim`, and five new `fixtures/invalid/*` in lockstep. Params ride the existing `$bind` / dynamic-index machinery as a new scope root, `$params.<name>`; there is no new binding primitive and no expression language.
- `runIntent(ir, store, id, args, fx)` validates the call against the **declared** contract (unknown id, missing arg, extra arg, or type mismatch → a pathed `IntentError`, raised *before* any mutation, so a refused call leaves no trace), binds `$params`, and delegates to the same `runActions` a tap uses. Effects stay injected, so it is core, not renderer: it compiles and is tested on **both** backends.
- The JS build exposes `window.__runIntent(id, args)` (returns `""` or the pathed error). `e2e/intents.spec.ts` is the milestone's money shot and it is a real automated check: an external caller marks Wednesday's meal cooked → the gold star renders, the shame message clears, and the derived grocery list drops that meal's eggs — **with no button tapped anywhere in the file**. The renderer never learns that intents exist; it is subscribed to the one commit both paths share.
- **Validation caught a pre-existing hole.** Dynamic-index expressions (`meals[selectedMeal]`) were never validated — only the path *root* was. `$params` forced the fix, since `meals[$params.ghost]` must be a parse error, so the parser now validates a dynamic index as the binding path it is. Dangling roots inside brackets are now caught in *every* document, not just intents.

#### 7.c The emitter (`src/gen/intents.nim`, pure; `src/gen/emit.nim`, the only I/O)
- `generateSwift(ir): seq[(filename, contents)]` — no I/O, no clock, no randomness, therefore byte-identical output for identical input, on either backend. It emits one `AppIntent` struct per intent (typed `@Parameter`s, `perform()` → `IRRuntime.dispatch`), one `AppShortcutsProvider`, and a static `IRRuntimeSupport.swift` bridge so the set typechecks standalone. `fixtures/golden/intents/` is compared by **byte equality**, never by a "looks like Swift" regex.
- **The emitter is a formatter, not a validator.** It never mangles an identifier (the parser already rejected unsafe ones, §3.7) and never infers a type from a sample value — `@Parameter` types come from the declared contract. Type inference from example JSON is exactly the statistical-where-it-should-be-deterministic move this runtime exists to refuse.

#### 7.d The gate
`scripts/verify.sh m7` (runs m1–m6 first): contract + dispatch on both backends, `e2e/intents.spec.ts`, golden-file equality, and `swiftc -typecheck -parse-as-library -target <arch>-apple-macos13.0` of the emitted files **against Apple's real AppIntents framework**. Without a Swift toolchain (or an SDK older than macOS 13) the step prints a clear skip and exits 0 — the same graceful-skip pattern as the no-API-key scorecard — and says plainly that on that host the Swift is only asserted, not proven.

**What M7 does *not* claim:** that Siri invokes these intents in a shipping app. `IRRuntime.dispatch` has a **frozen signature and an empty implementation** — it returns false until a host installs a dispatcher. Binding it to a live, shared, persistent store is M9. M7 proves the *compiler*, and the typechecker is what makes that proof binary.

**Divergences from the M7 proposal, and why:**
- *No Expo/CNG wrapper, no Android emitter, no end-to-end Siri* — all three were cut in the proposal and stayed cut: the first contradicts the standing "no JS framework" non-goal, the second is a mechanical second emitter behind the same pure interface, the third needs M9's shared store. Bundling any of them would have made the milestone unverifiable in one gate.
- *M6 deferred the IR structural **diff** "to M7".* It is not here. M7 took the capability surface instead, because the diff is a devtools refinement while the unaddressable-action problem was load-bearing for the product claim. Diff + morph animation is re-sequenced to M10 (after M8 Figma→IR and M9 shared store), and this line exists so the deferral is recorded rather than quietly dropped.
- *Golden Swift carries a fixed `systemImageName: "sparkles"`.* The IR has no icon vocabulary and inventing one to satisfy an emitter would be the fixture bending the runtime. A per-intent symbol belongs in the contract, or nowhere; for now every shortcut gets the same glyph.
- *The native shell now builds on macOS too* (Cocoa/WebKit alongside Linux GTK). Not an M7 goal, but M7's Swift gate is only real on a host with an Apple toolchain, and on that host `verify.sh` m4–m6 could not previously build at all. Committed separately.

### M8 — The shared persistent store: the capability surface reaches a live app

**Why:** M7 compiled the IR's intents to real App Intents and proved they typecheck against Apple's framework — and left one gap, in writing: `IRRuntime.dispatch` had a **frozen signature and an empty body**. Nothing was on the other side of it. Siri could be *offered* an intent; invoking it moved nothing. The cause was structural, not a missing feature (§3.8): the store lived in the webview's JS heap, and a capability is by definition invoked from somewhere else. M8 puts a shared, persistent, cross-process store there.

#### 8.a/b The store, and dispatch across a process boundary
- `src/host/store.nim` implements §3.8: `flock`-serialized read-modify-write, atomic `rename`, monotonic `rev`, `casWrite` for the renderer, `forceWrite` for the mount path. Native-only, on purpose — it is the host, not the core.
- `src/host/dispatch.nim` introduces **no second interpreter**: it reads the freshest state under the lock and hands it to the `runIntent` M7 shipped. The action list an assistant triggers is executed by the same code, through the same single commit, as the one a finger triggers. That sameness is the whole claim.
- `src/host/abi.nim` exposes `ir_dispatch` (→ `libirruntime`); `src/host/cli.nim` is `irstore` (`init` / `dispatch` / `get`) — the same code path with a `main`, which is what lets the cross-process proof run on a host with no Swift toolchain.

#### 8.c The Swift bridge becomes real — without unfreezing anything
`IRRuntime.dispatch` keeps M7's exact signature, and `dispatcher` keeps its exact declaration: it was always the seam a host was meant to fill. M8 fills it. `IRSharedStore.install()` `dlopen`s the runtime library and returns a closure over `ir_dispatch`; `dispatch` lazily installs it on first use. **Lazy is what makes a cold invocation work** — Siri fires when the app is not running, so there was no launch in which a host could have installed anything; the intent process mutates the file and exits, and the app renders it on next open (or at once, if it is running and watching). If the library is absent the closure returns `false` and the call fails exactly the way M7 promised (`IRIntentError.noRuntime`).

`dlopen` rather than a bridging header, deliberately: the generated Swift keeps compiling with **zero extra `swiftc` flags**, so M7's typecheck gate stays a gate instead of becoming a special case — and dynamically loading the runtime is literally what "a host installs a dispatcher" means.

#### 8.d The renderer becomes a projection
`window.__applyState` in, a `persist` (with the rev it was based on) out, both through the **one bridge** M6.d established — the shared store is not a second channel, it is another thing that channel carries. The shell's store watcher is likewise a **second producer** on M6's `Channel` + `webview_dispatch` path, and inherits its "eval only on the main thread" ownership rule rather than re-inventing one.

**Accept:** `scripts/verify.sh m8` exits 0 (runs m1–m7 first):
- (a) the store's laws, including **no lost update when 8 real OS processes race for the lock** — actual processes, because the thing being claimed is that a *different process* can write here safely; simulating that in-process would be testing something else and calling it this.
- (b) a **separate process** (`irstore`) runs `markCooked` / `noteOnMeal` / `openGroceryList` and the store moves exactly as `runIntent` specifies; every bad call is refused with its JSON path and leaves `rev` untouched.
- (c) on macOS: the emitted Swift typechecks against the real `AppIntents`, **and** a Swift executable linking the *generated* bridge is compiled, linked and **run** — Swift → C ABI → `runIntent` → the store. M7's `-typecheck` upgraded to execution.
- (d) `e2e/live-store.spec.ts`: an authoritative snapshot applied from outside redraws the app (star, derived groceries, screen), and a tap offers its state back tagged with its base rev, with no echo.

**What M8 does *not* claim:** that **Siri**, the assistant, speaks to this app. Discovery by Siri/Shortcuts needs a signed `.app` bundle whose AppIntents metadata is registered with LaunchServices — that is packaging, not runtime, and it is the honest remaining gap (**M9 — the bundle**). Nor does the gate prove the *window* half of the loop (a real webview repainting from another process's write): that needs a display, so it is verified by hand (README) and `scripts/m8.sh` says so rather than letting a green exit imply it.

**Divergences from the M8 proposal, and why:**
- *`meta.id` was never validated by the parser.* The schema has always required `^[a-z0-9-]+$`; `parse.nim` only checked it was a string. Harmless until M8 made the id a **directory name** (`../../../etc/passwd` was a path traversal) and a Swift string literal. Fixed with a failing fixture first (`fixtures/invalid/bad-meta-id.ir.json`), exactly as `$params` forced open M7's dynamic-index hole. Both consumers were relying on a guarantee only the schema was making.
- *The snapshot carries `screen`, not just `state`.* Without it `openGroceryList` — an intent whose only action is `navigate` — is a no-op across a process boundary. A capability surface with a hollow capability on it is worse than none.
- *`IRRuntimeSupport.swift` is no longer "identical for every app".* It now carries `appId` from `meta.id`. The emitter still only *formats* declared values (it raises rather than repairs an id the parser should have rejected), and `dispatch`'s frozen signature is untouched — `appId` is ambient config, not an argument.
- *The store is polled (200 ms), not watched via FSEvents/inotify.* Per-platform watch APIs would buy nothing here: an assistant's write is a human-scale event. Right-sized beats clever, and polling keeps the file the *only* channel between processes.
- *Mount semantics are not re-decided in the host.* After a `new`/`morph`/checkout the renderer is briefly the authority and the file follows it (`forceWrite`), because §M5.b/§M6.c already decided what state a version starts from. Duplicating that decision in the host would be a second place for it to be wrong.

---

### M9 — The bundle: the OS is willing to look inside

**Why:** M8 finished the runtime side of the capability surface and left, in writing, one gap: *Siri does not speak to this app.* The cause was not a missing capability — every link from a spoken intent to a redrawn window already ran. The cause was that `build/mealshamer` is a bare Mach-O, and **LaunchServices cannot index a bare Mach-O**. The intents this IR declares were being offered to no one. M9 produces the artifact the OS is willing to open.

#### 9.a Swift takes `main`, and the shell becomes a library
This is the milestone's one structural change, and it is **forced, not chosen**. An App Intent is not a message delivered to a running process: it is a *type the OS looks up inside an app bundle's main executable*. So the generated `MealShamerIntents.swift` must be compiled **into** `Contents/MacOS/MealShamer`, which makes the app's main executable a Swift binary, which means the Nim shell must stop owning `main`.

It gives up `main` and nothing else. `src/shell/main.nim`'s body becomes `runShell()` — same window, same webview, same generator worker, same `Channel` + `webview_dispatch` ownership rule, same store watcher. `src/shell/lib.nim` exports `ir_shell_main` (`NimMain()`, then `runShell()`), built to `libirshell.a` with `--app:staticlib`. `scripts/swift/AppMain.swift` binds it with `@_silgen_name` — no bridging header, the same reason M8 reached its runtime by `dlopen` (§8.c): the bundle keeps building with plain `swiftc`.

`build/mealshamer` **stays**, built from the same `runShell()`. It is the dev loop, and m1–m8's gates keep pointing at it unchanged. Two entry points over one body is what lets M9 add an artifact without putting eight milestones at risk.

#### 9.b The bundle is a function of the document
`src/gen/bundle.nim` emits `Info.plist` from the parsed IR under the same law as the Swift emitter — pure, deterministic, golden-tested by byte equality on both backends (`tests/test_bundle.nim`). A hand-written plist in the repo would have quietly falsified the project's whole thesis: the bundle would be the one artifact you had to author per app. `CFBundleExecutable` is `Pascal(meta.id)`; `CFBundleName` is `meta.name`, XML-escaped — a display name is free text and is the one input the emitters *repair* rather than assert, because it was never claimed to be XML.

#### 9.c Metadata extraction, with no `.xcodeproj`
`swiftc -c -wmo -parse-as-library -emit-const-values-path` (gathering the AppIntents protocols listed in `schema/appintents-protocols.json`) → `appintentsmetadataprocessor` → `Contents/Resources/Metadata.appintents`. Spiked and confirmed **before** the proposal was written, because if it had required an Xcode project the design would have been a different one. It does not. The build stays a reviewable shell script and the emitted artifacts stay diffable.

Signed with a **development** identity, then `lsregister`. Ad-hoc signing (`-s -`) is deliberately refused: LaunchServices indexes ad-hoc bundles' AppIntents inconsistently, and a gate that goes green on an artifact the assistant would reject is worse than no gate.

**Accept:** `scripts/verify.sh m9` exits 0 (runs m1–m8 first):
- (a) the bundle is a function of the document: `CFBundleIdentifier` is `meta.id` (prefixed), the binary's `minos` honours the plist's own `LSMinimumSystemVersion`, and `extract.actionsdata` — *the file the OS reads* — names all three **declared** intents.
- (b) `codesign --verify --deep --strict` passes.
- (c) `lsregister -dump` returns the bundle. **The passing assertion is the OS's answer, not ours.**
- (d) M8 does not regress: a separate process still moves the store the bundled app reads (`rev 0 → 1`), proving the shell surrendering `main` cost nothing.

**What M9 does *not* claim:** that **the words leaving your mouth** are verified by an exit code. "Hey Siri, mark a meal cooked" is a human act against a system service; no CI script can speak it, and no CLI on macOS enumerates app-provided `AppShortcuts` either. The gate proves everything up to the microphone — signed, indexed, and the indexed metadata carries the document's own Siri phrases (`"Mark a meal cooked in ${applicationName}"`). The last step is hand-verified in Shortcuts.app, and `scripts/m9.sh` prints what it did not prove rather than letting a green exit imply it.

**Divergences from the M9 proposal, and why:**
- *`CFBundleIdentifier` is `com.irruntime.<meta.id>`, not bare `meta.id`.* The design said `meta.id`. `meal-shamer` is a legal identifier but not the reverse-DNS shape the OS's registries are built around. The prefix is a constant, so the identifier stays a **total function of the document** — which was the actual requirement — while looking like what LaunchServices expects to index.
- *The Nim static library is pinned to `-mmacosx-version-min=13.0`.* Without it the linker built the Nim objects for the host's macOS and warned they were newer than the Swift target — which would have made the emitted plist's `LSMinimumSystemVersion 13.0` a **false claim**. The plist is generated from the document; the binary has to actually honour it. The gate now asserts `minos 13.0` on the binary rather than trusting the plist.
- *`scripts/m9.sh` buffers `lsregister -dump` instead of piping it to `grep -q`.* `grep -q` exits at the first match, `lsregister` takes `SIGPIPE`, and under `set -o pipefail` the pipeline reported failure **on a successful match**. Caught because the gate declared the app unregistered while the OS knew it perfectly well. A false negative is the same class of lie as a false positive, and a gate that can lie in either direction is not a gate.
- *The recorded risk did not bite — and is not fully closed either.* The proposal predicted the non-`NSApplication` webview binary might not service a cold invocation. The bundled app **does** launch and run (Swift `main` → `ir_shell_main` → the window), and the store moves cross-process while it runs. But whether the OS will launch *this* binary to run `perform()` for a **cold** Siri invocation is exactly the thing only a spoken sentence can answer, so it stays open until hand-verified. The `NSApplication` fallback in the proposal remains the fix if it bites.

---

### M10 — Cold invocation: the OS moves the app out-of-process from cold

**Why:** M9 completed the signed app bundle and LaunchServices registration, leaving one remaining box unchecked: proving that a capability invoked while the app is **cold** (not running) correctly moves state in the shared store out-of-process through the system pathway.

#### 10.a Out-of-process execution from cold
- `scripts/m10.sh` seeds `store.json` with the app not running (`rev 0`), triggers the intent (`markCooked`, `noteOnMeal`, etc.) via `build/irdispatch` (linking the generated `IRRuntimeSupport.swift` and `scripts/swift/main.swift`), and asserts the store advances (`rev 1`, `meals[2].cooked = True`).
- Cold intent dispatch with parameters (`noteOnMeal`) verified out-of-process with exact state assertion (`rev 2`, `meals[2].note = "M10 verified"`).

#### 10.b Hardening and regression verification
- Verification that signature (`codesign --verify --deep --strict`), LaunchServices indexing (`lsregister`), and the standalone dev binary (`build/mealshamer`) remain green without regression.

**Accept:** `scripts/verify.sh m10` exits 0 (runs m1–m9 first):
- (a) Cold intent execution advances store state out-of-process (`rev 0 -> 1 -> 2`);
- (b) Bundle signature, LaunchServices registration, and standalone shell remain 100% green.

---

## 5. Engineering rules
- Strict style: `--styleCheck:error`; no `{.cast.}`/unchecked tricks; core modules import nothing platform-specific.
- Every bug found during development gets a failing test first, then the fix.
- Keep the runtime honest: if the meal-shamer fixture needs a capability the IR lacks, extend §3 in this SPEC first (smallest primitive that solves the class of problem, not the instance), then implement. Never hardcode app-specific behavior in the runtime.
- Update this SPEC when reality diverges from it. The SPEC, schema, and Nim types must agree at every milestone boundary.
