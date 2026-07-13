# M7 tasks — implementation checklist

Work in order; each batch is independently green (build + tests) before the next.
Failing test first for every behavior change (SPEC §5).

## 0. Housekeeping

- [x] `m6-edit-graph` is implemented and committed but never closed out: tick its
      `tasks.md` against reality and move the directory to `openspec/archive/`
      (per `openspec/AGENTS.md`).

## 1. Contract: `intents` in schema + parser + types (both backends)

- [x] `schema/ir.schema.json`: optional top-level `intents` map — intent
      `{ title, params?, run }`, param `{ type: "string"|"int"|"bool" }`, ids and
      param names `^[a-z][a-zA-Z0-9]*$`; `additionalProperties: false` throughout.
- [x] `ir/types.nim` + `ir/parse.nim`: `Intent` record; strict parse with pathed
      errors — unknown fields, bad identifiers, unknown param type, `run` validated
      like any action list, undeclared `$params.x`, `$params.` outside intents.
- [x] `fixtures/meal-shamer.ir.json`: ≥2 intents (parameterized
      `markCooked(mealIndex:int)` + one param-less) — expressible with the existing
      action vocabulary or the primitive gets fixed first, never the fixture bent.
- [x] ≥3 `fixtures/invalid/*` (bad param type, undeclared param ref, bad id);
      `scripts/validate.mjs` still green; core tests pass on C AND JS backends.

## 2. Runtime dispatch

- [x] `runIntent(doc, store, id, args, fx)`: unknown id / missing / extra /
      mistyped args → pathed errors; `$params.*` scope; delegates to `runActions`.
- [x] Unit tests (both backends): happy path mutates store, each arg-validation
      failure, dynamic-index write through `$params`, derived recompute after.
- [x] `window.__runIntent(id, argsJson)` in the JS build; e2e: mount meal-shamer →
      `__runIntent("markCooked", {mealIndex: i})` → gold star renders with **no
      button tap**; grocery list updates. This is M7's money shot — a real check.

## 3. Emitter (`src/gen/intents.nim`, pure)

- [x] `generateSwift(doc): seq[(filename, contents)]` — per-intent `AppIntent`
      structs, typed `@Parameter`s, `perform()` → `IRRuntime.dispatch`,
      `AppShortcutsProvider`, static `IRRuntimeSupport.swift`; no I/O in module.
- [x] Golden fixtures `fixtures/golden/intents/` from meal-shamer; byte-equality
      test on C AND JS backends; title-escaping test (quote/backslash in title).
- [x] Thin native CLI entry writing the emitted files to a target dir.

## 4. Gate + wiring

- [x] `scripts/m7.sh`: build + tests → emit → golden diff → `swiftc -typecheck`
      when a Swift toolchain exists (macOS 13+ target for AppIntents), else a
      clear skip message, exit 0 — same pattern as the no-key scorecard skip.
- [x] `scripts/verify.sh` gains `m7` (runs m1–m6 first).

## 5. Fold + docs

- [x] Fold this change into `SPEC.md` as §3.7 (intents contract) + §M7 (milestone,
      divergences noted honestly); schema/types/SPEC agree at the boundary.
- [x] README: the demo line — `__runIntent` from the console drives the app with no
      UI interaction; emitted Swift shown; what M9 will wire live.
- [x] Move this directory to `openspec/archive/` when `scripts/verify.sh m7` is
      green.
