## Core test suite (§M1). Must pass identically on the C backend (`nim c -r`) and the
## JS backend (`nim js` + node). Fixtures are embedded with `staticRead` so no runtime
## filesystem access is needed on either backend.

import std/[unittest, json, strutils, tables]
import ir/types
import ir/parse
import ir/state
import ir/actions

const mealShamer = staticRead("../fixtures/meal-shamer.ir.json")

# (name, file contents, distinctive token expected in the rejection message)
const invalidFixtures = [
  ("unknown-field", staticRead("../fixtures/invalid/unknown-field.ir.json"), "wobble"),
  ("unknown-node-type", staticRead("../fixtures/invalid/unknown-node-type.ir.json"), "carousel"),
  ("unknown-op", staticRead("../fixtures/invalid/unknown-op.ir.json"), "contains"),
  ("unknown-action", staticRead("../fixtures/invalid/unknown-action.ir.json"), "explode"),
  ("dangling-navigate", staticRead("../fixtures/invalid/dangling-navigate.ir.json"), "ghost-screen"),
  ("dangling-bind", staticRead("../fixtures/invalid/dangling-bind.ir.json"), "nonexistent"),
  ("dangling-source", staticRead("../fixtures/invalid/dangling-source.ir.json"), "phantoms"),
  ("write-to-derived", staticRead("../fixtures/invalid/write-to-derived.ir.json"), "derived"),
  ("bad-irversion", staticRead("../fixtures/invalid/bad-irversion.ir.json"), "9.9"),
  ("dangling-entry", staticRead("../fixtures/invalid/dangling-entry.ir.json"), "missing-screen"),
  ("derived-from-nonarray", staticRead("../fixtures/invalid/derived-from-nonarray.ir.json"), "array"),
  ("input-bind-derived", staticRead("../fixtures/invalid/input-bind-derived.ir.json"), "derived"),
]

const expectedGroceries = """
[
 {"key":"Dry Goods","items":[{"name":"Arborio rice","aisle":"Dry Goods"},{"name":"Tonnarelli","aisle":"Dry Goods"},{"name":"Black pepper","aisle":"Dry Goods"}]},
 {"key":"Produce","items":[{"name":"Porcini mushrooms","aisle":"Produce"},{"name":"Zucchini","aisle":"Produce"},{"name":"Carrots","aisle":"Produce"},{"name":"Lemon","aisle":"Produce"}]},
 {"key":"Dairy","items":[{"name":"Parmesan","aisle":"Dairy"},{"name":"Eggs","aisle":"Dairy"},{"name":"Pecorino","aisle":"Dairy"},{"name":"Pecorino Romano","aisle":"Dairy"}]},
 {"key":"Butcher","items":[{"name":"Veal shanks","aisle":"Butcher"},{"name":"Branzino","aisle":"Butcher"}]},
 {"key":"Beverages","items":[{"name":"White wine","aisle":"Beverages"}]}
]
"""

proc noEffects(): Effects =
  Effects(navigate: proc(s: string) = discard, alert: proc(m: string) = discard)

suite "parse — valid reference fixture":
  test "round-trips and exposes structure":
    let ir = parseIRString(mealShamer)
    check ir.irVersion == "0.1"
    check ir.metaId == "meal-shamer"
    check ir.screens.len == 3
    check ir.entry == "week"
    check ir.screenById("detail") == 1
    check "groceries" in ir.derived
    # re-parse of a re-emitted subset stays stable (theme voice preserved)
    check ir.theme.voice["cooked"] == "Bravo! Nonna is proud."

suite "parse — invalid fixtures rejected with pathed errors":
  for (name, content, token) in invalidFixtures:
    test name:
      var raised = false
      try:
        discard parseIRString(content)
      except IrError as e:
        raised = true
        check e.msg.startsWith("at $") # message carries the offending JSON path
        check token in e.msg
      check raised

suite "derived — grocery list":
  test "matches expected grouped JSON":
    let ir = parseIRString(mealShamer)
    let store = newStore(ir)
    check store.derived["groceries"] == parseJson(expectedGroceries)

  test "updates after cooking a meal (m0 drops out)":
    let ir = parseIRString(mealShamer)
    let store = newStore(ir)
    store.setPath("meals[0].cooked", nil, %true)
    store.commit()
    # Find the "Dry Goods" group (its position shifts once m0 drops out).
    var names: seq[string]
    for group in store.getPath("groceries"):
      if group["key"].getStr == "Dry Goods":
        for it in group["items"]: names.add it["name"].getStr
    # Arborio rice belonged to m0; it is gone now, Tonnarelli/Black pepper remain.
    check names == @["Tonnarelli", "Black pepper"]

