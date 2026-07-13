# M6 tasks — implementation checklist

Work in order; each batch is independently green (build + tests) before the next.
Failing test first for every behavior change (SPEC §5).

## 0. Land M5

- [ ] Commit the in-flight M5 work (provider layer, morph, scorecard, m5.sh) once
      `scripts/verify.sh m5` is green — M6 builds directly on it.

## 1. Event stream (`gen/core`, transports) — offline

- [ ] `GenEvent` vocabulary + nil-safe `EventFn` sink in `gen/core.nim`;
      `runGenLoop(events)` emits `attemptStart` / `attemptResult` / `accepted` /
      `failed`; `logAttempt` gains `ms`.
- [ ] Thread the sink through both transports; Cerebras emits `rateLimited(waitS)`
      before each 429 sleep.
- [ ] Truncation handling: check `choices[0].finish_reason == "length"` → error
      `"output truncated at max_tokens"`; repair turn instructs compact re-emit and
      does NOT replay the truncated body.
- [ ] `tests/test_genloop.nim`: event-sequence assertions (accept-first,
      repair-then-accept, double-fail) + truncation repair-turn content.

## 2. Edit graph (`src/gen/graph.nim`) — pure, both backends

- [ ] Node record + `addVersion` / `checkout` / `children` / `head` / `versions` +
      JSON round-trip; parent validation; monotonic ids; acyclic by construction.
- [ ] `tests/test_graph.nim` on C AND JS backends: laws, branching, forest
      reconstruction from shuffled node files, corrupt-file skip.

## 3. Persistence (shell-side I/O)

- [ ] `gen/history/v<N>.json` write-on-accept, `HEAD` file, load-and-reconstruct on
      start (mount HEAD if valid); write order version → HEAD → mount.
- [ ] `.gitignore` covers `gen/history/`.

## 4. Threaded shell (`src/shell/main.nim`)

- [ ] `--threads:on`; worker thread runs `prov.call` with string-only inputs;
      `Channel[string]` + `webview_dispatch` (or `g_timeout_add` fallback) drains
      events to `window.__genEvent`; `webviewEval` from main thread only.
- [ ] Main thread persists accepted IR, updates HEAD, evals mount hook
      (`new` → `__mountIR`, `morph` → `__remountIR`, checkout → `__mountIR` of the
      stored record), pushes refreshed timeline.
- [ ] Busy rejection; Cancel via shared atomic flag + generation counter (stale
      terminal events ignored); delete the `setStatus` loop-pumping hack.
- [ ] Chrome strings move to `src/shell/chrome.nim`; `main.nim` is orchestration only.

## 5. Devtools panels (shared JS payload)

- [ ] `src/renderer/panels.nim` → compiled into `web/app.js`: `__genEvent` activity
      rows + status-line phase copy; `__timeline` indented tree, head highlight,
      click → checkout intent; intent bridge (`external.invoke` in shell, spy-able
      stub in web build).
- [ ] Inspector: State tab (live store + derived, via `ir/state.nim` subscription) and
      IR tab (head version's generated document).
- [ ] Prompt bar: mode select (New/Morph, Morph default once mounted), Generate,
      Cancel-while-busy.
- [ ] `e2e/panels.spec.ts` per design §6 (activity, timeline, inspector).

## 6. Acceptance wiring + docs

- [ ] `scripts/m6.sh`: build web payload → build threaded shell (report size vs 5 MB,
      honestly) → `test_genloop` + `test_graph` (C+JS) → scorecard via
      `resolveProvider()` (skip gracefully without key, still ≥ 7/10 with one).
- [ ] `scripts/verify.sh` gains `m6` (runs m1–m5 first); `e2e/panels.spec.ts` in the
      m6 step.
- [ ] Fold this change into `SPEC.md` as §M6 (matching what was built, divergences
      noted); README documents the demo: generate → attempts stream in the activity
      panel → morph → checkout an older version → morph again to branch; inspector
      shows live state throughout.
- [ ] Move this directory to `openspec/archive/` when `scripts/verify.sh m6` is green.
