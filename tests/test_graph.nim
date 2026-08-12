## The edit graph's laws (§M6.c). Runs on the C and JS backends — the graph is pure, and
## the guarantees the shell relies on (monotonic ids, acyclicity, a torn file never
## corrupting the forest) must hold identically wherever it is compiled.

import std/[unittest, json, strutils, sequtils]
import gen/graph
import ir/diff

proc ir(name: string): JsonNode = %*{"irVersion": "0.1", "meta": {"name": name}}

proc add(g: Graph, parent: string, mode: EditMode, prompt = "p"): string =
  g.addVersion(parent, mode, prompt, "cerebras", "gpt-oss-120b", "2026-07-12T04:12:00",
               ir(prompt))

suite "edit graph — versions and typed edits":
  test "a new session's first edit is a root, and head follows it":
    let g = newGraph()
    let v1 = g.add("", emNew, "a habit tracker")
    check v1 == "v1"
    check g.head == "v1"
    check g[v1].parent == ""
    check g[v1].mode == emNew
    check g[v1].prompt == "a habit tracker"

  test "a morph is a child edge; ids stay monotonic":
    let g = newGraph()
    let v1 = g.add("", emNew)
    let v2 = g.add(v1, emMorph)
    check v2 == "v2"
    check g[v2].parent == v1
    check g.head == v2
    check g.versions.mapIt(it.id) == @["v1", "v2"]

  test "the mode's arity is enforced: new has no parent, morph must have one":
    let g = newGraph()
    let v1 = g.add("", emNew)
    expect GraphError: discard g.add(v1, emNew)   ## a root cannot have a parent
    expect GraphError: discard g.add("", emMorph) ## a morph must reshape something
    expect GraphError: discard g.add("v9", emMorph)

  test "checkout moves head; an unknown id is refused":
    let g = newGraph()
    let v1 = g.add("", emNew)
    discard g.add(v1, emMorph)
    g.checkout(v1)
    check g.head == v1
    check g.headVersion.id == v1
    expect GraphError: g.checkout("v42")

  test "editing from a non-leaf head branches — no branch operation needed":
    let g = newGraph()
    let v1 = g.add("", emNew)
    let v2 = g.add(v1, emMorph)
    g.checkout(v1)
    let v3 = g.add(v1, emMorph) ## second child of v1
    check g.children(v1) == @[v2, v3]
    check g.children(v2).len == 0
    check g.head == v3
    check g[v2].parent == g[v3].parent ## siblings: the branch point is shared, not copied

  test "a second root starts a second tree — the history is a forest":
    let g = newGraph()
    discard g.add("", emNew)
    let v2 = g.add("", emNew)
    check g[v2].parent == ""
    check g.depth(v2) == 0

  test "depth is distance from the root":
    let g = newGraph()
    let v1 = g.add("", emNew)
    let v2 = g.add(v1, emMorph)
    let v3 = g.add(v2, emMorph)
    check [g.depth(v1), g.depth(v2), g.depth(v3)] == [0, 1, 2]

