# M6 design — the session as an edit graph

## 1. The mathematics: versions and typed edits

A **session** is a growing DAG `(V, E)` plus a distinguished pointer `head ∈ V`.

**Version node** — an immutable record of one accepted generation:

```json
{
  "id": "v4",
  "parent": "v2",
  "mode": "morph",
  "prompt": "add a notes screen",
  "provider": "cerebras",
  "model": "gpt-oss-120b",
  "ts": "2026-07-12T04:12:00",
  "ir": { …the accepted IR document, as generated… }
}
```

- `id` is monotonic (`v1`, `v2`, …) across the whole history directory.
- `parent` is fixed at creation and never changes → the graph is acyclic by
  construction. `parent: null` iff `mode == "new"` (roots; the history is a forest).
- `ir` stores the **generated** document — the version's initial state — never the live
  mutated store. Checkout is therefore deterministic time travel.

**Edit edge** — creating a node *is* the edit; the edge is `(parent → id)` typed by
`mode`. A mode is fully defined by two functions, and nothing else in the system may
special-case it:

1. **produce**: how the candidate IR is generated (what the prompt/messages carry —
   e.g. `morph` sends the parent's IR as context so the model reshapes rather than
   reinvents; `new` sends only the user prompt).
2. **mount**: how the live store maps into the new version
   (`new` → `window.__mountIR`, reset; `morph` → `window.__remountIR`, carry
   overlapping top-level state keys forward per §M5.b).

v0 vocabulary: `new`, `morph` — closed, like the IR's action vocabulary. The extension
law: a future mode (`theme` = restyle edge with structure invariant, `patch` = targeted
subtree edit, …) registers a produce and a mount and appears in the graph and timeline
with zero changes to storage, checkout, or panel code. This pair-of-functions contract
is the "arbitrarily extendable modes of edits" primitive.

**Operations** (pure, in a new platform-agnostic module `src/gen/graph.nim` — no I/O,
JSON in/out, importable from core and JS backends alike):

- `addVersion(g, parent, mode, prompt, provider, model, ts, ir) → id` — validates
  `parent` exists (or is null with `mode == "new"`); appends; moves head to the new id.
- `checkout(g, id)` — moves head; error if `id` unknown. Editing from a non-leaf head
  simply creates a second child → branching falls out of the model for free.
- `children(g, id)`, `head(g)`, `versions(g)` (creation order), `toJson`/`fromJson`
  round-trip per node.

## 2. Persistence: append-only files, git-style HEAD

`gen/history/` (gitignored, like `gen/log.jsonl`):

- One file per version: `gen/history/v<N>.json` — exactly the node record above. The
  graph needs no separate index; it is reconstructed by loading every `v*.json`
  (parents make the edges). Append-only ⇒ crash-safe; a partially written file is
  detected by JSON parse failure and skipped with a warning.
- `gen/history/HEAD` — the current head id, rewritten on every add/checkout.
- On shell start: load the graph; if HEAD names a valid version, mount it (reset
  semantics) so the session continues where it left off; else start empty.
- Write order on accept: version file → HEAD → mount. A crash between steps leaves at
  worst a stale HEAD pointing at a real version.

## 3. Threading: worker generates, UI thread paints

Compile the shell with `--threads:on`. Ownership rule: **`webviewEval` is called from
the main thread only.**

- On submit, `onInvoke` (main thread) spawns one worker `Thread` carrying plain-value
  inputs (prompt, mode, provider fields, log path — strings only; no GC-shared refs
  across threads).
- Worker → main communication is a global `Channel[string]` of serialized `GenEvent`
  JSON. After each `send`, the worker calls `webview_dispatch` (present in the vendored
  zserge `webview.h`) to wake the main thread, whose dispatch callback drains the
  channel and forwards each event to the page via
  `webviewEval("window.__genEvent(<json>)")`. If the vendored header's dispatch proves
  unusable, fall back to `g_timeout_add` polling the channel at ~30 ms; either way the
  invariant above holds.
- `busy` flag (main thread only): set on spawn, cleared on terminal event; submits
  while busy are rejected with a status message.
- **Cancel** sets a shared atomic flag; the UI unblocks immediately (status "Cancelled",
  busy cleared, generation counter bumped so a stale worker's terminal event is
  ignored). The worker checks the flag between attempts and before mounting; the
  in-flight HTTP call is not aborted (non-goal), its result is discarded.
- The terminal `accepted` event carries the IR; the main thread (not the worker) writes
  the version file, updates HEAD, evals the mount hook, and pushes the refreshed
  timeline. `setStatus`'s loop-pumping hack in `src/shell/main.nim:94-98` is deleted.

## 4. Event stream: one vocabulary for status line, panel, and log

In `gen/core.nim`:

```nim
type EventFn* = proc(ev: JsonNode) {.closure.}   ## nil-safe sink
```

`runGenLoop` gains an optional `events: EventFn` and emits, in order:

