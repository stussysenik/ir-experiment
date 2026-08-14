## Surface core tests (layout solver + focus + commands). Pure Nim — must pass on BOTH
## the C backend (`nim c -r`) and the JS backend (`nim js` + node).

import std/[unittest, tables]
import surface/layout
import surface/surface

suite "layout.solve":
  let screen = rect(0, 0, 1000, 800)

  test "leaf fills the whole screen":
    let r = solve(leaf("a"), screen)
    check r["a"] == screen

  test "vertical split divides height by ratio":
    let tree = vsplit(0.25, leaf("nav"), leaf("doc"))
    let r = solve(tree, screen)
    check r["nav"].h == 200
    check r["doc"].y == 200
    check r["doc"].h == 600
    check r["nav"].w == 1000

  test "horizontal split divides width by ratio":
    let tree = hsplit(0.3, leaf("a"), leaf("b"))
    let r = solve(tree, screen)
    check r["a"].w == 300
    check r["b"].x == 300
    check r["b"].w == 700

  test "nested split computes golden rects":
    # mirrors the default desktop: nav | (doc / commandbar-as-float)
    let tree = hsplit(0.25, leaf("nav"),
                  vsplit(0.85, leaf("doc"), leaf("placeholder")))
    let r = solve(tree, screen)
    check r["nav"] == rect(0, 0, 250, 800)
    check r["doc"] == rect(250, 0, 750, 680)
    check r["placeholder"] == rect(250, 680, 750, 120)

  test "ratio is clamped to [0.05, 0.95]":
    let r1 = solve(hsplit(0.0, leaf("a"), leaf("b")), screen)
    check r1["a"].w >= 40   # ~5% of 1000
    let r2 = solve(hsplit(1.0, leaf("a"), leaf("b")), screen)
    check r2["b"].w >= 40

  test "solveFloats overlays a bottom-anchored float":
    let tree = floatBottom("bar", height = 40)
    let r = solveFloats(tree, screen)
    check r["bar"] == rect(0, 760, 1000, 40)

  test "surfaceIds collects every leaf + float id":
    let tree = hsplit(0.5, leaf("a"), floatBottom("bar", 40))
    let ids = surfaceIds(tree)
    check ids.len == 2
    check "a" in ids
    check "bar" in ids

suite "surface focus model":
  var d: Desktop
  setup:
    d = newDesktop(hsplit(0.5, leaf("nav"), leaf("doc")))

  test "newDesktop seeds focus empty":
    check d.focused == ""

  test "pushFocus then focused returns head":
    d.pushFocus("nav")
    check d.focused == "nav"
    d.pushFocus("doc")
    check d.focused == "doc"

  test "popFocus returns to previous":
    d.pushFocus("nav")
    d.pushFocus("doc")
    discard d.popFocus
    check d.focused == "nav"

  test "setFocus replaces without stacking":
    d.pushFocus("nav")
    d.pushFocus("doc")
    d.setFocus("nav")
    check d.focused == "nav"
    check d.focusStack.len == 2   # did not push a third

  test "focusInDirection picks horizontal neighbor":
    # nav at x[0..500], doc at x[500..1000]; screen 1000x800
    d.updateRects(solve(hsplit(0.5, leaf("nav"), leaf("doc")), rect(0,0,1000,800)))
    d.setFocus("nav")
    let n = d.focusInDirection(horizontal)
    check n == "doc"

  test "focusInDirection picks vertical neighbor":
    d = newDesktop(vsplit(0.5, leaf("a"), leaf("b")))
    d.updateRects(solve(d.layout, rect(0,0,1000,800)))
    d.setFocus("a")
    check d.focusInDirection(vertical) == "b"

suite "command registry":
  var d: Desktop
  setup:
    d = newDesktop(leaf("a"))
    var ran = false
    d.register(Command(id: "edit", help: "Edit document", chords: @["e", "F2"],
                        run: proc() = ran = true))
    d.register(Command(id: "open", help: "Open item", chords: @["\r"]))

  test "global chord dispatches":
    check d.dispatch("e")
    check ran

  test "unknown chord does not dispatch":
    check not d.dispatch("z")

  test "per-surface keymap consulted when no global chord":
    d.registerFocusKey("a", "x", "edit")
    d.setFocus("a")
    var ran2 = false
    d.commands["edit"].run = proc() = ran2 = true
    check d.dispatch("x")
    check ran2

  test "global chord wins over per-surface":
    d.registerFocusKey("a", "e", "open")   # surface would map e->open
    d.setFocus("a")
    # global "e" -> edit still fires
    var editRan = false
    d.commands["edit"].run = proc() = editRan = true
    check d.dispatch("e")
    check editRan

  test "palette lists all commands, filtered":
    let all = d.palette()
    check all.len == 2
    let ed = d.palette("edit")
    check ed.len == 1
    check ed[0].id == "edit"
