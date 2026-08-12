## The brownfield primitive (§M11 diff/patch). Runs on the C and JS backends alike —
## `ir/diff` is pure over `JsonNode`, so which backend compiled it must not change a result.
## The three laws: applyPatch returns a new tree and never mutates base; reverse is a true
## inverse (apply then reverse round-trips to the source); validatePatch applies the same
## strict parser the runtime uses, so a patch that corrupts the IR is rejected.

import std/[unittest, json]
import ir/diff

const mealShamer = staticRead("../fixtures/meal-shamer.ir.json")

proc base(): JsonNode = parseJson(mealShamer)

suite "diff/patch — apply":
  test "applyPatch returns a new tree and never mutates the base":
    let b = base()
    let orig = $b
    let p = @[PatchOp(kind: pkUpdate, path: "meta.name",
      value: %*("Renamed"), oldValue: b["meta"]["name"])]
    let r = applyPatch(b, p)
    check $b == orig                      # base untouched (deep copy, not aliased)
    check r["meta"]["name"].getStr == "Renamed"

  test "pkUpdate rewrites a scalar; pkAdd inserts; pkRemove deletes":
    let b = base()
    let meals = b["state"]["meals"]
    let n0 = meals.elems.len
    let p = @[
      PatchOp(kind: pkUpdate, path: "state.today", value: %*9, oldValue: b["state"]["today"]),
      PatchOp(kind: pkAddToArray, path: "state.meals",
        value: %*{"id": "m7", "dayIndex": 7, "dayLabel": "Mon+", "name": "Extra", "cooked": false, "note": "",
          "ingredients": []}),
      PatchOp(kind: pkRemove, path: "state.meals.0", value: b["state"]["meals"][0]),
    ]
    let r = applyPatch(b, p)
    check r["state"]["today"].getInt == 9
    check r["state"]["meals"].elems.len == n0      # +1 add, -1 remove
    check r["state"]["meals"].elems[0]["id"].getStr == "m1"  # old m0 gone
    check r["state"]["meals"].elems[^1]["id"].getStr == "m7"  # appended

  test "pkAddToArray appends; pkRemoveFromArray drops the matching element":
    let b = base()
    let p = @[
      PatchOp(kind: pkAddToArray, path: "state.meals",
        value: %*{"id": "mx", "dayLabel": "X", "name": "X"}),
    ]
    let r = applyPatch(b, p)
    check r["state"]["meals"].elems[^1]["id"].getStr == "mx"
    let p2 = @[PatchOp(kind: pkRemoveFromArray, path: "state.meals",
      value: %*{"id": "mx", "dayLabel": "X", "name": "X"})]
    let r2 = applyPatch(r, p2)
    check r2["state"]["meals"].elems.len == b["state"]["meals"].elems.len
    check r2["state"]["meals"].elems[^1]["id"].getStr == "m6"

  test "a bad path fails closed (PatchError), it does not corrupt the doc":
    let b = base()
    expect PatchError: discard applyPatch(b, @[PatchOp(kind: pkRemove, path: "state.nope")])
    expect PatchError: discard applyPatch(b, @[PatchOp(kind: pkUpdate, path: "state.meals.99",
      value: %*("x"), oldValue: %*("y"))])

suite "diff/patch — validate":
  test "a well-formed patch passes the apply-then-parse gate":
    let b = base()
    let p = @[PatchOp(kind: pkUpdate, path: "meta.name",
      value: %*("Still Valid"), oldValue: b["meta"]["name"])]
    let (ok, err) = validatePatch(b, p)
    check ok

  test "a patch that corrupts a navigate target is rejected by the parser gate":
    # repoint openGroceryList's navigate at a screen that does not exist; validateActions
    # checks `a.screen in ctx.screenIds`, so the apply-then-parse gate catches it.
    let b = base()
    let p = @[PatchOp(kind: pkUpdate, path: "intents.openGroceryList.run.0.screen",
      value: %*("ghostScreen"), oldValue: b["intents"]["openGroceryList"]["run"][0]["screen"])]
    let (ok, err) = validatePatch(b, p)
    check not ok
    check err.len > 0

suite "diff/patch — reverse round-trip":
  test "apply then reverse(patch) restores the exact source tree":
    let b = base()
    let p = @[
      PatchOp(kind: pkUpdate, path: "meta.name", value: %*("Changed"), oldValue: b["meta"]["name"]),
      PatchOp(kind: pkUpdate, path: "state.today", value: %*("7"), oldValue: b["state"]["today"]),
      PatchOp(kind: pkAddToArray, path: "state.meals", value: %*{"id": "m7", "dayLabel": "Z", "name": "Z"}),
      PatchOp(kind: pkRemove, path: "state.meals.0", value: b["state"]["meals"][0]),
      PatchOp(kind: pkAddToArray, path: "state.meals.0.ingredients",
        value: %*{"name": "Salt", "aisle": "Pantry"}),
    ]
    let applied = applyPatch(b, p)
    let restored = applyPatch(applied, reverse(p))
    check jsonEqual(restored, b)           # full round-trip, order-insensitive equality
    check $restored == $b                  # and byte-identical (no key-order drift)