| ev | fields | emitted by |
|---|---|---|
| `attemptStart` | `attempt, provider, model` | core, before each attempt |
| `rateLimited` | `waitS` | transport, before each 429 sleep |
| `attemptResult` | `attempt, valid, ms, error` | core, after validation |
| `accepted` | `attempts` | core, terminal success |
| `failed` | `errors[]` | core, terminal failure |

(The shell adds `versionId` when it persists an accepted result; core stays
graph-unaware.) Transports receive the same sink so rate-limit waits — today a silent
multi-minute stall — become visible. `logAttempt` gains `ms`; the `gen/log.jsonl`
record shape is otherwise unchanged.

**Truncation repair** (observed failure: `finish_reason: "length"` at 16 k tokens
yields `} expected` on both attempts, because the repair turn replays truncated JSON).
The Cerebras transport must check `choices[0].finish_reason`: when `"length"`, the
attempt error becomes `"output truncated at max_tokens"` and the repair turn does
**not** replay the truncated content — it instructs: *"Your previous JSON was cut off
at the token limit. Re-emit the complete app more compactly: fewer sample items in
state, same screens."*

## 5. UI: the medium's devtools, living in the shared JS payload

These panels are not chrome around the demo — they are the devtools *of the medium*.
Because an app here is IR + store (no source files, no framework), browser devtools can
only ever show the rendered projection; the real artifacts are visible only to the
runtime. The standard M6 sets: every surface is defined over medium artifacts — events
(build log), versions (VCS), IR + state (source/elements) — never over rendering
internals, so a future native (non-webview) backend inherits the same devtools contract.

Rendering that must be testable lives in the web build, not in native string constants:

- New JS-side module (e.g. `src/renderer/panels.nim`, compiled into `web/app.js` via
  `app.nim`) exposes:
  - `window.__genEvent(json)` — appends a row to the activity panel (attempt, provider,
    model, latency, error path text) and updates the status line phase copy
    ("Asking Cerebras (gpt-oss-120b)… attempt 1", "Repairing (1 error)…",
    "Rate-limited — waiting 15 s…", "Rendered v4 in 2.3 s, attempt 2").
  - `window.__timeline(json)` — renders the version forest as an indented tree
    (creation order, depth = distance from root), head highlighted; clicking a node
    calls the checkout intent.
  - **Inspector** — two tabs over the medium's artifacts: **State** renders the live
    store as a collapsible JSON tree and re-renders on every store change (reuse the
    existing subscription in `ir/state.nim` — the same signal the DOM renderer uses;
    include derived collections, marked read-only); **IR** renders the head version's
    document as it was generated. No new hooks needed for State (the JS side owns the
    store); the mount/remount path refreshes the IR tab.
  - Intent bridge: in the shell, intents go out through `window.external.invoke`
    (`{cmd:"generate", prompt, mode}`, `{cmd:"checkout", id}`, `{cmd:"cancel"}`); in
    the plain web build the bridge is a no-op stub Playwright can spy on.
- The shell page keeps only thin glue: prompt bar (input, mode select New/Morph
  defaulting to Morph once mounted, Generate, Cancel-while-busy) and the two
  collapsible panels' containers. Chrome strings move out of `main.nim` into a
  dedicated `src/shell/chrome.nim` so `main.nim` is orchestration only.
- Panels are `UI = f(events)` — they hold no state the graph/log doesn't; a reload can
  rebuild both from disk.

## 6. Testing strategy

Mirrors the repo's existing split — pure mechanism offline, DOM via Playwright
against the web build, native binary by compile+size, live path via the scorecard:

- `tests/test_graph.nim` (C and JS backends, like `test_core`): add/branch/checkout
  laws, monotonic ids, parent validation, node JSON round-trip, forest reconstruction
  from shuffled file contents, stale/corrupt-file skip.
- `tests/test_genloop.nim` extended: with a fake `AttemptFn`, assert the exact event
  sequences for accept-on-first, repair-then-accept, double-failure; assert the
  truncation error path produces the compact-re-emit repair instruction and does not
  replay the truncated body.
- `e2e/panels.spec.ts`: drive `__genEvent` with a scripted sequence → activity rows +
  status copy assert; drive `__timeline` with a two-branch fixture forest → tree
  renders, head highlight correct, clicking a node fires the checkout intent with the
  right id; inspector — mount meal-shamer, tap "I COOKED IT", assert the State tab
  shows the flipped `cooked` value and the derived grocery list shrank, and the IR tab
  still shows the *generated* document (inspector reflects live state, never mutates
  the version record).
- Shell: builds with `--threads:on -d:release --opt:size`, strip; report size honestly
  against the 5 MB target.
- Live: existing Cerebras scorecard stays ≥ 7/10 (skip gracefully without a key);
  README documents the manual demo (generate → watch attempts stream in the panel →
  morph → branch by checking out an older version and morphing again).
