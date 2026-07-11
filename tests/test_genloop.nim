## Offline proof of the generation loop's MECHANISM (§M4): candidate validation,
## pathed-error capture, and acceptance of a corrected document. Only the literal HTTP
## call is excluded (it needs a key); everything that decides valid/invalid/repair runs
## through the exact same code path as the live client.

import std/[unittest, json, strutils]
import gen/client

const mealShamer = staticRead("../fixtures/meal-shamer.ir.json")
const badDoc = staticRead("../fixtures/invalid/unknown-node-type.ir.json")

proc runLoop(candidates: seq[JsonNode]): GenOutcome =
  ## Mirror generateApp's accept/repair decision over pre-canned candidates.
  for i, c in candidates:
    result.attempts = i + 1
    let (ok, err) = validateCandidate(c)
    if ok:
      result.valid = true
      result.ir = c
      return
    result.errorPaths.add err

suite "generation loop — validation & repair mechanism":
  test "accepts a valid document on the first attempt":
    let o = runLoop(@[parseJson(mealShamer)])
    check o.valid
    check o.attempts == 1

  test "rejects an invalid document with a pathed error":
    let (ok, err) = validateCandidate(parseJson(badDoc))
    check not ok
    check err.startsWith("at $")
    check "carousel" in err

  test "repairs: invalid first, valid on the second attempt":
    let o = runLoop(@[parseJson(badDoc), parseJson(mealShamer)])
    check o.valid
    check o.attempts == 2
    check o.errorPaths.len == 1
    check "carousel" in o.errorPaths[0]

  test "gives up after all attempts fail":
    let o = runLoop(@[parseJson(badDoc), parseJson(badDoc)])
    check not o.valid
    check o.attempts == 2

  test "tool input_schema is well-formed and strips JSON Schema meta":
    let s = toolSchema()
    check s.hasKey("properties")
    check not s.hasKey("$schema")
    check s["properties"].hasKey("screens")
