# M11 — design: the compiler surface

This design turns the M1–M10 runtime into a **multi-target compiler with a diff-based edit
model**. It is grounded in the code that exists: the edit graph (`gen/graph.nim`, M6), the
two near-identical multitarget emitters (`gen/export.nim` + `gen/v0_exporter.nim`), the
provider-agnostic generation loop (`gen/core.nim`, M5), and the Notion interop
(`src/ir/notion.nim`). Where a proposal says "add a mode" or "consolidate the emitters," this
document says exactly which lines move and what invariant holds after.

---

## 0. The one structural decision

**A generation's product is no longer always a whole IR doc. It is a whole doc *or a patch*.**

Everything else follows. The edit graph already models a session as a DAG of versions whose
edges are typed by `EditMode` (`gen/graph.nim:20-22`); a `patch` is just another edge type, so
the timeline, the storage and the JSON round-trip need **no** schema change — the proposal's
"appears in the graph with no change to any of them" is literally true, because `addVersion`
(`gen/graph.nim:76`) takes the *resulting IR*, not a recipe for producing it. The recipe
(produce + mount) is composed by the caller, which is what lets a future mode register without
touching the graph.

> Honest correction to the graph's own doc comment (`gen/graph.nim:11`): it describes produce/mount
> as two functions the graph dispatches. The code does not do that yet — `addVersion` takes a
> ready `ir: JsonNode`. The real extension point is the `EditMode` enum plus the `case mode`
> block in `addVersion`. M11 adds `emPatch` to both and lets the caller (diff + the morph mount,
> already implemented in §M5.b / `__remountIR`) compose them. No callback table is introduced;
> that would be speculative abstraction.

---

## 1. `ir/diff.nim` — the brownfield primitive

A pure, backend-agnostic module operating on `JsonNode` (no platform calls, so it compiles on
the C and JS backends and is unit-testable offline — the same portability law as the graph).

### Patch vocabulary

```nim
type
  PatchOpKind* = enum pkAdd, pkRemove, pkUpdate, pkAddToArray, pkRemoveFromArray
  PatchOp* = object
    kind*: PatchOpKind
    path*: string          ## JSON-pointer-ish path into the IR, e.g. "screens.0.root.children.2"
    value*: JsonNode       ## for add/update/addToArray
  IRPatch* = seq[PatchOp]
```

The vocabulary is intentionally small — the IR is a closed language (SPEC §3), so every edit is
one of: insert a node, delete a node, rewrite a field, append/remove a row. A patch is ordered;
later ops see the effect of earlier ones, so a single pass applies it.

### Procs

```nim
proc diffIR*(a, b: JsonNode): IRPatch
  ## Structural diff: the ordered patch that turns IR `a` into IR `b`. Pure. Used by tests and
  ## (with a parser for the model's patch output) to reconstruct an edit the model described.
  ## Keys on stable node `id` fields where present, else on structural position — the same
  ## rule the renderer uses to reconcile, so a generated patch and a DOM morph never disagree.

proc applyPatch*(base: JsonNode, patch: IRPatch): JsonNode
  ## Returns a NEW IR (`base` is untouched) with the patch applied. Raises `PatchError` on a
  ## bad path or a kind/path mismatch — apply is total over valid IRs, so a bad patch fails
  ## closed instead of corrupting the doc.

proc applyPatch*(base: var IR, patch: IRPatch)   ## typed wrapper: applyPatch(base.toJson, patch) then parseIR

proc validatePatch*(base: JsonNode, patch: IRPatch): tuple[ok: bool, err: string]
  ## The gate: `validateCandidate(applyPatch(base, patch))` — apply, then run the SAME strict
  ## parser the runtime uses. This is what makes a patch a *validated* edit rather than a
  ## hope. Cheaper than a second LLM call; catches the errors a raw-schema check on the patch
  ## itself never would (a patch that produces a dangling `$bind`, a navigate to a screen the
  ## patch also deleted, a write to a derived path).

proc reverse*(patch: IRPatch): IRPatch
  ## Inverse ops for undo/rollback. Every `add`→`remove` with the same path+value, etc.
```

`diffIR` is the one piece that needs care (id-keyed vs position-keyed reconciliation), and it is
the only piece that is not a trivial recursion — it is also the only piece that has no existing
implementation to lean on. The rest are thin. **Tasks therefore sequence `applyPatch` +
`validatePatch` + `reverse` first (they unlock the graph + core work), `diffIR` second (it is
only needed for "show me what changed" and for round-trip tests).**

