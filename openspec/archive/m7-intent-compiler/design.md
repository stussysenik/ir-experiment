# M7 design — intents contract, runtime dispatch, Swift emitter

## 1. The `intents` contract (§3 extension)

```json
"intents": {
  "markCooked": {
    "title": "Mark meal cooked",
    "params": { "mealIndex": { "type": "int" } },
    "run": [
      { "do": "set", "path": "meals[$params.mealIndex].cooked", "value": true }
    ]
  }
}
```

- Optional top-level key; a map from intent id → intent. Absent map ⇒ empty
  capability surface. This is a **v0.1 extension** exactly like §3.1's dynamic
  index: additive, old documents stay valid, no `irVersion` bump.
- **Ids and param names are Swift-safe by parse-time validation, not codegen
  mangling:** pattern `^[a-z][a-zA-Z0-9]*$`. Rejecting at the parser keeps the
  emitter a pure formatter with no failure modes. (`meta.id` stays kebab-case; the
  emitter PascalCases it deterministically for the type prefix — `meal-shamer` →
  `MealShamer`.)
- `title`: plain string (no bindings — it names the capability to the OS, which has
  no store to bind against). `params`: map of name → `{ "type": "string"|"int"|"bool" }`,
  closed set, chosen because it maps 1:1 onto App Intents `@Parameter` types and
  onto the IR's scalar bindings. `run`: a standard `Action[]`, same closed
  vocabulary, validated by the same parser paths.

### Params in scope: `$params.<name>`

Inside an intent's `run`, parameters resolve through the **existing** scope
machinery — the same mechanism as `$item`/`$index` in list templates:

- value position: `{ "$bind": "$params.name" }`
- dynamic index: `meals[$params.mealIndex]` (§3.1 already resolves non-literal
  bracket content as a scope/binding path)

The `$params.` prefix is deliberate: it makes param references unambiguous against
state keys (a bare `mealIndex` in a dynamic index would shadow-or-collide with
`state.mealIndex`). No new binding primitive, no expression language — one new
scope-population site.

### Parser strictness (all with JSON-path-qualified errors)

- unknown intent fields, unknown param `type`, invalid id/param identifiers
- `run` validated like any action list (unknown `do`, dangling `navigate`, derived
  writes)
- `$params.x` referenced in an intent's `run` where `x` is not declared → error
- `$params.` referenced **outside** any intent → error
- ≥3 new `fixtures/invalid/*.ir.json`, one violation each, named by violation

## 2. Runtime dispatch (7.b)

`ir/actions.nim` (or a sibling `ir/intents.nim` if cleaner) gains:

```nim
proc runIntent*(doc: IrDoc, store: Store, id: string, args: JsonNode, fx: Effects)
```

- Unknown id → error. Args checked against declared params: missing param, extra
  arg, or type mismatch → error (pathed, like parse errors). Coercion is exact —
  no stringly ints.
- Builds a scope carrying `$params.*`, then delegates to the existing
  `runActions`. Effects (`navigate`/`alert`) stay injectable, so the core remains
  platform-free and the whole thing is unit-testable on both backends.
- JS build exposes `window.__runIntent(id, argsJson)` beside `__mountIR` /
  `__remountIR` / `__setTheme`. Store subscriptions already drive re-render, so a
  dispatched intent updates the DOM with zero renderer changes — that is the
  point, and the e2e test asserts it (star appears with no button tap).

## 3. The emitter (7.c) — pure function, deterministic output

`src/gen/intents.nim`:

```nim
proc generateSwift*(doc: IrDoc): seq[(string, string)]  # (filename, contents)
```

- No I/O, no clock, no randomness ⇒ byte-identical output for identical IR;
  compiles on **both** backends and is golden-file tested on both (like
  `test_graph`). A thin native CLI (`--emitIntents <out-dir>`, or a small separate
  entry) does the file writes.
- Output set for a doc with N intents:
  - `<AppId>Intents.swift` — per intent: `struct <AppId><IntentId>Intent: AppIntent`
    with `static var title: LocalizedStringResource`, one typed `@Parameter` per
    param (`Int`/`String`/`Bool`), and `perform()` calling
    `IRRuntime.dispatch("<id>", <args as JSON>)`; plus one
    `AppShortcutsProvider` listing a phrase per intent title.
  - `IRRuntimeSupport.swift` — static (not templated) bridge stub declaring
    `IRRuntime.dispatch(_ intent: String, _ argsJSON: String) -> Bool`, so the
    emitted set typechecks standalone. In M9 this stub's implementation binds to
    the shared store; its **signature** is the contract M7 freezes.
- Golden fixtures under `fixtures/golden/intents/` generated from the meal-shamer
  fixture; the test is a byte comparison, not a "looks like Swift" regex.
- String escaping for titles; identifiers need none (parse-time validation, §1).

## 4. The Swift toolchain gate (7.d)

- `scripts/m7.sh`: emit from the fixture → diff against golden → if `swiftc` is on
  PATH, `swiftc -typecheck -parse-as-library -target <host>-apple-macos13 *.swift`
  (AppIntents needs the macOS 13+ SDK; adjust the target honestly if the host SDK
  requires and record the divergence). No `swiftc` ⇒ print a clear skip message
  and exit 0 — the same graceful-skip pattern as the no-API-key scorecard.
- `scripts/verify.sh` gains `m7` (runs m1–m6 first). The live scorecard remains in
  m5/m6 steps; m7 adds no LLM calls — this milestone is contract + compiler.

## 5. Divergences from the source memos, and why

- **Expo CNG dropped:** contradicts the standing "No React/any JS framework"
  non-goal and proves nothing the typechecker gate doesn't; a config-plugin wrapper
  is packaging, not capability.
- **The memo's sketch (`generateSwiftIntent` inferring types from JSON value kinds)
  is rejected:** types come from the *declared* `params` contract, never inferred
  from sample values — inference is exactly the statistical/deterministic boundary
  violation this runtime exists to prevent.
- **Android manifest, Siri end-to-end, SQLite sharing deferred** (M8–M10 in the
  proposal) — each is real, none is needed to make the M7 claim true, and bundling
  them would make the milestone unverifiable in one gate.
