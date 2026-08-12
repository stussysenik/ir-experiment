## diffIR (§M11 structural diff). Pure over JsonNode — runs on C and JS alike. The law is the
## round-trip: `applyPatch(a, diffIR(a,b))` structurally equals `b`. Proven on id-keyed arrays
## (add / remove / reorder / content change), position-keyed arrays (length changes), nested
## object field changes, and the identity diff (a == b yields an empty patch).

import std/[unittest, json, strutils, tables]
import ir/diff

const mealShamer = staticRead("../fixtures/meal-shamer.ir.json")
proc base(): JsonNode = parseJson(mealShamer)

# Helpers to mutate JsonNode IRs by path for building `b` from `a`.
proc setStr(doc: JsonNode; path: string; v: string) =
  var cur = doc
  let parts = path.split(".")
  for i in 0 ..< parts.len - 1:
    let p = parts[i]
    cur = (if cur.kind == JArray: cur.elems[parseInt(p)] else: cur[p])
  let last = parts[^1]
  if cur.kind == JArray: cur.elems[parseInt(last)] = %*(v)
  else: cur[last] = %*(v)

proc rmKey(doc: JsonNode; path: string; key: string) =
  var cur = doc
  for p in path.split("."):
    if p.len > 0:
      cur = (if cur.kind == JArray: cur.elems[parseInt(p)] else: cur[p])
  cur.fields.del(key)

suite "diffIR — identity":
  test "a == b yields an empty patch":
    let b = base()
    let p = diffIR(b, b)
    check p.len == 0

  test "a patch against itself applies to a byte-identical tree":
    let b = base()
    let r = applyPatch(b, diffIR(b, b))
    check $r == $b

suite "diffIR — nested object field changes":
  test "a scalar update round-trips":
    let b = base()
    let d = copy(b)
    d["state"]["today"] = %*9            # JInt, matching the original field's type
    let p = diffIR(b, d)
    check p.len > 0
    let r = applyPatch(b, p)
    check jsonEqual(r, d)
    check r["state"]["today"].getInt == 9

  test "a field added and a field removed on the same object both round-trip":
    let b = base()
    let d = copy(b)
    d["state"]["newField"] = %*("hello")
    rmKey(d, "", "meta")
    let p = diffIR(b, d)
    let r = applyPatch(b, p)
    check jsonEqual(r, d)
    check r["state"]["newField"].getStr == "hello"
    check not r.fields.hasKey("meta")

suite "diffIR — id-keyed array (state.meals keyed by `id`)":
  test "adding a new element round-trips":
    let b = base()
    let d = copy(b)
    d["state"]["meals"].elems.add(%*{"id": "m7", "dayIndex": 7, "dayLabel": "Mon+",
      "name": "Extra", "cooked": false, "note": "", "ingredients": []})
    let p = diffIR(b, d)
    let r = applyPatch(b, p)
    check jsonEqual(r, d)
    check r["state"]["meals"].elems.len == d["state"]["meals"].elems.len
    check r["state"]["meals"].elems[^1]["id"].getStr == "m7"

  test "removing an element round-trips":
    let b = base()
    let d = copy(b)
    d["state"]["meals"].elems.delete(0)
    let p = diffIR(b, d)
    let r = applyPatch(b, p)
    check jsonEqual(r, d)
    check r["state"]["meals"].elems[0]["id"].getStr == "m1"

  test "reordering elements round-trips":
    let b = base()
    let d = copy(b)
    # swap first two meals
    let tmp = copy(d["state"]["meals"].elems[0])
    d["state"]["meals"].elems[0] = copy(d["state"]["meals"].elems[1])
    d["state"]["meals"].elems[1] = tmp
    let p = diffIR(b, d)
    let r = applyPatch(b, p)
    check jsonEqual(r, d)
    check r["state"]["meals"].elems[0]["id"].getStr == "m1"
    check r["state"]["meals"].elems[1]["id"].getStr == "m0"

  test "changing an element's content (matched by id) round-trips":
    let b = base()
    let d = copy(b)
    # change m0's name in place — index stays, only content differs
    for e in d["state"]["meals"].elems:
      if e["id"].getStr == "m0":
        e["name"] = %*("Renamed")
    let p = diffIR(b, d)
    let r = applyPatch(b, p)
    check jsonEqual(r, d)

suite "diffIR — position-keyed array":
  test "a plain int array: extend, shrink, and rewrite all round-trip":
    let a = %*({"xs": [1, 2, 3]})
    let b = %*({"xs": [1, 9, 3, 4]})
    let p = diffIR(a, b)
    let r = applyPatch(a, p)
    check jsonEqual(r, b)

  test "a plain int array: shrink from the tail":
    let a = %*({"xs": [1, 2, 3, 4]})
    let b = %*({"xs": [1, 2]})
    let r = applyPatch(a, diffIR(a, b))
    check jsonEqual(r, b)

suite "diffIR — reverse round-trips back to source":
  test "apply then reverse(diffIR(a,b)) restores a":
    let b = base()
    let d = copy(b)
    setStr(d, "state.today", "9")
    d["state"]["meals"].elems.add(%*{"id": "m7", "dayLabel": "Z", "name": "Z"})
    let fwd = diffIR(b, d)
    let back = reverse(fwd)
    let restored = applyPatch(d, back)
    check jsonEqual(restored, b)
