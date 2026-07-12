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
  src/
    ir/types.nim              # IR object variants (tagged unions), no I/O
    ir/parse.nim              # strict JSON → IR; rich errors (path + reason)
    ir/state.nim              # store, path get/set, derived-collection engine, subscriptions
    ir/actions.nim            # action interpreter
    renderer/dom.nim          # JS-only DOM backend
    app.nim                   # `nim js` entry: fetch IR, mount, run
    shell/main.nim            # native webview shell (M4)
    gen/client.nim            # Claude API structured-output client + repair loop (M4)
  web/index.html              # loads app.js; contains #root and nothing else of note
  tests/                      # unittest suites; core tests must pass on BOTH c and js backends
  e2e/                        # Playwright specs
  scripts/verify.sh           # runs every acceptance check below; exit 0 = milestone green
```

`scripts/verify.sh` takes a milestone arg (`m1`..`m4`) and runs that milestone's checks plus all earlier ones. It is the only definition of done.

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

---

## 5. Engineering rules
- Strict style: `--styleCheck:error`; no `{.cast.}`/unchecked tricks; core modules import nothing platform-specific.
- Every bug found during development gets a failing test first, then the fix.
- Keep the runtime honest: if the meal-shamer fixture needs a capability the IR lacks, extend §3 in this SPEC first (smallest primitive that solves the class of problem, not the instance), then implement. Never hardcode app-specific behavior in the runtime.
- Update this SPEC when reality diverges from it. The SPEC, schema, and Nim types must agree at every milestone boundary.
