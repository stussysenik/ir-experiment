# M8 — The shared persistent store: closing the loop on the capability surface

## Why

M7 gave the IR a capability surface and compiled it to real App Intents that `swiftc`
typechecks against Apple's framework. It also left, on purpose and in writing, exactly one
gap:

> `IRRuntime.dispatch` has a **frozen signature and an empty implementation** — it returns
> false until a host installs a dispatcher.

So today the generated Swift is a compiler artifact with nothing on the other side of it.
Siri can be *offered* the intent; invoking it moves nothing. The reason is structural, not a
missing feature: **the store lives in JS inside the webview.** It is a process-local, in-memory
object. An App Intent runs in another process — often when the app is not running at all — and
there is literally no address it could write to.

M8 removes that gap by moving the store's *authority* out of the webview and into a **shared,
persistent, cross-process store**. The renderer keeps a copy; the file becomes the truth.

This is the milestone that turns "the IR describes system capabilities" from a claim about a
compiler into a claim about a running system.

## What changes

1. **A shared store on disk** (`src/host/store.nim`) — `{rev, state}` in one JSON file per app,
   under `$IR_RUNTIME_HOME/<appId>/`. Every mutation is a locked read-modify-write that bumps
   `rev` and lands via atomic rename. This is the single serialization point for *every* writer:
   a button tap, a Siri phrase, a background job.

2. **A C ABI over the Nim core** (`src/host/abi.nim` → `libirruntime`) exposing
   `ir_dispatch(appId, intentId, argsJson) -> const char*` (`""` = ok, else the pathed error).
   It parses the app's IR, takes the lock, replays `runIntent` against the *freshest* state, and
   commits. No second interpreter: it is the same `runIntent` M7 shipped, the same one a tap uses.

3. **`IRRuntime.dispatch` gets a real body.** Its **signature stays frozen** — M7's contract holds
   exactly — because the support file already declared `dispatcher` as an *installable closure*.
   M8 installs one: it `dlopen`s the runtime library and calls `ir_dispatch`. Lazy, so an intent
   invoked *cold* (Siri, app not running) still works: it mutates the file, and the app sees it on
   next launch or, if running, within a poll tick.

4. **The renderer becomes a projection.** `window.__applyState({rev, state})` pushes authoritative
   state in; the store's existing commit signal pushes local mutations out through the existing
   bridge as a `persist` intent. The shell watches the file and bridges the two, reusing M6's
   `Channel` + `webview_dispatch` path — the store watcher is just a second producer on the event
   path the generator already uses.

5. **A CLI** (`build/irstore`: `init` / `dispatch` / `get`) so the cross-process proof runs on both
   platforms and does not depend on a Swift toolchain.

## The claim, and how it becomes an exit code

> **An intent fired from a different OS process moves the running app's state — and the app
> renders it — with no UI interaction and no shared memory.**

- `tests/test_store.nim` — the store's laws: rev is monotonic, writes are atomic, a torn file is
  rejected not half-read, and **N concurrent OS processes hammering the same store lose no update**
  (spawn them for real; assert `rev == N` and every mutation survived).
- `scripts/m8.sh` — `build/irstore dispatch markCooked '{"mealIndex":2}'` from a **separate process**
  changes the store file exactly as `runIntent` specifies.
- On a Mac: a Swift executable that links the *real* `IRRuntimeSupport.swift`, calls
  `IRRuntime.dispatch("markCooked", ...)`, and **runs**. This upgrades M7's `-typecheck` to
  *compile → link → execute*: the body that was empty is now executed for real, from Swift.
- `e2e/live-store.spec.ts` — the renderer half, headless: state applied from outside redraws the
  app (gold star appears, grocery list drops the eggs), and a tap emits a `persist` carrying the
  new state and the rev it was based on.

## What M8 will *not* claim

That **Siri**, the assistant, speaks to this app. Discovery by Siri/Shortcuts needs a signed `.app`
bundle with the AppIntents metadata registered with LaunchServices — that is packaging, not
runtime, and it is the honest remaining gap after M8 (**M9 — the bundle**). What M8 proves is
everything on the runtime side of that boundary: the dispatcher exists, executes, is reachable
across process boundaries, and the app it moves redraws.

The end-to-end *window* loop (real webview repainting from an external process's write) needs a
display and is verified by hand — `scripts/m8.sh` says so plainly rather than implying its green
exit proves it, exactly as M6 did for "the window stays alive."