---

## 2. `gen/graph.nim` gains `emPatch` (minimal)

```nim
EditMode* = enum
  emNew = "new"      ## fresh root: reset mount, prompt only
  emMorph = "morph"  ## child of head: state-carrying remount, parent's IR as context
  emPatch = "patch"  ## child of head: apply a validated patch, morph-mount the result
```

And in `addVersion` (`gen/graph.nim:81-86`), extend the `case mode`:

```nim
of emPatch:
  if parent.len == 0: raiseGraph("a 'patch' version needs a parent")
  if parent notin g: raiseGraph("unknown parent version '" & parent & "'")
```

That is the **entire graph change**: two lines. The `Version` object (`gen/graph.nim:24-32`)
already stores the resulting `ir`, so a patch version stores its post-patch IR exactly like a
`morph` stores its regenerated one. `timelineJson`, `depth`, `fromNodes` are all mode-agnostic
and need no change. A `patch`'s `prompt` carries the human/model instruction; its `ir` is the
validated result. (If we later want to store the patch itself for "show diff," we add an optional
`patch: JsonNode` field to `Version` — additive, not a migration — but that is not required for
M11, so it is a task only if time permits.)

**Mount semantics:** a `patch` mounts exactly like a `morph` — `__remountIR`, carrying overlapping
top-level state per §M5.b. The state-preservation story is identical; only the *produce* step
differs (apply a patch vs. regenerate). This is the design paying for the graph's "nothing may
special-case a mode" rule: mount is shared, produce is the delta.

---

## 3. `gen/export.nim` — one emitter (consolidation)

`gen/export.nim` and `gen/v0_exporter.nim` are near-identical (confirmed: same three procs,
`nodeToReactTsx`, `exportToReactComponent`, `exportToHtmlStandalone`, `exportToNimCode`; the only
difference is `export.nim` imports `../ir/[types, notion]` while `v0_exporter` imports only
`../ir/types`, and a `bkLiteral` guard on `n.value.lit.kind`). This is the defect the proposal
flagged. Fix:

1. **Keep `gen/export.nim` as the single emitter** (it already pulls in notion). **Delete
   `gen/v0_exporter.nim`.**
2. Update the one importer, `gen/emit_export.nim`, to `import export` (currently imports
   `v0_exporter`). Update `tests/test_v0_export.nim` likewise.
3. Parametrize the target with an enum instead of three top-level procs, so a fourth target is
   one case, not a fourth copy:

```nim
type TargetBackend* = enum tbReact, tbHtml, tbNim

proc exportTo*(ir: IR, backend: TargetBackend): string
  ## one entry point dispatching to the existing React/HTML/Nim bodies, unchanged.
```

The existing three bodies move into the `case` unmodified. The `"use client"` / `useState` /
single-screen React output is kept as-is for M11 — making it a *runnable multi-screen app with a
router and action handlers wired to `setState`* is a real chunk of work that the proposal's
"competitive to v0" claim actually requires, so it is **scoped as M11-hard/M12 polish** and
recorded here as a non-goal with a concrete follow-up, not silently dropped:

> **Non-goal, recorded for M12:** a multi-screen Next.js router, per-intent action handlers
> wired to `setState`, and theme-as-Tailwind-config. M11 produces the single-screen component
> the emitter already emits, consolidated under one entry point. The "runnable app" claim for
> M11 is satisfied by the standalone HTML target (zero build step) and the consolidated TSX
> target (a real `"use client"` component a developer can drop into `app/page.tsx`).

The emitter stays pure and parametric — theme is fully separable because the IR already keeps
it in `ir.theme`; exporting a theme swap changes zero emitter logic, which is the test of
whether the emitter is *parametric* or just *big*.

---

## 4. `gen/core.nim` — patch-aware generation loop

`runGenLoop` (`gen/core.nim:143`) is provider-agnostic and owns the ≤2-attempt contract. The
change: when there is a current head IR, the loop should ask for a **patch** and validate the
*applied result*; when there isn't, it asks for a whole doc as today.

This is a wrapper, not a rewrite of `runGenLoop`, because the loop's contract (≤2 attempts,
truncation handling, event stream, logging) must not fork into two divergent copies:

