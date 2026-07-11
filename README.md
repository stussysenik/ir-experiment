# IR Runtime v0

A universal app runtime: a declarative JSON **IR** describing an app (screens, layout,
state, derived collections, actions, theme), interpreted live by a tiny **Nim** core
that compiles to both the JS backend (webview renderer today) and native C (the path to
a native renderer later — no rewrite).

Reference app: **Mamma's Meal Shamer**, a Wes-Anderson meal planner.

See `SPEC.md` for the contract. `scripts/verify.sh mN` is the only definition of done.

## Layout
- `schema/ir.schema.json` — canonical JSON Schema (drives LLM output in M4)
- `fixtures/` — hand-authored reference app + invalid docs + alternate theme
- `src/ir/` — pure, platform-agnostic core: types, parse, state, actions
- `src/renderer/`, `src/app.nim` — JS DOM renderer (M2)
- `src/shell/`, `src/gen/` — native webview shell + Claude generation loop (M4)
- `tests/` — core suite (runs on C and JS backends)
- `e2e/` — Playwright specs
