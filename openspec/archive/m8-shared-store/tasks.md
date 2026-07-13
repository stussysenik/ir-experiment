# M8 tasks

## 8.a — the shared store (`src/host/store.nim`)
- [x] `storeHome()` / `appDir(appId)`: `IR_RUNTIME_HOME` env, else platform app-support dir.
- [x] `readStore` / `writeStoreAtomic` (tmp + fsync + rename), `withLock` (flock LOCK_EX).
- [x] `initApp(ir)`: write `app.ir.json`; create `store.json` at rev 0 from `ir.state` if absent.
- [x] `mutate(appId, fn)`: locked read → `fn(state)` → write, rev+1. Returns the new rev.
- [x] `casWrite(appId, baseRev, state)`: locked; rejects (returns false + the authoritative
      `{rev,state}`) when the file has moved on.
- [x] Torn/unparseable `store.json` is an error, never a silent re-init.

## 8.b — dispatch across the process boundary
- [x] `src/host/dispatch.nim`: `dispatchIntent(appId, id, args) -> string` — load `app.ir.json`,
      `mutate` with `runIntent` replayed against the freshest state. Same interpreter as a tap.
- [x] `src/host/abi.nim` (`--app:lib`): `ir_dispatch(appId, intentId, argsJson) -> cstring`,
      idempotent `NimMain` guard. Builds `build/libirruntime.{dylib,so}`.
- [x] `src/host/cli.nim` → `build/irstore`: `init <ir.json>` | `dispatch <appId> <id> <json>` |
      `get <appId>`.

## 8.c — the Swift half becomes real (`src/gen/intents.nim` + golden)
- [x] Emit `IRRuntime.appId` from `ir.meta.id` (declared, never inferred).
- [x] Emit `IRSharedStore.install()` — `dlopen` + `dlsym("ir_dispatch")` → closure; missing library
      still yields `false` → `IRIntentError.noRuntime` (M7's graceful path, preserved).
- [x] `dispatch` keeps its **frozen signature**; body becomes `dispatcher ?? IRSharedStore.install()`.
- [x] Regenerate `fixtures/golden/intents/` (byte-for-byte gate still holds on both backends).
- [x] `tests/test_intents.nim`: assert the emitted support file carries the declared appId.

## 8.d — the renderer becomes a projection
- [x] `renderer/dom.nim`: `rev` on the renderer; `applyState(rev, state)` → swap `store.state` →
      `commit()` (derived + subscribers, so nothing can drift); suppress persist while applying.
- [x] `app.nim`: `window.__applyState(json)`; on commit emit a `persist` intent
      `{rev, state}` through the existing bridge (`window.__intents` in the web build).
- [x] `shell/main.nim`: write `app.ir.json` + seed store on mount/checkout; handle the `persist`
      intent (CAS; on reject push authority back); watcher thread polls `rev` and pushes
      `__applyState` via the existing `Channel` + `webview_dispatch`.

## 8.e — the gate
- [x] `tests/test_store.nim` (C backend): rev monotonic, atomic write, torn file rejected, CAS
      rejects a stale write, **N real concurrent processes lose no update**.
- [x] `scripts/m8.sh`: build lib + CLI; init a temp home from the fixture; **dispatch from a separate
      process** and assert the store moved exactly as `runIntent` specifies; on macOS compile+link+
      **run** a Swift executable calling `IRRuntime.dispatch`; skip gracefully with an honest message
      otherwise.
- [x] `e2e/live-store.spec.ts`: `__applyState` from outside → gold star renders, groceries drop the
      eggs; a tap emits `persist` with the base rev.
- [x] `scripts/verify.sh m8` (runs m1–m7 first) exits 0.

## 8.f — fold back
- [x] SPEC.md: §3.8 (the shared store contract) + the M8 milestone section + divergences.
- [x] README.md: the M8 section — the cold-invocation demo, the honest remaining gap (M9, the bundle).
- [x] Archive this change.
