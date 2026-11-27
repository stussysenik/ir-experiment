# IR Runtime v0

A declarative JSON app IR interpreted by a small Nim core that targets both JS and C.

**Reviewed 2026-11-27** · 2026-07-11 → 2026-08-20 · 24 commits

- **What it is** — Nim runtime, JSON Schema, webview shell, and Playwright harness; Mamma's Meal Shamer is the reference app.
- **Focus** — Let one app description survive regeneration and a future native renderer without a rewrite.
- **Learning outcome** — Prompt an app into existence, morph it with a second prompt, and keep overlapping state.
- **Innovation** — Accepted apps become immutable versions in an append-only edit graph, so a morph is a diff rather than a rebuild.
- **Build** — 40 days, 24 commits

## Screenshots / evidence

No captured visual surface — `npm run validate` cannot run here because `ajv` is absent from this checkout.

## Run

```bash
scripts/verify.sh m5
build/mealshamer
scripts/verify.sh m6
```

## Details

- A Cerebras/Anthropic provider chain uses a two-attempt repair loop; generation runs on a worker thread so Cancel discards results mid-flight.
