## The shared, persistent store (§3.8) — the authority the renderer projects.
##
## Until M8 the store was an in-memory object in the webview's JS heap: process-local, and
## therefore unreachable by the very callers a capability surface exists for. An App Intent
## runs in *another process*, often while the app is not running at all, so there was no
## address it could write to. This module moves the authority onto disk.
##
## One file per app, `{rev, screen, state}`, and one rule: **every writer serializes through
## the lock**. A tap, a Siri phrase and a background job take the same path. `rev` is what
## makes a stale write detectable; `rename(2)` is what makes a torn read impossible.
##
## Native only — it is the *host*, not the core. The IR core stays platform-agnostic and this
## module is what lets a native process act on it.

when defined(js):
  {.error: "host/store.nim is native-only; the IR core is the platform-agnostic part".}

import std/[json, os, posix]

type
  StoreFileError* = object of CatchableError

  Snapshot* = object
    ## The whole of an app's live situation. `screen` rides along with `state` because
    ## navigation is something an external caller can legitimately move ("open my grocery
    ## list") — an intent whose only action is `navigate` would otherwise be a no-op across
    ## a process boundary, which is a hollow capability, not a capability.
    rev*: int
    screen*: string
    state*: JsonNode

proc raiseStore(msg: string) {.noreturn.} =
  raise newException(StoreFileError, msg)

# --- layout ----------------------------------------------------------------

proc storeHome*(): string =
  ## `IR_RUNTIME_HOME` overrides — which is what lets the whole store be tested in a temp dir.
  result = getEnv("IR_RUNTIME_HOME")
  if result.len > 0: return
  when defined(macosx):
    result = getHomeDir() / "Library" / "Application Support" / "IRRuntime"
  else:
    let xdg = getEnv("XDG_DATA_HOME")
    result = (if xdg.len > 0: xdg else: getHomeDir() / ".local" / "share") / "ir-runtime"

proc appDir*(appId: string): string = storeHome() / appId
proc irPath*(appId: string): string = appDir(appId) / "app.ir.json"
proc statePath*(appId: string): string = appDir(appId) / "store.json"
proc lockPath*(appId: string): string = appDir(appId) / "store.lock"

# --- the lock --------------------------------------------------------------

template withLock*(appId: string, body: untyped) =
  ## The single serialization point. POSIX `lockf` is advisory but process-wide and released
  ## on close, which is exactly the scope we want: held across read-modify-write, never longer.
  createDir(appDir(appId))
  let lockFile = open(lockPath(appId), fmAppend)
  if lockf(lockFile.getFileHandle(), F_LOCK, 0) != 0:
    lockFile.close()
    raiseStore("could not lock " & lockPath(appId))
  try:
    body
  finally:
    discard lockf(lockFile.getFileHandle(), F_ULOCK, 0)
    lockFile.close()

# --- read / write ----------------------------------------------------------

proc readSnapshot*(appId: string): Snapshot =
  ## A store that does not parse is an **error**, never a silent re-initialisation: quietly
  ## resetting a user's data to recover from a bad read is the one failure mode worse than
  ## the bad read. (Same discipline M6 applied to a torn version file.)
  let p = statePath(appId)
  if not fileExists(p):
    raiseStore("no store at " & p & " (initialise the app first)")
  var j: JsonNode
  try:
    j = parseJson(readFile(p))
  except CatchableError as e:
    raiseStore(p & ": not readable JSON (" & e.msg & ") — refusing to guess")
  if j.kind != JObject or not j.hasKey("rev") or j["rev"].kind != JInt or
     not j.hasKey("state") or j["state"].kind != JObject:
    raiseStore(p & ": expected {\"rev\": int, \"screen\": string, \"state\": object}")
  Snapshot(
    rev: j["rev"].getInt,
    screen: (if j.hasKey("screen") and j["screen"].kind == JString: j["screen"].getStr else: ""),
    state: j["state"])

