# M7 — The System Intent Compiler: a capability surface in the IR, compiled to native

**Implementer:** Claude Opus 4.8, working autonomously in this repo.
**Status:** proposed.
**Depends on:** M6 (edit graph, threaded shell) — committed and green.

## Why

The product claim that separates this runtime from every "pixel generator" (v0,
Lovable, Bolt) is: **the IR describes system capabilities, not rendered output.**
M1–M6 proved the generate→validate→repair loop, the state-preserving morph, and the
medium's own devtools. But today the claim above is still unproven, for a structural
reason: the IR has **no capability surface**. Actions exist only inline in
`button.onTap` — anonymous, unaddressable, reachable exclusively by tapping a pixel.
An external system (Siri, a widget, a hardware button, a background automation) has
nothing to call.

M7 fixes that in two moves, each the smallest primitive that solves the class of
problem (SPEC §5):

1. **`intents` — named, parameterized entry points in the IR contract (§3).** An
   intent is a top-level, addressable action sequence with a closed set of typed
   parameters. The runtime executes intents itself (they are real in the
   interpreter, not codegen fodder), so "a background automation mutates the same
   store the UI renders" is demonstrable today, inside the existing runtime.
2. **`src/gen/intents.nim` — a pure, deterministic compiler** from the IR's
   `intents` to native Swift `AppIntent` source (one struct per intent, typed
   `@Parameter`s, an `AppShortcutsProvider`). Same IR in, byte-identical Swift out,
   golden-file tested on both backends, and typechecked against the real
   `AppIntents` framework when a Swift toolchain is present.

This is the milestone that turns the investor-memo sentence "compiles system
capabilities directly out of the IR" into a `verify.sh m7` exit code.

## What

- **7.a Contract:** optional top-level `intents` map (v0.1 extension, like §3.1's
  dynamic index — no version bump). Intent = `{ title, params, run }`; param types
  closed to `string | int | bool`; params enter action scope as `$params.<name>`,
  riding the existing dynamic-index and `$bind` machinery — no new binding
  primitive. Schema, parser (strict, pathed errors), types, and invalid fixtures
  all extended in lockstep.
- **7.b Runtime:** `runIntent(doc, store, id, args)` in the core — validates the
  intent id and arg types, builds the scope, runs the action list through the
  existing interpreter. Exposed as `window.__runIntent(id, argsJson)` in the JS
  build. The meal-shamer fixture gains ≥2 intents (one parameterized, e.g.
  `markCooked(mealIndex)`; one param-less).
- **7.c Compiler:** `src/gen/intents.nim`, pure (string → string, no I/O), emitting
  per-intent Swift `AppIntent` structs + `AppShortcutsProvider` + a static
  `IRRuntimeSupport.swift` bridge stub so the output set typechecks standalone. A
  thin CLI entry writes the files; determinism asserted by golden fixtures.
- **7.d Gate:** `scripts/m7.sh` + `verify.sh m7` — core/contract tests (both
  backends), a Playwright check that `__runIntent` drives the rendered DOM with no
  button tap, golden-file comparison, and `swiftc -typecheck` of the emitted Swift
  (skip gracefully with a clear message when no Swift toolchain, same pattern as
  the no-API-key skip).

## Non-goals

- **No Expo / React Native / CNG wrapper.** It contradicts the standing non-goal
  ("No React/Vue/any JS framework") and isn't needed to prove the claim; generated
  Swift that typechecks against `AppIntents` is the honest artifact.
- **No Android Shortcuts emitter.** One platform proves the compiler shape; a second
  emitter behind the same pure interface is mechanical follow-up work.
- **No end-to-end Siri invocation.** Wiring `IRRuntime.dispatch` to a live store
  inside a shipping iOS app needs the shared/persistent store (M9). M7's Swift is a
  compilation artifact proven real by the typechecker, and the spec says so plainly.
- **No new action vocabulary** (no `runIntent` action; buttons do not call intents
  in v0.1) and no change to existing node/action semantics.

## Sequencing (the roadmap this change anchors)

- **M8 — Figma→IR bridge:** design-node JSON → structural context block → existing
  provider/repair loop → validated IR. Needs nothing from M7.
- **M9 — Shared persistent store (SQLite):** state survives restart; the native
  bridge and the interpreter read/write one store — the piece that makes M7's
  generated intents live end-to-end.
- **M10 — IR structural diff (deferred from M6) + morph animation** driven by it.

## Definition of done

`scripts/verify.sh m7` exits 0 (runs m1–m6 first, per convention). SPEC.md gains an
§M7 section matching what was actually built, divergences noted honestly.
