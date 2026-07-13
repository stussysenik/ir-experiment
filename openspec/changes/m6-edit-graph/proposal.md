# M6 — Threaded generation, live observability, and the edit graph

**Implementer:** Claude Opus 4.8, working autonomously in this repo.
**Status:** proposed.
**Depends on:** M5 (provider layer, `__remountIR` morph) — currently uncommitted but
mechanically complete on this branch.

## Why

Two problems, one observed and one structural:

1. **The shell stalls, blind.** `src/shell/main.nim` runs the entire generate+repair
   loop synchronously on the GTK UI thread (`onInvoke` → `prov.call`). The window
   freezes at "Summoning the runtime…" for the whole HTTP round-trip — and the Cerebras
   429 path can `sleep()` up to 6×65 s on that same thread. No per-attempt status, no
   spinner motion, no cancel, no visible errors beyond one status line. The rich attempt
   record already exists (`gen/log.jsonl`) but the UI never shows it. Observability is
   not a feature to add on top; it is *impossible by construction* until generation
   leaves the UI thread.

2. **Generation is memoryless.** Each accepted IR overwrites the last. There is no
   history, no way to return to a previous version, no way to try two directions from
   the same base, and no record connecting a prompt to the app it produced. "Morph"
   exists as a mount mode but not as a first-class *edit* you can see, revisit, or
   branch from.

3. **The medium has no devtools — and cannot borrow any.** The product is a new
   programming medium: apps exist as IR documents + a live state store, shaped by
   prompting, not by editing source files. Its audience is the person conversing an app
   into being, not a programmer with a browser inspector. Common developer tools see
   only the rendered DOM — never the app's actual substance (the IR, the store, the
   derived collections, the edit that produced this version). So the runtime must ship
   its own native equivalents, and M6 sets that standard: **activity panel** = the
   build log, **edit graph timeline** = version control, **inspector** = view-source +
   elements panel, all defined over the medium's real artifacts (events, versions, IR,
   state) rather than over rendering internals.

## What

M6 makes the generation loop a **session over an edit graph**:

- **6.a Threaded generation.** Generation runs on a worker thread; the UI thread only
  paints and dispatches. The webview stays live throughout; re-entrant submits are
  rejected while busy; a Cancel control discards an in-flight generation.
- **6.b Event stream.** `gen/core` emits typed `GenEvent`s (attempt start/result,
  rate-limit waits, truncation, accepted/failed) through an injectable sink — consumed
  by the status line, an activity panel, and `gen/log.jsonl`. Offline-testable with a
  fake attempt function, exactly like the existing mechanism tests.
- **6.c Edit graph.** Every accepted IR becomes an immutable **version node** in a
  persistent DAG under `gen/history/`. An **edit** is a typed edge: v0 modes are `new`
  (fresh root, reset mount) and `morph` (child of head, state-carrying remount).
  Checkout moves head to any node; editing from a non-leaf creates a branch. The mode
  vocabulary is the extension point: future edit modes (`theme`, `patch`, …) add an
  edge type and its mount semantics without touching graph structure, storage, or UI.
- **6.d Devtools UI.** Prompt bar gains New/Morph mode and Cancel; three collapsible
  panels form the medium's native devtools: an **activity panel** rendering the event
  stream (build log), a **timeline panel** rendering the graph as an indented tree with
  head highlighted, click-to-checkout (version control), and an **inspector** showing
  the head version's IR document and the live state store, updating as actions mutate
  it (view-source + elements). All panel rendering lives in the shared JS payload
  (Playwright-testable in the plain web build; the native shell drives the same hooks).

## Non-goals

- No abortable sockets — Cancel discards the result; the worker finishes quietly.
- No IR structural-diff viewer, no acceptance-check vocabulary (candidate M7s).
- No change to the IR contract (§3), the schema, or the Nim types. This milestone is
  shell architecture + generation bookkeeping only.
- No history GC/pruning; history is append-only and unbounded by design.

## Definition of done

`scripts/verify.sh m6` exits 0 (runs m1–m5 first, per convention). See `tasks.md` for
the acceptance breakdown; SPEC.md gains an §M6 section matching what was actually built.
