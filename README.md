# IR Runtime v0

A universal app runtime: a declarative JSON **IR** describing an app (screens, layout,
state, derived collections, actions, theme), interpreted live by a tiny **Nim** core
that compiles to both the JS backend (webview renderer today) and native C (the path to
a native renderer later — no rewrite).

Reference app: **Mamma's Meal Shamer**, a Wes-Anderson meal planner.

See `SPEC.md` for the contract. `scripts/verify.sh mN` is the only definition of done.

## Layout
- `schema/ir.schema.json` — canonical JSON Schema (drives LLM output)
- `fixtures/` — hand-authored reference app + invalid docs + alternate theme + morph target
- `src/ir/` — pure, platform-agnostic core: types, parse, state, actions
- `src/renderer/`, `src/app.nim` — JS DOM renderer (M2)
- `src/shell/` — native webview shell (M4)
- `src/gen/` — generation loop: `core` (provider-agnostic validate/repair), `client`
  (Anthropic), `cerebras`, `provider` (selection), `scorecard`
- `tests/` — core suite (runs on C and JS backends)
- `e2e/` — Playwright specs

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
