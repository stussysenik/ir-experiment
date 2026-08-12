# PROVEN.md — what moved the needle (and what didn't)

A shared pair-programming ledger. **Human + Claude both read and update this.** One row =
one habit / tactic / move. `nudge` = did it actually advance the product this session?
Rating: **yes** (shipped or unblocked something real) · **partial** (worked but cost more than
it should) · **no** (busywork, roll it back). When a row flips to `no`, delete it — the sheet
is for leaning *in*, not archiving failure.

The point is **fast feedback, not long writing.** If a row can't be judged in one build/test
cycle, it's too big — split it.

---

## North star (the bar everything is judged against)

> **"Build till Ivan Zhao and Steve Jobs could fully see an end-to-end series of real
> applications being created."** — 2026-08-12

Two product temperaments, one bar:
- **Zhao** (Notion): the medium must be something you can *think in*. A creation loop tight
  enough that the app feels alive and legible as you build it — parametric, not pixel-pushing.
  The diff/brownfield model is his: iterate on a living thing, don't regenerate.
- **Jobs**: end-to-end, the *whole* stack visible and working, "it just works." Real apps, not
  demos. A **series** — the range must be obvious from one watching, not argued. Every app must
  be a complete, runnable, shippable thing at the end of the loop, not a screenshot of a promise.

**What this means for the build:** the gate for any milestone is not "it exports" or "it passes
tests" — it's "could we put a person in front of this, watch them create a real app start to
finish, and have both Jobs and Zhao nod?" M11's "competitive to v0" is the Jobs half (runnable,
multi-target, real). The diff model is the Zhao half (tight loop, iterate don't rewrite).

---

## Operating rhythm (how we work)

| move | nudge | evidence / cost |
|------|-------|-----------------|
| **verify.sh mN cumulative gate** — one command is the only definition of done; runs M1→N | **yes** | `verify.sh m10` green M1–M10. Stopped "is it done?" arguments cold. |
| **OpenSpec change per milestone** — proposal/design/tasks → implement → fold into SPEC.md §4 → archive | **yes** | M10 + M11 landed this way; next session picks up tasks.md and starts. |
| **Cheap gate first: unit + CLI test, no live LLM / no browser** — design every milestone to pass offline | **yes** | M11 design gates (diff/graph/core/notion) all run without a key or Notion account. |
| **Schema-validate fixtures before blaming code** — c3b192a pattern | **yes** | The one real M1 defect was a stale-dialect fixture, not runtime code. Fixed in minutes once the schema was the judge. |
| **Read the real API before writing the design** — grep the exact signature, don't re-derive | **yes** | M11 design grounded in `addVersion:76`, `runGenLoop:143`, the two exporter files. Caught that the graph's "produce/mount callbacks" doc is aspirational — the real seam is the enum + case block. |
| **Memory files for cross-session continuity** — MEMORY.md index + one file per topic | **yes** | `m11-compiler-surface-next.md` carried the untracked foundation files + duplication defect into this session without re-deriving. |
| **Background long runs + poll output file** — survive the 120s tool timeout | **yes** | verify.sh m10 + scorecard run as `run_until`, polled via until-loop. |
| **Pair spec: human brings vision, Claude grounds in real code, commits the artifact** | **yes** | M11 proposal/design/tasks written this session, committed faaeaa5, handed off clean. |

## Product moves (what we build *with*)

| move | nudge | evidence / cost |
|------|-------|-----------------|
| **Diff/patch as the brownfield primitive** (`ir/diff.nim` + `emPatch`) — edits are validated patches, not whole-doc regen | **pending** | Designed M11 T1–T3; not yet built. The bet: this is the v0 differentiator. |
| **Single multitarget emitter** — consolidate `export.nim` + `v0_exporter.nim` into `exportTo(ir, backend)` | **pending** | Duplication confirmed (near-identical). M11 T4. |
| **Notion as a compile target behind a swappable transport** — `NotionTransport` concept, fake for the gate | **pending** | `notion.nim` export/import/sync exist; M11 T6 wires the live sync + gate. |
| **Patch-aware generation loop** — `runGenLoop` takes `baseIR`, validates applied result | **pending** | M11 T5. Bet: catches errors a raw patch-schema check never would. |
| **State-preserving morph** (`__remountIR`, §M5.b) — carry overlapping top-level state across regen | **yes** | M5.c e2e: cook a meal → remount a structurally-different IR → cooked survives. `emPatch` reuses this mount (design §2). |
| **Cerebras as the demo provider** — fast materialization | **partial** | Mechanism works; blocked all session by `429 token_quota_exceeded` (env, not code). Resets daily — retry scorecard after reset, don't chase it. |
| **Playwright e2e for visual milestones** (renderer flow, theme-swap, morph) | **yes** | M2/M3/M5 gates. Used only where the deliverable *is* visual — not for logic (per "Functional Visual First"). |

## Anti-patterns we rolled back (don't repeat)

| move | nudge | why |
|------|-------|-----|
| Running the full cumulative gate to check one file | **no** | Wastes minutes + quota. Run the ONE unit test for the file you touched first; cumulative is the expensive last check. |
| Re-reading a file you just edited to "verify" | **no** | Edit/Write fails if the change didn't land. Trust the tool; grep for the identifier instead. |
| Generating the whole IR when only a fixture's dialect was stale | **no** | c3b192a: the runtime was fine; the *fixture* was wrong. Validate inputs before blaming the pipeline. |

---

## How to use this (pair-programming rules)

1. **Before a build session:** scan the `yes` rows — those are your defaults, lean into them.
2. **After each task:** add a row (or flip a `pending` → `yes/no`). Takes 30 seconds. If you
   didn't update it, the loop didn't happen.
3. **When something costs more than one cycle:** mark `partial`, name the cost in the evidence
   column, and ask whether to simplify before doing it again.
4. **Human updates freely** — this is your operating sheet as much as mine. A row I can't
   judge (it's about *your* workflow) is yours to rate.
5. **Ship the sheet with the repo** — it's a first-class artifact, not chat history. Next
   session reads PROVEN.md before touching code.
