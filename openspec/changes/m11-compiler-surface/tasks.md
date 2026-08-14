# M11 — tasks

Each task is a verifiable slice. The gate is `scripts/verify.sh m11` (runs M1–M11
cumulative). Tests run via `nim c -r --hints:off tests/test_<name>.nim` (C backend) and
`nim js --hints:off -d:nodejs -o:tests/test_<name>.js tests/test_<name>.nim && node
tests/test_<name>.js` (JS backend) — the M1/M6 convention. A task is done when its test is
green on both backends and `verify.sh m11` passes.

Tasks are ordered so that the brownfield primitive (diff/patch) lands first and every later
task builds on it — each slice is independently meaningful.

---

## T1 — `ir/diff.nim`: apply + validate + reverse (the primitive)

- [ ] New module `src/ir/diff.nim` with `PatchOpKind`, `PatchOp`, `IRPatch`, and `applyPatch`,
  `validatePatch`, `reverse` per design §1. Pure, backend-agnostic (operates on `JsonNode`;
  no platform calls).
- [ ] `validatePatch` bottoms out at the existing `validateCandidate` → `parseIR` (one
  definition of "valid," design invariant 1).
- [ ] New `tests/test_diff.nim`: round-trip `applyPatch` on `fixtures/meal-shamer.ir.json`
      (re-parent a node, rewrite a field, append a row); `reverse` undoes it to the exact
      original JSON; a patch that would dangle a `$bind` or write a derived path is rejected
      by `validatePatch`. Run on C + JS backends.
