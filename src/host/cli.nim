## `irstore` — the shared store from a shell (§3.8).
##
## The same code path `ir_dispatch` takes, with a `main`. It exists for two reasons: it is how
## the cross-process proof runs on a host with no Swift toolchain, and it is the honest CLI of
## a medium whose apps have no source file — you can install an app's capability surface,
## invoke a capability, and read the resulting state, without opening a window.
##
##   irstore init <ir.json>                 install the app; seed its store if it has none
##   irstore dispatch <appId> <id> [json]   invoke a capability; "" on success, else the error
##   irstore get <appId>                    print {rev, screen, state}

when defined(js):
  {.error: "host/cli.nim is native-only".}

import std/[json, os]
import ../ir/parse
import ./store
import ./dispatch

proc usage() {.noreturn.} =
  quit("""usage:
  irstore init <ir.json>
  irstore dispatch <appId> <intentId> [argsJson]
  irstore get <appId>""", 2)

proc main() =
  if paramCount() < 1: usage()
  case paramStr(1)

  of "init":
    if paramCount() != 2: usage()
    let raw = readFile(paramStr(2))
    let ir = parseIRString(raw)
    initApp(ir.metaId, raw, ir.state, ir.entry)
    echo ir.metaId, "\t", appDir(ir.metaId)

  of "dispatch":
    if paramCount() notin 3 .. 4: usage()
    let args = if paramCount() == 4 and paramStr(4).len > 0: parseJson(paramStr(4))
               else: newJObject()
    try:
      let snap = dispatchIntent(paramStr(2), paramStr(3), args)
      echo "rev ", snap.rev, "\tscreen ", snap.screen
    except IntentError, StoreFileError:
      # A refused call is a failure of *this invocation*, not of the app: it wrote nothing.
      quit(getCurrentExceptionMsg(), 1)

  of "get":
    if paramCount() != 2: usage()
    echo snapshotJson(readSnapshot(paramStr(2))).parseJson.pretty

  else: usage()

main()