suite "paths — dynamic index & scope":
  test "meals[$selectedMeal] resolves via state":
    let ir = parseIRString(mealShamer)
    let store = newStore(ir)
    store.setPath("selectedMeal", nil, %2)
    check store.getPath("meals[selectedMeal].name").getStr == "Frittata di Verdure"

  test "$item read and writable $item write over a state source":
    let ir = parseIRString(mealShamer)
    let store = newStore(ir)
    let scope = Scope(hasItem: true, item: store.state["meals"][1],
                      itemPath: "meals[1]", index: 1)
    check store.getPath("$item.name", scope).getStr == "Tomato Bucatini"
    check store.getPath("$index", scope).getInt == 1
    store.setPath("$item.cooked", scope, %false)
    check store.state["meals"][1]["cooked"].getBool == false

suite "actions — mutation & effects":
  test "cook flow toggles cooked and commits":
    let ir = parseIRString(mealShamer)
    let store = newStore(ir)
    store.setPath("selectedMeal", nil, %0)
    let acts = @[Action(kind: akToggle, togglePath: "meals[selectedMeal].cooked")]
    runActions(store, nil, acts, noEffects())
    check store.state["meals"][0]["cooked"].getBool == true

  test "navigate & alert fire injected effects":
    let ir = parseIRString(mealShamer)
    let store = newStore(ir)
    var gotScreen = ""
    var gotMsg = ""
    let fx = Effects(
      navigate: proc(s: string) = gotScreen = s,
      alert: proc(m: string) = gotMsg = m)
    let acts = @[
      Action(kind: akNavigate, screen: "detail"),
      Action(kind: akAlert, message: copyBindable("cooked"))]
    runActions(store, nil, acts, fx)
    check gotScreen == "detail"
    check gotMsg == "Bravo! Nonna is proud."

  test "append then removeAt on a state array":
    let ir = parseIRString(mealShamer)
    let store = newStore(ir)
    let before = store.getPath("meals[0].ingredients").len
    store.appendPath("meals[0].ingredients", nil, %*{"name": "Saffron", "aisle": "Spices"})
    check store.getPath("meals[0].ingredients").len == before + 1
    store.removeAtPath("meals[0].ingredients", nil, before)
    check store.getPath("meals[0].ingredients").len == before

suite "state — derived writes rejected at runtime":
  test "writing a derived path raises":
    let ir = parseIRString(mealShamer)
    let store = newStore(ir)
    expect StateError:
      store.setPath("groceries[0].items", nil, %*[])

suite "state — M5 state-preserving morph":
  test "overlapping keys carried, old-only dropped, new-only kept from new IR":
    let newIr = parseIRString(mealShamer)          # the app we are morphing INTO
    var prev = parseJson(mealShamer)["state"]      # the running store's state
    prev["meals"][0]["cooked"] = %true             # the user had cooked m0
    prev["ghostOnly"] = %"gone"                    # a key only the OLD app had
    prev.delete("today")                           # make `today` exist only in the NEW IR
    carryForwardState(newIr, prev)
    check newIr.state["meals"][0]["cooked"].getBool == true # overlap carried forward
    check not newIr.state.hasKey("ghostOnly")               # old-only dropped
    check newIr.state.hasKey("today")                       # new-only initialized from new IR

suite "conditions — shame logic":
  test "past + uncooked is a missed meal; future is not":
    let ir = parseIRString(mealShamer)
    let store = newStore(ir)
    let past = Scope(hasItem: true, item: store.state["meals"][0], itemPath: "meals[0]", index: 0)
    let future = Scope(hasItem: true, item: store.state["meals"][6], itemPath: "meals[6]", index: 6)
    let isPast = Condition(path: "$item.dayIndex", op: opLt, value: bindBindable("today"))
    let uncooked = Condition(path: "$item.cooked", op: opFalsy, value: litBindable(newJNull()))
    check evalCondition(store, past, isPast) == true
    check evalCondition(store, past, uncooked) == true
    check evalCondition(store, future, isPast) == false
