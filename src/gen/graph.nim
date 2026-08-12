## The session as an edit graph (§M6.c). Pure: JSON in, JSON out, no I/O, no clock —
## compiles on the C and JS backends alike, so the same laws hold in tests, in the shell,
## and in the panel that draws the timeline.
##
## A session is a growing DAG of immutable **version** nodes plus a `head` pointer. Creating
## a node *is* the edit; the edge (parent → id) is typed by its `mode`. A mode is defined by
## exactly two functions living outside this module — **produce** (how the candidate IR is
## generated) and **mount** (how the live store maps into the new version) — and nothing
## here may special-case one. That is what makes the vocabulary extensible: a future `theme`
## or `patch` edit registers those two functions and appears in the graph, the storage and
## the timeline with no change to any of them.
##
## Acyclic by construction: a parent must already exist when its child is added, and on
## reconstruction a parent's ordinal must precede its child's. There is no operation that
## rewrites a node's parent, so an edge can never be turned around.

import std/[json, tables, strutils, algorithm]

type
  EditMode* = enum
    emNew = "new"      ## fresh root: reset mount, prompt only
    emMorph = "morph"  ## child of head: state-carrying remount, parent's IR as context
    emPatch = "patch"  ## child of head: apply a validated patch, morph-mount the result

  Version* = object
    id*: string        ## "v1", "v2", … monotonic across the whole session
    parent*: string    ## "" iff mode == emNew (roots — the history is a forest)
    mode*: EditMode
    prompt*: string
    provider*: string
    model*: string
    ts*: string
    ir*: JsonNode      ## the IR *as generated* — never the live mutated store

  Graph* = ref object
    nodes: OrderedTable[string, Version] ## insertion order == creation order
    head*: string

  GraphError* = object of CatchableError

proc raiseGraph(msg: string) {.noreturn.} =
  raise newException(GraphError, msg)

# --- ids -------------------------------------------------------------------

proc versionNum*(id: string): int =
  ## The ordinal in "v<N>", or -1 if `id` is not a version id. Ordering versions by ordinal
  ## (not by file order) is what lets a shuffled history directory rebuild exactly.
  if id.len < 2 or id[0] != 'v': return -1
  try: parseInt(id[1 .. ^1]) except ValueError: -1

proc nextId(g: Graph): string =
  var maxN = 0
  for id in g.nodes.keys:
    maxN = max(maxN, versionNum(id))
  "v" & $(maxN + 1)

# --- construction ----------------------------------------------------------

proc newGraph*(): Graph =
  Graph(nodes: initOrderedTable[string, Version](), head: "")

proc contains*(g: Graph, id: string): bool = g.nodes.hasKey(id)
proc len*(g: Graph): int = g.nodes.len
proc `[]`*(g: Graph, id: string): Version =
  if id notin g: raiseGraph("unknown version '" & id & "'")
  g.nodes[id]

proc versions*(g: Graph): seq[Version] =
  ## Creation order.
  for v in g.nodes.values: result.add v

proc children*(g: Graph, id: string): seq[string] =
  for v in g.nodes.values:
    if v.parent == id: result.add v.id

proc addVersion*(g: Graph, parent: string, mode: EditMode, prompt, provider, model,
                 ts: string, ir: JsonNode): string {.discardable.} =
  ## Append an accepted generation and move head onto it. A `morph` needs a parent that
  ## exists; a `new` must have none. Adding from a non-leaf head gives that node a second
  ## child — branching is not a feature here, it is what the model already permits.
  case mode
  of emNew:
    if parent.len > 0: raiseGraph("a 'new' version cannot have a parent")
  of emMorph, emPatch:
    if parent.len == 0: raiseGraph("a '" & $mode & "' version needs a parent")
    if parent notin g: raiseGraph("unknown parent version '" & parent & "'")
  result = g.nextId()
  g.nodes[result] = Version(id: result, parent: parent, mode: mode, prompt: prompt,
                            provider: provider, model: model, ts: ts, ir: ir)
  g.head = result

proc checkout*(g: Graph, id: string) =
  ## Move head. Editing from here creates a branch; the node itself is never touched.
  if id notin g: raiseGraph("cannot check out unknown version '" & id & "'")
  g.head = id

proc headVersion*(g: Graph): Version =
  if g.head.len == 0 or g.head notin g: raiseGraph("no head version")
  g.nodes[g.head]

# --- JSON round-trip -------------------------------------------------------

proc toJson*(v: Version): JsonNode =
  result = %*{"id": v.id, "mode": $v.mode, "prompt": v.prompt,
              "provider": v.provider, "model": v.model, "ts": v.ts,
              "ir": (if v.ir == nil: newJNull() else: v.ir)}
  result["parent"] = if v.parent.len > 0: %v.parent else: newJNull()

proc versionFromJson*(n: JsonNode): Version =
  ## Strict: anything malformed raises, so a half-written file is *skipped*, never guessed at.
  if n == nil or n.kind != JObject: raiseGraph("version record is not an object")
  let id = n{"id"}.getStr
  if versionNum(id) < 0: raiseGraph("bad version id '" & id & "'")
  var mode: EditMode
  try: mode = parseEnum[EditMode](n{"mode"}.getStr)
  except ValueError: raiseGraph("unknown edit mode '" & n{"mode"}.getStr & "'")
  let parent = if n{"parent"} == nil or n["parent"].kind == JNull: "" else: n["parent"].getStr
  let ir = n{"ir"}
  if ir == nil or ir.kind != JObject: raiseGraph("version '" & id & "' has no IR object")
  Version(id: id, parent: parent, mode: mode, prompt: n{"prompt"}.getStr,
          provider: n{"provider"}.getStr, model: n{"model"}.getStr,
          ts: n{"ts"}.getStr, ir: ir)

proc fromNodes*(records: seq[JsonNode]): Graph =
  ## Rebuild a session from its version files in any order. Records are replayed by ordinal,
  ## so a parent is always seen before its children; anything unreadable (a torn file) or
  ## orphaned (its parent never landed) is skipped rather than corrupting the forest.
  result = newGraph()
  var loaded: seq[Version]
  for r in records:
    try: loaded.add versionFromJson(r)
    except GraphError: discard
  loaded.sort(proc(a, b: Version): int = cmp(versionNum(a.id), versionNum(b.id)))
  for v in loaded:
    if v.id in result: continue
    if v.parent.len > 0 and v.parent notin result: continue
    if versionNum(v.parent) >= versionNum(v.id): continue ## a child may never precede its parent
    result.nodes[v.id] = v
    result.head = v.id

# --- timeline projection ---------------------------------------------------

proc depth*(g: Graph, id: string): int =
  ## Distance from the root. Terminates: every parent has a strictly smaller ordinal.
  var cur = id
  while cur.len > 0 and cur in g:
    let p = g.nodes[cur].parent
    if p.len == 0: break
    inc result
    cur = p

proc timelineJson*(g: Graph): JsonNode =
  ## What the timeline panel draws: the forest in creation order, each node with its indent
  ## depth — and deliberately *without* the IR blobs, which are large and which only the
  ## inspector (one version at a time) ever needs.
  var nodes = newJArray()
  for v in g.versions:
    nodes.add %*{"id": v.id, "parent": (if v.parent.len > 0: %v.parent else: newJNull()),
                 "mode": $v.mode, "prompt": v.prompt, "ts": v.ts,
                 "provider": v.provider, "model": v.model, "depth": g.depth(v.id)}
  %*{"head": g.head, "nodes": nodes}
