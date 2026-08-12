# M11 — The compiler surface: v0-competitive export, Notion launch, and brownfield diffs

> "We're a compiler company. The IR is the substrate for everything. Generation is
> **diffing**, not regenerating. It has to be fully competitive to v0, launch on
> Notion, and work on **brownfield** codebases." — product direction, 2026-08-12

## Why now

M1–M10 proved the runtime end-to-end: a JSON IR describes an app, the runtime renders
it on web + native, and the OS can cold-launch an intent into it. That is the *kernel*.
But a kernel that can only **generate greenfield apps from a prompt** is a demo, not a
product. Three gaps keep it from being competitive:

1. **No brownfield.** Every generation today is `prompt → whole IR doc`. There is no way
   to take an *existing* app (an IR that's already running, already has live state) and
   ask for a change. Real products are edited, not rewritten. v0, Replit, Lovable — all
   operate on existing code via diffs.
2. **No production export.** The IR renders inside our own webview/JS runtime. That is the
   wrong layer to ship at. To be "competitive to v0" the IR must compile to a **runnable
   Next.js/React app** a developer can open, edit, and deploy — and to **Notion**, the
   announced launch surface (`exportToNotionBlocks` exists but is not wired to a live sync).
3. **No compiler discipline.** Generation is a one-shot LLM call with a repair loop. There
   is no notion of a *validated, reversible edit* — which is exactly what the edit graph
   (`gen/graph.nim`) was designed to be. A compiler applies transforms; it does not pray.

## What M11 changes

M11 turns the runtime into a **multi-target compiler with a diff-based edit model**.
Concretely, four capabilities, all of them verifiable without a live LLM:

### 1. Diff-based generation (`ir/diff.nim`, `gen/graph.nim` gains `emPatch`)

A pure, backend-agnostic **IR diff/patch** module. Given a base IR and a description of a
change, produce a structured patch (add/remove/update nodes, state keys, screens, intents);
apply it to get a new, *valid* IR; roll it back. `EditMode` gains a `emPatch` whose
**produce** is "apply patch to parent IR" and whose **mount** is a morph. From the graph's
standpoint a patch is just another edge — the timeline and storage need no special-casing,
which is the whole point of the graph's design. This is the brownfield primitive: every
future edit, from a button tap to an LLM turn, is a patch.

### 2. v0-competitive export (`gen/export.nim`, single emitter)

One multitarget emitter — **consolidating the current near-duplicate `v0_exporter.nim` +
`export.nim`** — that compiles an IR to:
- **Next.js / React (TSX):** a *runnable* app — real component per screen, a router for
  `navigate`, action handlers wired to `setState`, the theme emitted as a Tailwind config /
  CSS-custom-property map so restyling is data, not a diff. This is what "competitive to
  v0" means: the artifact is a real repo, not a toy.
- **Standalone HTML:** self-contained, no build step (the current target — keep it).
- **Nim:** regenerates the IR as code (keep it).

The emitter is parametric over a `TargetBackend` and never special-cases an app. Theme is
fully separable (it already is in the IR) — exporting a theme swap must change zero logic.

### 3. Notion as a launch surface (`ir/notion.nim` → wired sync)

Round-trip interop becomes a **live sync**, not a one-off conversion:
- `export IR → Notion page/blocks` (publish the app into a workspace),
- `Notion database → IR state` (Notion is the source of truth for collections),
- `patch → incremental Notion update` (a brownfield edit re-publishes only what changed).

This is the announced launch vehicle, so it gets a real CLI (`emit_notion`) and an e2e gate,
not just unit tests.

### 4. Compiler-quality generation loop (`gen/core.nim` repair → patch-aware)

The generate/repair loop learns to emit **patches against the current head** when there is
one, and a whole-doc `new` only when there isn't. Same ≤2-attempt contract, same schema
gate, but the *product* of a generation is now either a `new` or a `patch` — and a patch is
validated by *applying it and re-validating the result*, which catches whole classes of
error a JSON-schema check on the raw LLM output never would.

## Non-goals

- No new IR node kinds. The v0 vocabulary (stack/grid/text/button/input/list/image/
  conditional/spacer) is sufficient; expressiveness comes from composition + diffs.
- Notion auth/SDK. Sync talks to a block-model abstraction with a swappable transport; the
  real Notion API client is behind an interface, tested with a fake. (No secrets in repo.)
- No visual IDE / chat UI in this milestone. The *compiler surface* is the product; the GUI
  that drives it is the next one. Every capability here is a library + CLI + test.

## The moat, restated

M7–M10 own the **OS capability surface** (cold Siri/App-Intents into a running app — zero
prior art). M11 owns the **portability surface**: the same IR compiles to web (v0-grade),
Notion (the launch surface), native (M4/M9), and the App-Intents kernel (M7) — and it is
edited by validated diffs, which is how real software is built. Nobody ships a generative
UI tool whose output is a *runnable, multi-target, brownfield-editable* app. That is the
fundability story: "v0 that also runs on Siri, in Notion, and in a signed macOS bundle, and
iterates by patch instead of by rewrite."