- [ ] `verify.sh` is NOT touched yet (that's T6). Confirm: `nim c -r tests/test_diff.nim`
      green.

**Exit:** `applyPatch`/`validatePatch`/`reverse` exist and are tested; brownfield edits have a
gate. `diffIR` (structural diff) is **not** here — it is T2.

## T2 — `ir/diff.nim`: `diffIR` (structural diff)

- [ ] Implement `diffIR(a, b)` per design §1. Id-keyed reconciliation where nodes carry an
      `id`, position-keyed otherwise — same rule the renderer uses to reconcile.
- [ ] Add to `test_diff.nim`: take a fixture, hand-edit a copy, `diffIR(orig, edited)` then
      `applyPatch(orig, diff)` reproduces `edited` exactly; `diffIR` of identical IRs is an
      empty patch. C + JS backends.
- [ ] Edge: a node whose `id` moved vs. changed — assert the diff is the *smaller* of the two
      plausible patch sets (sanity that reconciliation is stable, not just any patch).

**Exit:** a structural diff round-trips against `applyPatch`. This powers "show me what
changed" and round-trip tests; it was sequenced after T1 because T1 unlocks the graph and core
work that don't need diff.

## T3 — `gen/graph.nim`: `emPatch` (two lines)

- [ ] Add `emPatch = "patch"` to `EditMode` (`gen/graph.nim:20-22`).
- [ ] Extend the `case mode` in `addVersion` (`gen/graph.nim:81-86`) with the `emPatch` arm
      (needs an existing parent, like `emMorph`).
- [ ] Add to `tests/test_graph.nim`: add a `patch` version off head, assert it stores the
      post-patch IR, and that `timelineJson`/`depth`/`fromNodes` are byte-identical in shape
      to a `morph` version (the graph does not special-case the mode — design invariant 2); a
      `patch` with no parent raises `GraphError`. C + JS backends.
- [ ] Confirm nothing else in the graph changed: `timelineJson`, `fromNodes`, `depth` diffs
      are empty.

**Exit:** the graph's mode vocabulary is `{new, morph, patch}` and all existing graph tests
still pass unchanged.

## T4 — `gen/export.nim`: consolidate the duplicate emitters

- [ ] Delete `src/gen/v0_exporter.nim`.
- [ ] Add `TargetBackend* = enum tbReact, tbHtml, tbNim` and `exportTo*(ir, backend)` to
      `gen/export.nim`; move the existing three bodies into its `case`. Behavior unchanged.
- [ ] Update `gen/emit_export.nim` (imports `v0_exporter` → `export`) and
      `tests/test_v0_export.nim` likewise.
- [ ] `tests/test_v0_export.nim`: add an assertion that `exportTo(ir, tbReact)` exactly
      matched the old `exportToReactComponent` output — i.e. consolidation changed nothing
      observable. The build failing on a stray `v0_exporter` import is part of the gate.
- [ ] Confirm `gen/emit_export.nim` CLI still emits React/HTML/Nim for
      `fixtures/meal-shamer.ir.json`.

**Exit:** one emitter, one entry point, three targets; the duplicate is gone and its old
outputs are byte-identical.

## T5 — `gen/core.nim`: patch-aware `runGenLoop`

- [x] Add the `baseIR: JsonNode = nil` parameter to `runGenLoop` per design §4. When
      `baseIR != nil`, interpret each `attempt` candidate as a patch and validate with
      `validatePatch(baseIR, candidate)`; when `nil`, behavior is today's whole-doc path.
      The ≤2-attempt contract, event stream and logging are shared — only the validate step
      branches. Also added `parsePatch` (JSON array → IRPatch) and moved `validateCandidate`
      from `gen/core` to `ir/parse` to break the resulting cyclic import.
- [x] New `tests/test_genloop.nim` patch cases (no network, C backend per precedent): a valid
      patch off meal-shamer accepts on attempt 1 and stores the *applied* IR; a patch producing a
      dangling `$bind` is rejected (proves the loop validates the applied result, not the raw
      patch); `baseIR == nil` path unchanged. All green on C.

**Exit:** the same loop does whole-doc generation *and* validated-patch generation, with one
shared contract and one definition of valid.

## T6 — Notion live sync + wire `verify.sh m11`

- [ ] Add `NotionTransport` concept + `FakeNotionTransport` to `src/ir/notion.nim`; add
      `syncToNotion`, `syncFromNotion`, `publishPatch` per design §5.
- [ ] Extend `gen/emit_notion.nim` with `--sync <database>` and `--patch <patch.json>` modes;
      keep `--import`.
- [ ] Add to `tests/test_notion.nim`: `publishPatch` against the fake transport republishes
      only the blocks in the subtrees the patch touched (vs. a full re-export). C backend.
- [ ] Add `m11()` to `scripts/verify.sh`: runs T1–T5 tests (C + JS as each specifies) +
      the Notion sync test + the existing `test_v0_export` consolidation check. Add the
      `m11)` case (cumulative: `m1; …; m10; m11`) and update the usage line.
- [ ] Run `bash scripts/verify.sh m11`; confirm M1–M11 green.

**Exit:** the full M1–M11 proof is one command. Notion sync is real but the gate needs no
account.

## T7 — fold M11 into SPEC.md §4

- [ ] Add an `### M11 — The compiler surface: v0-competitive export, Notion launch, brownfield
      diffs` section to `SPEC.md` §4 (after M10), in the existing style: Why / What /
      Divergences. Pull wording from the proposal's "What M11 changes" and the design's
      invariants.
- [ ] Add the §3-level "IR structural diff" note: the diff vocabulary lives in `ir/diff.nim`
      and is the basis for brownfield edits; cross-reference §3 (IR) as the thing being
      diffed.

**Exit:** the spec doc matches the shipped code. Done last so it describes what actually
built, not what was hoped.

---

### Out of scope (recorded, not deferred silently)

- Multi-screen Next.js router + per-intent `setState` handlers + theme-as-Tailwind (design §3
  non-goal) → **M12**, the polish that makes the TSX target a drop-in `app/page.tsx`.
- Real Notion API transport impl behind `NotionTransport` → behind the concept, built when a
  workspace exists; the fake is the permanent gate.
- Storing the patch on the `Version` object for a "show diff" inspector → optional field,
  additive, only if time permits (not a gate).