suite "edit graph — persistence round-trip":
  test "a version survives JSON in both directions":
    let g = newGraph()
    let v1 = g.add("", emNew, "a reading list")
    let v2 = g.add(v1, emMorph, "add notes")
    for id in [v1, v2]:
      let back = versionFromJson(g[id].toJson)
      check back.id == g[id].id
      check back.parent == g[id].parent
      check back.mode == g[id].mode
      check back.prompt == g[id].prompt
      check back.ir == g[id].ir
    check g[v1].toJson["parent"].kind == JNull ## a root's parent is null, not ""

  test "a shuffled history directory rebuilds the exact forest":
    let g = newGraph()
    let v1 = g.add("", emNew)
    let v2 = g.add(v1, emMorph)
    g.checkout(v1)
    let v3 = g.add(v1, emMorph)
    let v4 = g.add(v3, emMorph)
    let files = @[g[v3].toJson, g[v1].toJson, g[v4].toJson, g[v2].toJson] ## readdir order
    let r = fromNodes(files)
    check r.versions.mapIt(it.id) == @[v1, v2, v3, v4] ## replayed by ordinal, not file order
    check r.children(v1) == @[v2, v3]
    check r[v4].parent == v3
    check r.depth(v4) == 2

  test "a torn or unreadable file is skipped, never guessed at":
    let g = newGraph()
    let v1 = g.add("", emNew)
    let good = g[v1].toJson
    let corrupt = @[
      newJNull(),                                       ## not an object
      %*{"id": "nope", "mode": "new", "ir": {}},        ## not a version id
      %*{"id": "v7", "mode": "sculpt", "ir": {}},       ## mode outside the vocabulary
      %*{"id": "v8", "mode": "new"},                    ## truncated before the IR landed
      %*{"id": "v9", "parent": "v6", "mode": "morph", "ir": {"irVersion": "0.1"}}] ## orphan
    let r = fromNodes(corrupt & @[good])
    check r.versions.mapIt(it.id) == @[v1]
    check r.head == v1

  test "a cycle cannot survive reconstruction":
    ## Nothing in the API can build one, but a hand-edited history must not be able to
    ## smuggle one in: a parent's ordinal must precede its child's.
    let cyclic = @[
      %*{"id": "v1", "parent": "v2", "mode": "morph", "ir": {"irVersion": "0.1"}},
      %*{"id": "v2", "parent": "v1", "mode": "morph", "ir": {"irVersion": "0.1"}}]
    check fromNodes(cyclic).len == 0

suite "edit graph — patch edits":
  test "a patch version off head stores the post-patch IR":
    let g = newGraph()
    let v1 = g.add("", emNew, "a habit tracker")
    let base = g[v1].ir
    let target = %*{"irVersion": "0.1", "meta": {"name": "renamed"}, "extra": true}
    let patch = diffIR(base, target)
    let post = applyPatch(base, patch)
    let v2 = g.addVersion(v1, emPatch, "rename + extend", "cerebras", "gpt-oss-120b",
                          "2026-07-12T04:12:00", post)
    check v2 == "v2"
    check g[v2].parent == v1
    check g[v2].mode == emPatch
    check g[v2].ir == post              ## the graph stores whatever IR it is given
    check g.head == v2

  test "patch and morph produce byte-identical graph shape (mode is the only difference)":
    proc build(mode: EditMode): Graph =
      result = newGraph()
      let r = result.add("", emNew, "root")
      let target = %*{"irVersion": "0.1", "meta": {"name": "renamed"}, "extra": true}
      let post = applyPatch(result[r].ir, diffIR(result[r].ir, target))
      discard result.addVersion(r, mode, "inst", "cerebras", "gpt-oss-120b",
                                "2026-07-12T04:12:00", post)
    proc stripMode(t: JsonNode): JsonNode =
      ## Copy the timeline with the per-node `mode` field removed — the graph must not
      ## special-case the mode anywhere else, so the two timelines then match exactly.
      result = copy(t)
      for n in result["nodes"].elems:
        if n.kind == JObject: delete(n, "mode")
    let gm = build(emMorph)
    let gp = build(emPatch)
    check gm.depth(gm.head) == gp.depth(gp.head)
    check gm.versions.len == gp.versions.len
    check stripMode(gm.timelineJson()) == stripMode(gp.timelineJson())

  test "a patch with no parent raises GraphError":
    let g = newGraph()
    expect GraphError: discard g.add("", emPatch)
    expect GraphError: discard g.add("v9", emPatch)

suite "edit graph — timeline projection":
  test "the timeline carries structure and prompts, but not the IR blobs":
    let g = newGraph()
    let v1 = g.add("", emNew, "a chore wheel")
    let v2 = g.add(v1, emMorph, "make it brutalist")
    let t = g.timelineJson()
    check t["head"].getStr == v2
    check t["nodes"].len == 2
    check t["nodes"][0]["depth"].getInt == 0
    check t["nodes"][1]["depth"].getInt == 1
    check t["nodes"][1]["prompt"].getStr == "make it brutalist"
    check t["nodes"][0]["parent"].kind == JNull
    check "ir" notin $t ## the panel never pays for what only the inspector reads
