## Session persistence on a real disk (§M6.c): a session survives a restart, and a crash
## mid-write costs at most the version being written. Native only — this is the storage layer.

import std/[unittest, json, os, sequtils, strutils]
import gen/history

const dir = "build/test-history"

proc freshDir() =
  removeDir(dir)
  createDir(dir)

proc seed(g: Graph, parent: string, mode: EditMode, prompt: string): string =
  result = g.addVersion(parent, mode, prompt, "cerebras", "gpt-oss-120b",
                        "2026-07-12T04:12:00", %*{"irVersion": "0.1", "meta": {"name": prompt}})
  saveVersion(dir, g[result])

suite "history — a session survives a restart":
  setup:
    freshDir()

  test "versions and head are reloaded exactly":
    let g = newGraph()
    let v1 = g.seed("", emNew, "a habit tracker")
    let v2 = g.seed(v1, emMorph, "make it brutalist")
    check readFile(headPath(dir)).strip() == v2

    let r = loadGraph(dir) ## a restart
    check r.versions.mapIt(it.id) == @[v1, v2]
    check r.head == v2
    check r[v2].parent == v1
    check r[v2].prompt == "make it brutalist"
    check r.headVersion.ir["meta"]["name"].getStr == "make it brutalist"

  test "a branch reloads as a branch":
    let g = newGraph()
    let v1 = g.seed("", emNew, "root")
    let v2 = g.seed(v1, emMorph, "left")
    g.checkout(v1)
    let v3 = g.seed(v1, emMorph, "right")
    writeHead(dir, v3)

    let r = loadGraph(dir)
    check r.children(v1) == @[v2, v3]
    check r.head == v3

  test "an empty or absent history is an empty session, not an error":
    check loadGraph(dir).len == 0
    check loadGraph(dir / "never-created").len == 0

suite "history — a crash costs at most the version being written":
  setup:
    freshDir()

  test "a torn version file is skipped; the rest of the session loads":
    let g = newGraph()
    let v1 = g.seed("", emNew, "kept")
    let v2 = g.seed(v1, emMorph, "kept too")
    ## v3: the process died partway through writing it (append-only ⇒ only the newest file
    ## can ever be torn), and HEAD still names v2 because HEAD is written after the version.
    writeFile(versionPath(dir, "v3"), """{"id":"v3","parent":"v2","mode":"morph","ir":{"irVer""")

    let r = loadGraph(dir)
    check r.versions.mapIt(it.id) == @[v1, v2]
    check r.head == v2

  test "a HEAD naming a version that never landed falls back to one that did":
    let g = newGraph()
    let v1 = g.seed("", emNew, "kept")
    writeHead(dir, "v2") ## crashed between the HEAD write and the version write
    let r = loadGraph(dir)
    check r.head == v1
