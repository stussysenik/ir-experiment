## The shared persistent store (§3.8) — its laws.
##
## The interesting one is `no update is lost under real concurrency`: it does not simulate
## contention with threads, it forks **actual OS processes** that race for the lock, because
## the thing being claimed is precisely that a *different process* — Siri's, a widget's — can
## write here safely. Simulating that in-process would be testing something else and calling it
## this.
##
## Re-executes itself as the child (`--child <appId> <n>`), so the test is self-contained: no
## build order, no helper binary, nothing to keep in sync.

import std/[json, os, osproc, strutils, unittest, sequtils, algorithm]
import ../src/ir/parse
import ../src/host/store
import ../src/host/dispatch

const irText = staticRead("../fixtures/meal-shamer.ir.json")
const appId = "meal-shamer"

# --- the child half: one locked mutation, then exit ------------------------

if paramCount() >= 2 and paramStr(1) == "--child":
  let n = parseInt(paramStr(2))
  mutate(appId, proc(snap: var Snapshot) =
    if not snap.state.hasKey("hits"): snap.state["hits"] = newJArray()
    snap.state["hits"].add %n)
  quit(0)

# --- the test half ---------------------------------------------------------

proc freshHome(): string =
  result = getTempDir() / "ir-store-test-" & $getCurrentProcessId()
  removeDir(result)
  createDir(result)
  putEnv("IR_RUNTIME_HOME", result) ## children inherit it

proc seed() =
  let ir = parseIRString(irText)
  initApp(appId, irText, ir.state, ir.entry)

suite "shared store — the file is the authority":
  discard freshHome()

  test "init seeds rev 0 from the document, and installs the capability surface":
    seed()
    let snap = readSnapshot(appId)
    check snap.rev == 0
    check snap.screen == "week"
    check snap.state["meals"][2]["cooked"].getBool == false
    check fileExists(irPath(appId)) ## the intents an assistant can call are the head version's

  test "init never clobbers a store that already exists — that is what persistent means":
    discard mutate(appId, proc(snap: var Snapshot) = snap.state["today"] = %99)
    seed() ## as if the app relaunched
    let snap = readSnapshot(appId)
    check snap.state["today"].getInt == 99
    check snap.rev == 1

  test "rev is monotonic and the write is atomic":
    let before = readSnapshot(appId).rev
    let after = mutate(appId, proc(snap: var Snapshot) = snap.state["today"] = %1)
    check after.rev == before + 1
    check readSnapshot(appId).rev == after.rev
    check not fileExists(statePath(appId) & ".tmp") ## renamed, never left half-written

  test "a torn store is rejected, never silently re-initialised":
    writeFile(statePath(appId), "{\"rev\": 3, \"state\": {\"meals\"")
    expect StoreFileError:
      discard readSnapshot(appId)
    seed() ## and it stays broken until repaired — `init` does not paper over it
    expect StoreFileError:
      discard readSnapshot(appId)

suite "shared store — two writers":
  discard freshHome()
  seed()

  test "compare-and-swap accepts a write based on the current rev":
    let base = readSnapshot(appId).rev
    let (ok, snap) = casWrite(appId, base, "grocery", %*{"today": 2})
    check ok
    check snap.rev == base + 1
    check readSnapshot(appId).screen == "grocery"

  test "and rejects a stale one, handing back the authority instead":
    let stale = readSnapshot(appId).rev - 1
    let (ok, snap) = casWrite(appId, stale, "week", %*{"today": 999})
    check not ok
    check snap.rev == readSnapshot(appId).rev  ## unchanged
    check snap.state{"today"}.getInt == 2      ## the *other* writer's value survived
    check readSnapshot(appId).state{"today"}.getInt == 2

  test "forceWrite (the mount path) always lands, and still only moves rev forward":
    let before = readSnapshot(appId).rev
    let snap = forceWrite(appId, "week", %*{"today": 0})
    check snap.rev == before + 1
    check readSnapshot(appId).state{"today"}.getInt == 0

suite "shared store — real concurrency":
  discard freshHome()
  seed()

  test "no update is lost when 8 OS processes race for the lock":
    const n = 8
    let me = getAppFilename()
    var procs: seq[Process]
    for i in 1 .. n:
      procs.add startProcess(me, args = ["--child", $i], options = {poParentStreams})
    for p in procs:
      check p.waitForExit() == 0
      p.close()

    let snap = readSnapshot(appId)
    check snap.rev == n ## every writer committed exactly once: none clobbered another
    let hits = snap.state["hits"].getElems.mapIt(it.getInt)
    check hits.len == n
    check hits.sorted == toSeq(1 .. n) ## and every mutation actually survived

suite "shared store — an intent moves it, from anywhere":
  discard freshHome()
  seed()

  test "dispatch replays runIntent against the freshest state and commits once":
    let snap = dispatchIntent(appId, "markCooked", %*{"mealIndex": 2})
    check snap.rev == 1
    check snap.state["meals"][2]["cooked"].getBool == true
    check readSnapshot(appId).state["meals"][2]["cooked"].getBool == true

  test "navigate is state an external caller may move — a headless intent still lands":
    let snap = dispatchIntent(appId, "openGroceryList", newJObject())
    check snap.screen == "grocery" ## otherwise 'open my grocery list' is a no-op across a
                                   ## process boundary, which is a hollow capability

  test "a refused call raises a pathed error and writes NOTHING":
    let before = readSnapshot(appId)
    expect IntentError:
      discard dispatchIntent(appId, "markCooked", %*{"mealIndex": "two"})
    expect IntentError:
      discard dispatchIntent(appId, "ghostIntent", newJObject())
    expect IntentError:
      discard dispatchIntent(appId, "noteOnMeal", %*{"mealIndex": 1}) ## missing 'note'
    let after = readSnapshot(appId)
    check after.rev == before.rev ## no trace of any of them
    check $after.state == $before.state

  test "an intent sees a value another writer committed after the app was seeded":
    discard mutate(appId, proc(snap: var Snapshot) = snap.state["meals"][0]["cooked"] = %true)
    let snap = dispatchIntent(appId, "markCooked", %*{"mealIndex": 1})
    check snap.state["meals"][0]["cooked"].getBool == true ## not reset from the document's seed
    check snap.state["meals"][1]["cooked"].getBool == true