```nim
proc runGenLoop*(prompt, logFile, provider, model: string, attempt: AttemptFn,
                 events: EventFn = nil; baseIR: JsonNode = nil): GenOutcome {.gcsafe.}
  ## When baseIR != nil, `attempt` is interpreted as a PATCH producer: each candidate is a
  ## patch JSON, and validation is `validatePatch(baseIR, candidate)` — i.e. apply then parse.
  ## When baseIR == nil, behavior is identical to today (whole-doc generation). The ≤2-attempt
  ## contract, the event stream and logging are shared; only the validate step differs, and
  ## that difference is the `baseIR.isNil` branch inside the loop body.
```

The provider layer (`gen/provider.nim`) is untouched — it returns a `JsonNode` candidate and
has no opinion about whether that candidate is a whole doc or a patch. The meaning of the
candidate is a property of the *loop's* context, which is exactly the seam the design needs.

`validateCandidate` (`gen/core.nim:121`) stays as the whole-doc gate; `validatePatch` (§1) is the
patch gate. Both bottom out at the same `parseIR`, so "valid" has one definition.

---

## 5. Notion as a launch surface — wired sync

`src/ir/notion.nim` already has `exportToNotionBlocks`, `importFromNotionBlocks`,
`syncNotionDatabase`, and `gen/emit_notion.nim` is its CLI. M11 wires them into a **live sync**
with a swappable transport so the gate runs without a real Notion account:

```nim
type
  NotionTransport* = concept x
    publish(x, blocks: JsonNode)            ## IR → Notion page/blocks
    readDatabase(x, name: string): JsonNode ## Notion collection → state rows

proc syncToNotion*(ir: IR, t: NotionTransport)
proc syncFromNotion*(doc: var IR, t: NotionTransport, databaseName: string)
proc publishPatch*(ir: IR, patch: IRPatch, t: NotionTransport)
  ## re-export only the subtrees the patch touched, instead of the whole doc — this is the
  ## "brownfield edit re-publishes only what changed" capability.
```

A `FakeNotionTransport` (in-memory, in the test) is the gate; the real Notion API client is one
transport impl behind the concept, and **never** appears in a test (no secrets in repo — the
standing rule). `emit_notion` gains `--sync <database>` and `--patch <patch.json>` modes; the
existing `--import` mode stays.

---

## 6. Verification — what `verify.sh m11` proves

`scripts/verify.sh` gets an `m11()` and an `m11)` case (cumulative, per convention). The gate
needs no live LLM and no Notion account:

| step | proves | how |
|------|--------|-----|
| 11.a | diff/patch core | `tests/test_diff.nim`: `applyPatch` + `validatePatch` + `reverse` round-trip on real fixtures; a patch that would dangle a `$bind` is rejected by the apply-then-parse gate. |
| 11.b | graph `emPatch` | `tests/test_graph.nim`: add a `patch` version off head, assert it stores the post-patch IR, `timelineJson`/`depth`/`fromNodes` unchanged; a `patch` with no parent raises `GraphError`. |
| 11.c | single emitter | `tests/test_v0_export.nim` (unchanged bodies) + an assertion that `exportTo(ir, tbReact)` matches the existing React output — i.e. consolidation changed nothing observable. Delete `v0_exporter.nim`; the build fails if anything still imports it. |
| 11.d | patch-aware loop | `tests/test_core.nim`: with a `baseIR`, a `runGenLoop` whose `attempt` returns a valid patch accepts on attempt 1; one that returns a patch producing a dangling bind is rejected — proving the loop validates the *applied* result, not the raw patch. No network. |
| 11.e | Notion sync | `tests/test_notion.nim` (existing 3) + `publishPatch` against `FakeNotionTransport`: a patch touching only screen 0 republishes only screen 0's blocks. |

`m11` runs **after** `m10` (cumulative), so `verify.sh m11` is the full M1–M11 proof.

---

## 7. Invariants (the things a reviewer checks)

1. **One definition of "valid."** Whole-doc and patch validation both end at `parseIR`. A patch
   is valid iff its application is a valid IR — there is no second validator to drift.
2. **The graph never special-cases a mode.** `timelineJson`/`depth`/`fromNodes`/`fromNodes`
   are unchanged; only the `EditMode` enum and the `addVersion` `case` grow by one arm.
3. **Emission is parametric.** The emitter takes a `TargetBackend`; theme is data; no emitter
   branch keys on a specific app. Swapping a theme changes zero logic.
4. **No secret touches the repo / a test.** Notion sync is behind `NotionTransport`; the gate
   uses a fake.
5. **Brownfield is a patch, not a rewrite.** A `patch` version shares the morph mount; only
   produce differs. State preservation is §M5.b's, not re-derived.