proc writeSnapshot*(appId: string, snap: Snapshot) =
  ## Atomic by `rename(2)`: a concurrent reader sees the whole old file or the whole new one.
  ## `fsync` before the rename so a crash cannot publish a name pointing at unwritten bytes.
  createDir(appDir(appId))
  let tmp = statePath(appId) & ".tmp"
  let f = open(tmp, fmWrite)
  try:
    f.write(pretty(%*{"rev": snap.rev, "screen": snap.screen, "state": snap.state}))
    f.flushFile()
    discard fsync(f.getFileHandle())
  finally:
    f.close()
  moveFile(tmp, statePath(appId))

proc snapshotJson*(snap: Snapshot): string =
  ## The wire form handed to the renderer (`__applyState`).
  $(%*{"rev": snap.rev, "screen": snap.screen, "state": snap.state})

# --- the writers -----------------------------------------------------------

proc initApp*(appId, irJson: string, initialState: JsonNode, entry: string) =
  ## Install this app's capability surface and give it a store if it has none. `app.ir.json`
  ## is rewritten on every mount, so **the installed intents are a function of the head
  ## version**: morph the app and its capabilities morph with it. An existing store is left
  ## alone — that is the whole point of persistence.
  createDir(appDir(appId))
  writeFile(irPath(appId), irJson)
  withLock(appId):
    if not fileExists(statePath(appId)):
      writeSnapshot(appId, Snapshot(rev: 0, screen: entry, state: initialState))

proc mutate*(appId: string, fn: proc(snap: var Snapshot) {.closure.}): Snapshot {.discardable.} =
  ## Locked read-modify-write. `fn` sees the **freshest** state, so a replayable writer (an
  ## intent) can always be applied and never loses a race. If `fn` raises, nothing is written:
  ## a refused call leaves no trace, exactly as `runIntent` promises in-process.
  withLock(appId):
    var snap = readSnapshot(appId)
    fn(snap)
    inc snap.rev
    writeSnapshot(appId, snap)
    result = snap

proc casWrite*(appId: string, baseRev: int, screen: string,
               state: JsonNode): tuple[ok: bool, snap: Snapshot] =
  ## Compare-and-swap for the writer that *cannot* be replayed: the renderer. A tap's action
  ## list ran against `$item`/`$index` scope the file knows nothing about, so the renderer can
  ## only offer its resulting state — "write this, if the file is still where I read it."
  ## On conflict the write is rejected and the caller re-renders from the returned authority.
  ## Lost updates are impossible in either direction; the writer that can be replayed wins.
  withLock(appId):
    let cur = readSnapshot(appId)
    if cur.rev != baseRev:
      return (false, cur)
    let snap = Snapshot(rev: baseRev + 1, screen: screen, state: state)
    writeSnapshot(appId, snap)
    return (true, snap)

proc forceWrite*(appId, screen: string, state: JsonNode): Snapshot =
  ## The mount path. After a `new`, a `morph` or a checkout, the renderer is the authority for
  ## exactly one instant: the **mount semantics** (§M5.b/§M6.c) already decided what state this
  ## version starts from — reset, or overlapping keys carried forward — and the file follows.
  ## Duplicating that decision in the host would be a second place for it to be wrong.
  ##
  ## `rev` still only ever increases, so a watcher notices a mount exactly as it notices a tap.
  withLock(appId):
    let rev = (if fileExists(statePath(appId)): readSnapshot(appId).rev else: 0)
    let snap = Snapshot(rev: rev + 1, screen: screen, state: state)
    writeSnapshot(appId, snap)
    return snap

proc readRev*(statePathAbs: string): int =
  ## The watcher's poll. Takes a plain path (not an appId) so it can run on a worker thread
  ## without touching the environment or any global — `gcsafe` by construction, like M6's
  ## transports. Returns -1 when the store is absent or mid-rename.
  try:
    let j = parseJson(readFile(statePathAbs))
    if j.kind == JObject and j.hasKey("rev") and j["rev"].kind == JInt:
      return j["rev"].getInt
    -1
  except CatchableError:
    -1
