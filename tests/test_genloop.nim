## Offline proof of the generation loop's MECHANISM (§M4, extended §M6.b): candidate
## validation, pathed-error capture, acceptance of a corrected document, the event stream
## the UI is built on, and the repair *strategy* each transport applies. Only the literal
## HTTP call is excluded (it needs a key); every decision runs through the same code the
## live providers run through — `runGenLoop` itself, driven by a fake `AttemptFn`.

import std/[unittest, json, strutils, sequtils]
import gen/core
import gen/client
import gen/cerebras
import ir/parse
import ir/diff

const mealShamer = staticRead("../fixtures/meal-shamer.ir.json")
const badDoc = staticRead("../fixtures/invalid/unknown-node-type.ir.json")

proc ok(doc: string): AttemptResult = (parseJson(doc), "")
proc transportFail(msg: string): AttemptResult = (nil.JsonNode, msg)

type Run = tuple[outcome: GenOutcome, repairs: seq[string]]
  ## `repairs`: the repair error handed to each attempt — i.e. exactly what a transport would
  ## have been told. Captured in a local, never a global: `AttemptFn` is `gcsafe` because the
  ## shell runs this loop on a worker thread, and the compiler holds the tests to that too.

proc runLoop(attempts: seq[AttemptResult], events: EventFn = nil,
             baseIR: JsonNode = nil): Run =
  ## Drive the real loop over pre-canned attempt results. When `baseIR != nil`, each candidate
  ## is interpreted as a patch (the loop's patch path); otherwise it is a whole doc, as today.
  var repairs: seq[string]
  var i = 0
  proc attempt(repairErr: string): AttemptResult =
    repairs.add repairErr
    result = attempts[min(i, attempts.high)]
    inc i
  let outcome = runGenLoop("a test prompt", "", "fake", "fake-model", attempt, events, baseIR)
  (outcome, repairs)

proc recorder(evs: ref seq[JsonNode]): EventFn =
  proc(ev: JsonNode) = evs[].add ev

proc names(evs: seq[JsonNode]): seq[string] = evs.mapIt(it["ev"].getStr)

suite "generation loop — validation & repair mechanism":
  test "accepts a valid document on the first attempt":
    let (o, repairs) = runLoop(@[ok(mealShamer)])
    check o.valid
    check o.attempts == 1
    check repairs == @[""] ## nothing to repair on the first call

  test "rejects an invalid document with a pathed error":
    let (valid, err) = validateCandidate(parseJson(badDoc))
    check not valid
    check err.startsWith("at $")
    check "carousel" in err

  test "repairs: invalid first, valid on the second attempt":
    let (o, repairs) = runLoop(@[ok(badDoc), ok(mealShamer)])
    check o.valid
    check o.attempts == 2
    check o.errorPaths.len == 1
    check "carousel" in o.errorPaths[0]
    check "carousel" in repairs[1] ## the pathed error reached the repair turn

  test "gives up after all attempts fail":
    let (o, _) = runLoop(@[ok(badDoc), ok(badDoc)])
    check not o.valid
    check o.attempts == 2

  test "a transport failure is reported as an attempt error, not a crash":
    let (o, _) = runLoop(@[transportFail("connection reset"), ok(mealShamer)])
    check o.valid
    check o.errorPaths[0] == "transport: connection reset"

  test "tool input_schema is well-formed and strips JSON Schema meta":
    let s = toolSchema()
    check s.hasKey("properties")
    check not s.hasKey("$schema")
    check s["properties"].hasKey("screens")

suite "generation event stream (§M6.b)":
  test "accept-on-first emits start → result → accepted":
    let evs = new(seq[JsonNode])
    let (o, _) = runLoop(@[ok(mealShamer)], recorder(evs))
    check o.valid
    check evs[].names == @["attemptStart", "attemptResult", "accepted"]
    check evs[][0]["attempt"].getInt == 1
    check evs[][0]["model"].getStr == "fake-model"
    check evs[][1]["valid"].getBool
    check evs[][1]["ms"].getInt >= 0
    check evs[][2]["attempts"].getInt == 1

  test "repair-then-accept emits both attempts, the first carrying its error":
    let evs = new(seq[JsonNode])
    discard runLoop(@[ok(badDoc), ok(mealShamer)], recorder(evs))
    check evs[].names == @["attemptStart", "attemptResult",
                           "attemptStart", "attemptResult", "accepted"]
    check not evs[][1]["valid"].getBool
    check "carousel" in evs[][1]["error"].getStr
    check evs[][3]["valid"].getBool
    check evs[][4]["attempts"].getInt == 2

  test "double failure terminates with `failed` carrying every error":
    let evs = new(seq[JsonNode])
    discard runLoop(@[ok(badDoc), ok(badDoc)], recorder(evs))
    check evs[].names[^1] == "failed"
    check evs[][^1]["errors"].len == 2
    check "accepted" notin evs[].names

  test "a nil sink is silent, not fatal":
    check runLoop(@[ok(mealShamer)], nil).outcome.valid

