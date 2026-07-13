# M8 design — the shared persistent store

## The inversion

Before M8 the store is an in-memory `Store` object living in the JS heap of a webview. It is the
authority, and it is process-local. Those two facts are incompatible with a capability surface,
because a capability is by definition invoked from *somewhere else*.

M8 inverts it:

| | before | after |
|---|---|---|
| authority | the JS `Store` in the webview | `store.json` on disk |
| the JS `Store` | the truth | a **projection**, kept in sync |
| a mutation | mutate object, notify subscribers | serialize through the file, *then* notify |

Everything else in the design follows from that one sentence.

## On-disk shape

```
$IR_RUNTIME_HOME/<appId>/
  app.ir.json     # the head version's IR — the document whose intents are installed
  store.json      # {"rev": 7, "state": { ... }}   ← the authority
  store.lock      # flock target; never read
```

`IR_RUNTIME_HOME` defaults to the platform's app-support dir (`~/Library/Application Support/IRRuntime`
on macOS, `$XDG_DATA_HOME/ir-runtime` on Linux) and is overridable by env — which is what lets the
whole thing be tested in a temp dir.

`app.ir.json` is written by the shell on every mount/checkout, so **the installed capability surface
is a function of the head version**: morph the app and its intents change with it. `store.json` is
the live state — the mutated store, unlike `gen/history/v<N>.json` which is the IR *as generated*.
Those are different artifacts on purpose and M6's rule still holds: acting on the app moves state,
it never rewrites the version.

## The commit protocol

Every writer, in every process, does the same thing:

```
flock(store.lock, LOCK_EX)          # the single serialization point
  read store.json  → (rev, state)   # freshest state, always
  mutate                            # ← the only step that differs per writer
  write store.json.tmp, fsync, rename(tmp → store.json)   # atomic; no torn reader
flock(LOCK_UN)
```

`rename(2)` is atomic on POSIX, so a reader either sees the whole old file or the whole new one —
never a half-written one. A file that fails to parse anyway (hand-edited, disk corruption) is
**rejected, not repaired** — the same discipline M6 applied to a torn version file.

### Two writers, and why they are asymmetric

**An intent** (`ir_dispatch`, any process) mutates by *replaying*: it reads the freshest state under
the lock and runs `runIntent` against it. Replay is deterministic, so an intent can always be applied
to whatever it finds. **An intent never loses a race.**

**A tap** (the renderer) cannot replay: the action list ran in the webview against `$item`/`$index`
scope the file knows nothing about. So the renderer commits **optimistically and locally**, then
persists with a **compare-and-swap on `rev`**: "write this state, but only if the file is still at
the rev I read it at." If the CAS fails, someone else (an intent) wrote in between — the tap's write
is **rejected**, and the shell pushes the authoritative state back into the webview, which re-renders.

That asymmetry is honest and it is the correct one: the writer that *can* be replayed wins, and the
writer that can only be re-read yields. Lost updates are impossible in either direction. The cost is
that a tap landing in the same tick as a Siri call is discarded and the UI snaps to authority — a
race so narrow it is a correctness concern, not a UX one, and it is asserted in the tests rather than
hoped about.

## No echo

The shell must not push its own write back into the webview as if it were foreign. It tracks the last
`rev` it is known to be in sync with and pushes only when `fileRev > lastSyncedRev`. The webview
likewise suppresses `persist` while it is applying an inbound state, so an external write cannot
ping-pong. One flag on each side; no protocol.

## The Swift bridge — and why the frozen signature survives

M7 froze `IRRuntime.dispatch(_ intent: String, _ argsJSON: String) -> Bool` and declared
`public static var dispatcher: ((String, String) -> Bool)?` as the seam a host would fill. M8 fills it
and **changes neither declaration**:

```swift
public static func dispatch(_ intent: String, _ argsJSON: String) -> Bool {
    let d = dispatcher ?? IRSharedStore.install()   // lazy: a cold Siri call installs it
    return d(intent, argsJSON)
}
```

`IRSharedStore.install()` `dlopen`s `libirruntime` and returns a closure over `ir_dispatch`. Three
consequences worth naming:

- **`dlopen`, not a bridging header.** The generated Swift keeps compiling with *zero* extra `swiftc`
  flags (Foundation/Darwin only), so M7's typecheck gate is unchanged rather than special-cased. And
  it is not a workaround — dynamically loading the runtime is precisely what "a host installs a
  dispatcher" means.
- **Lazy install is what makes a cold invocation work.** Siri fires when the app is not running; the
  intent process mutates the file and exits. The app picks it up on next launch. A shared-memory or
  IPC-to-the-running-app design would simply fail this case, which is the *common* case for an
  assistant.
- **If the library is absent, the closure returns `false`** and the intent throws
  `IRIntentError.noRuntime` — byte-for-byte M7's behavior. The graceful path is preserved, not
  bolted on.

`appId` moves into the generated support file as a declared constant read from `ir.meta.id`. That
retires the file's "identical for every app" note (recorded as a divergence): the emitter still only
*formats* declared values — it infers nothing.

## The C ABI

```c
const char *ir_dispatch(const char *appId, const char *intentId, const char *argsJson);
/* "" on success; otherwise the runtime's pathed error. Owned by the library. */
```

One function, because one function is what the surface needs. The home dir comes from the environment
inside Nim, so no caller has to know the layout. The Nim side is `--app:lib --mm:orc`, with an
idempotent `NimMain` guard on entry.

`build/irstore` (`init` | `dispatch` | `get`) is the same code path with a `main`, which is what lets
the cross-process test run on Linux with no Swift toolchain — and gives the medium an honest CLI.

## Reuse, not new machinery

- The mutation interpreter is `runIntent` (M7). Unchanged.
- The derived-collection recompute and the subscriber fan-out are `store.commit()` (M1). Unchanged —
  `__applyState` swaps `state` and calls it, so derived collections and the renderer cannot drift.
- The watcher→UI hop is M6's `Channel[string]` + `webview_dispatch`. The store watcher is a **second
  producer** on the event path the generator already established; the "eval only on the main thread"
  ownership rule is inherited, not re-invented.
- The page→shell hop is M6's one bridge (`generate`/`checkout`/`cancel`/`ready`), which gains
  `persist`. In the web build it lands in the spy-able `window.__intents`, so Playwright can assert
  it without a webview — same trick M6.d used.

## What stays a non-goal

- **No IPC to a running app, no shared memory, no daemon.** The file *is* the channel. It survives
  process death, which is the property an assistant actually needs.
- **No incremental sync / CRDT.** Whole-state writes with CAS. The state of an app in this runtime is
  a small JSON document; a merge engine here would be speculative complexity, and the CAS makes the
  simple thing *correct* rather than merely convenient.
- **No `.app` bundle, no codesigning, no LaunchServices registration.** That is M9, and it is the
  reason M8 still cannot say the word "Siri" without a qualifier.
