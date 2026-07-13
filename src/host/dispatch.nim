## Executing an intent against the shared store (§3.8) — the host half of the capability
## surface. This is the code path a Siri phrase, a widget or a cron job actually reaches.
##
## It introduces **no second interpreter**. It reads the freshest state under the lock, hands
## it to the `runIntent` M7 shipped, and writes back what that returns. The action list an
## external caller triggers is executed by the same code, through the same single commit, as
## the action list a finger triggers. That sameness is the whole claim.

when defined(js):
  {.error: "host/dispatch.nim is native-only".}

import std/[json, os]
import ../ir/[types, parse, state, actions, intents]
import ./store

export IntentError, StoreFileError

proc loadApp*(appId: string): IR =
  ## The document whose intents are installed — written by the shell on every mount, so it is
  ## always the head version's.
  let p = irPath(appId)
  if not fileExists(p):
    raise newException(StoreFileError, "no app installed at " & p)
  parseIRString(readFile(p))

proc dispatchIntent*(appId, id: string, args: JsonNode): Snapshot =
  ## Replay `id` against the freshest state. Raises `IntentError` (a bad call: unknown id,
  ## missing/extra/mistyped arg) or `StoreFileError` (a bad app) *before* anything is written.
  let ir = loadApp(appId)
  mutate(appId, proc(snap: var Snapshot) =
    let st = newStore(ir)
    st.state = snap.state       # the file is the authority; the IR only supplied the shape
    recompute(st)               # derived collections reflect the freshest state, not the seed

    var screen = snap.screen
    let fx = Effects(
      navigate: proc(s: string) = screen = s,
      # No UI exists in this process — an alert raised by a headless call has no surface to
      # land on, so it is dropped rather than pretended. Returning it to the caller would mean
      # widening `IRRuntime.dispatch`'s frozen signature; it is recorded as a non-goal.
      alert: proc(m: string) = discard)

    runIntent(ir, st, id, args, fx)   # ← the same interpreter, the same single commit
    snap.state = st.state
    snap.screen = screen)
