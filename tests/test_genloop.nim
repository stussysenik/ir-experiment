## Offline proof of the generation loop's MECHANISM (§M4, extended §M6.b): candidate
## validation, pathed-error capture, acceptance of a corrected document, the event stream
## the UI is built on, and the repair *strategy* each transport applies. Only the literal
## HTTP call is excluded (it needs a key); every decision runs through the same code the
## live providers run through — `runGenLoop` itself, driven by a fake `AttemptFn`.

import std/[unittest, json, strutils, sequtils]
import gen/core
import gen/client
import gen/cerebras

const mealShamer = staticRead("../fixtures/meal-shamer.ir.json")
const badDoc = staticRead("../fixtures/invalid/unknown-node-type.ir.json")

proc ok(doc: string): AttemptResult = (parseJson(doc), "")
proc transportFail(msg: string): AttemptResult = (nil.JsonNode, msg)

type Run = tuple[outcome: GenOutcome, repairs: seq[string]]
  ## `repairs`: the repair error handed to each attempt — i.e. exactly what a transport would
  ## have been told. Captured in a local, never a global: `AttemptFn` is `gcsafe` because the
  ## shell runs this loop on a worker thread, and the compiler holds the tests to that too.

proc runLoop(attempts: seq[AttemptResult], events: EventFn = nil): Run =
  ## Drive the real loop over pre-canned attempt results.
  var repairs: seq[string]
  var i = 0
  proc attempt(repairErr: string): AttemptResult =
    repairs.add repairErr
    result = attempts[min(i, attempts.high)]
    inc i
  let outcome = runGenLoop("a test prompt", "", "fake", "fake-model", attempt, events)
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