suite "repair strategy — truncation is unfinished, not wrong (§M6.b)":
  const truncated = """{"irVersion":"0.1","meta":{"name":"Big","id":"big"},"state":{"items":["""

  test "first attempt appends no repair turn":
    check repairTurns("", truncated).len == 0

  test "a validation error replays the model's own JSON with the pathed error":
    let turns = repairTurns("at $.screens[0]: unknown node type 'carousel'", "{\"a\":1}")
    check turns.len == 2
    check turns[0]["role"].getStr == "assistant"
    check turns[0]["content"].getStr == "{\"a\":1}" ## replay: the body is wrong, so show it
    check turns[1]["role"].getStr == "user"
    check "carousel" in turns[1]["content"].getStr

  test "truncation asks for a compact re-emit and never replays the cut-off body":
    ## The observed failure this fixes: replaying a body that overran max_tokens re-teaches
    ## the model to emit the same oversized document, so both attempts die on `} expected`.
    let turns = repairTurns("transport: " & truncErr, truncated)
    check turns.len == 1
    check turns[0]["role"].getStr == "user"
    check "cut off" in turns[0]["content"].getStr
    check "compactly" in turns[0]["content"].getStr
    for t in turns:
      check truncated notin t["content"].getStr
      check t["role"].getStr != "assistant"

  test "the loop's transport: prefix does not hide a truncation":
    check isTruncation("transport: " & truncErr)
    check not isTruncation("at $.screens[0]: expected object, got JString")

suite "generation loop — patch mode (baseIR)":
  ## The patch path: when baseIR is supplied, each candidate is a patch JSON and the loop
  ## validates the *applied* result (§4). No network — C backend only, like the rest of this
  ## suite. The patch candidate is a JSON array of {"kind","path","value","oldValue"} objects.
  let baseIR = parseJson(mealShamer)

  proc patchOk(patch: IRPatch): AttemptResult =
    ## Wrap an IRPatch as the candidate the loop decodes with `parsePatch`. The `%` operator
    ## serializes the PatchOp enum by its name (pkAdd, pkUpdate, …), which parsePatch reads back.
    (%patch, "")

  test "a valid patch off baseIR accepts on attempt 1 and stores the applied IR":
    ## Rename the app via a real structural diff — the target is baseIR with meta.name changed,
    ## so diffIR produces a genuine minimal patch (a rename, nothing deleted). The loop must
    ## accept it first try and hand back the post-patch document (the applied IR), not the raw
    ## patch. `parse` is imported from ir/parse so the applied IR can be round-tripped.
    let target = baseIR.copy
    target["meta"]["name"] = % "Patched Shamer"
    let patch = diffIR(baseIR, target)
    check patch.len > 0
    let (o, repairs) = runLoop(@[patchOk(patch)], baseIR = baseIR)
    check o.valid
    check o.attempts == 1
    check repairs == @[""]
    check o.ir["meta"]["name"].getStr == "Patched Shamer" ## applied IR, not the raw patch
    discard parseIR(o.ir) ## the stored IR is itself a valid document

  test "a patch that produces a dangling $bind is rejected — the loop validates applied result":
    ## The raw patch is well-formed (so parsePatch succeeds), but applying it produces a
    ## document whose $bind root is not a state key — an IR the runtime could not mount. The
    ## loop must reject it (proving it validates the applied doc, not the raw patch).
    ## screens.0.root.children.0 is the title text node; its `value` is a Bindable, so a $bind
    ## there IS parseable as a value — the error surfaces later, at path validation (dangling
    ## read root), which is exactly the applied-result gate the patch path must enforce.
    let badPatch = @[PatchOp(kind: pkUpdate, path: "screens.0.root.children.0.value",
                              value: %*{"$bind": "nonexistentKey"}, oldValue: % "Mamma's Meal Shamer")]
    let (o, _) = runLoop(@[patchOk(badPatch)], baseIR = baseIR)
    check not o.valid
    check o.attempts == 2 ## both attempts exhausted (the single candidate is reused, same result)
    check o.errorPaths.len == 2
    check "dangling path root 'nonexistentKey'" in o.errorPaths[0]

  test "baseIR == nil is the unchanged whole-doc path":
    ## With no baseIR, a candidate is validated as a whole document exactly as before — the
    ## new parameter changes nothing about the existing behavior.
    let (o, _) = runLoop(@[ok(mealShamer)]) ## no baseIR
    check o.valid
    check o.attempts == 1
    check o.ir["meta"]["name"].getStr == "Mamma's Meal Shamer"
