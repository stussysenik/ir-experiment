## Mutable state store, path read/write, derived-collection engine, subscriptions (§3.1, §3.2).
##
## Pure and platform-agnostic. The store holds `state` as a JsonNode and recomputes
## every `derived` collection from scratch on each commit (v0: no incremental engine).
## Derived values are readable by path but never writable.

import std/[json, tables, strutils]
import ./types
import ./paths

type
  Scope* = ref object
    ## Lexical scope for a binding. Inside a `list` template: `item` is the current element
    ## (`$item`); `itemPath` is that element's concrete, writable store path ("" when the list
    ## iterates a derived/computed source, making the item read-only); `index` is `$index`.
    ## Inside an intent's `run` (§3.7): `params` holds the call's arguments (`$params.x`),
    ## already type-checked against the intent's declared contract. Both are read-only
    ## scope roots resolved by the one path machinery — no second binding primitive.
    hasItem*: bool
    item*: JsonNode
    itemPath*: string
    index*: int
    params*: JsonNode ## nil outside an intent

  Store* = ref object
    state*: JsonNode
    derivedDefs*: OrderedTable[string, Derived]
    derived*: JsonNode ## cache: object name -> JArray
    voice*: Table[string, string]
    subs: seq[proc() {.closure.}]

  StateError* = object of CatchableError

proc raiseState(msg: string) {.noreturn.} =
  raise newException(StateError, msg)

# --- truthiness & comparison ----------------------------------------------

proc isTruthy*(n: JsonNode): bool =
  if n == nil: return false
  case n.kind
  of JNull: false
  of JBool: n.getBool
  of JInt: n.getInt != 0
  of JFloat: n.getFloat != 0.0
  of JString: n.getStr.len > 0
  of JArray: n.len > 0
  of JObject: n.len > 0

proc asDisplayString*(n: JsonNode): string =
  if n == nil: return ""
  case n.kind
  of JNull: ""
  of JString: n.getStr
  of JBool: (if n.getBool: "true" else: "false")
  of JInt: $n.getInt
  of JFloat: $n.getFloat
  else: $n

proc numeric(n: JsonNode): float =
  case n.kind
  of JInt: n.getInt.float
  of JFloat: n.getFloat
  else: raiseState("value is not numeric: " & $n)

proc compareOp*(a: JsonNode, op: Op, b: JsonNode): bool =
  ## Apply a comparison op. truthy/falsy ignore `b`.
  case op
  of opTruthy: isTruthy(a)
  of opFalsy: not isTruthy(a)
  of opEq: a == b
  of opNeq: a != b
  of opGt, opLt:
    if a.kind in {JInt, JFloat} and b.kind in {JInt, JFloat}:
      if op == opGt: numeric(a) > numeric(b) else: numeric(a) < numeric(b)
    elif a.kind == JString and b.kind == JString:
      if op == opGt: a.getStr > b.getStr else: a.getStr < b.getStr
    else:
      raiseState("cannot compare with " & $op & ": " & $a & " vs " & $b)

# --- deep copy -------------------------------------------------------------

proc clone(n: JsonNode): JsonNode = parseJson($n)

# --- read resolution -------------------------------------------------------

proc getPath*(store: Store, p: ParsedPath, scope: Scope): JsonNode

proc resolveIndexExpr(store: Store, expr: string, scope: Scope): int =
  let v = getPath(store, parsePath(expr), scope)
  if v.kind != JInt:
    raiseState("index expression '" & expr & "' did not resolve to an integer")
  v.getInt

proc walkSegs(store: Store, base: JsonNode, segs: seq[PathSeg], scope: Scope): JsonNode =
  var cur = base
  for seg in segs:
    if cur == nil:
      raiseState("path walked into a missing value")
    case seg.kind
    of psField:
      if cur.kind != JObject or not cur.hasKey(seg.name):
        raiseState("no field '" & seg.name & "' on " & $cur.kind)
      cur = cur[seg.name]
    of psIndexLit:
      if cur.kind != JArray or seg.idx < 0 or seg.idx >= cur.len:
        raiseState("index " & $seg.idx & " out of range on " & $cur.kind)
      cur = cur[seg.idx]
    of psIndexDyn:
      let idx = resolveIndexExpr(store, seg.expr, scope)
      if cur.kind != JArray or idx < 0 or idx >= cur.len:
        raiseState("dynamic index " & $idx & " out of range on " & $cur.kind)
      cur = cur[idx]
  cur

proc getPath*(store: Store, p: ParsedPath, scope: Scope): JsonNode =
  if p.root == "$index":
    if scope == nil or not scope.hasItem:
      raiseState("$index used outside a list scope")
    if p.segs.len != 0:
      raiseState("$index takes no further path")
    return %scope.index
  var base: JsonNode
  if p.root == "$params":
    if scope == nil or scope.params == nil:
      raiseState("$params used outside an intent")
    base = scope.params
  elif p.root == "$item":
    if scope == nil or not scope.hasItem:
      raiseState("$item used outside a list scope")
    base = scope.item
  elif store.state.hasKey(p.root):
    base = store.state[p.root]
  elif store.derived != nil and store.derived.hasKey(p.root):
    base = store.derived[p.root]
  else:
    raiseState("unknown path root '" & p.root & "'")
  walkSegs(store, base, p.segs, scope)

proc getPath*(store: Store, path: string, scope: Scope = nil): JsonNode =
  getPath(store, parsePath(path), scope)

# --- write resolution (concrete state path) --------------------------------

type
  CSegKind = enum csField, csIndex
  CSeg = object
    case kind: CSegKind
    of csField: name: string
    of csIndex: idx: int

proc concreteSegs(store: Store, segs: seq[PathSeg], scope: Scope): seq[CSeg] =
  for seg in segs:
    case seg.kind
    of psField: result.add CSeg(kind: csField, name: seg.name)
    of psIndexLit: result.add CSeg(kind: csIndex, idx: seg.idx)
    of psIndexDyn: result.add CSeg(kind: csIndex, idx: resolveIndexExpr(store, seg.expr, scope))

proc writeTarget(store: Store, path: string, scope: Scope): seq[CSeg] =
  ## Resolve a write path to a concrete sequence of segments rooted in `state`.
  ## Raises if the path targets a derived (read-only) collection or `$index`.
  let p = parsePath(path)
  if p.root == "$index":
    raiseState("cannot write to $index")
  if p.root == "$params":
    raiseState("cannot write to $params (intent arguments are read-only)")
  if p.root == "$item":
    if scope == nil or not scope.hasItem:
      raiseState("$item used outside a list scope")
    if scope.itemPath.len == 0:
      raiseState("cannot write through $item over a non-writable (derived) source")
    let itemP = parsePath(scope.itemPath)
    result.add CSeg(kind: csField, name: itemP.root)
    result.add concreteSegs(store, itemP.segs, nil)
    result.add concreteSegs(store, p.segs, scope)
    return
  if store.derivedDefs.hasKey(p.root):
    raiseState("cannot write to derived path '" & path & "'")
  if not store.state.hasKey(p.root):
    raiseState("unknown state root '" & p.root & "' in write path '" & path & "'")
  result.add CSeg(kind: csField, name: p.root)
  result.add concreteSegs(store, p.segs, scope)

proc containerFor(store: Store, segs: seq[CSeg]): JsonNode =
  ## Navigate to the parent container of the final segment.
  var cur = store.state
  for i in 0 ..< segs.len - 1:
    let seg = segs[i]
    case seg.kind
    of csField:
      if cur.kind != JObject or not cur.hasKey(seg.name):
        raiseState("no field '" & seg.name & "' while navigating to write target")
      cur = cur[seg.name]
    of csIndex:
      if cur.kind != JArray or seg.idx < 0 or seg.idx >= cur.len:
        raiseState("index " & $seg.idx & " out of range while navigating to write target")
      cur = cur[seg.idx]
  cur

proc assignLast(container: JsonNode, last: CSeg, val: JsonNode) =
  case last.kind
  of csField:
    if container.kind != JObject:
      raiseState("cannot set field on non-object")
    container[last.name] = val
  of csIndex:
    if container.kind != JArray or last.idx < 0 or last.idx >= container.len:
      raiseState("index " & $last.idx & " out of range on write")
    container.elems[last.idx] = val

proc readLast(container: JsonNode, last: CSeg): JsonNode =
  case last.kind
  of csField:
    if container.kind != JObject or not container.hasKey(last.name):
      raiseState("no field '" & last.name & "' to read")
    container[last.name]
  of csIndex:
    if container.kind != JArray or last.idx < 0 or last.idx >= container.len:
      raiseState("index out of range to read")
    container[last.idx]

# --- mutations (do not commit; caller commits once) ------------------------

proc setPath*(store: Store, path: string, scope: Scope, val: JsonNode) =
  let segs = writeTarget(store, path, scope)
  if segs.len == 0: raiseState("empty write target")
  assignLast(containerFor(store, segs), segs[^1], val)

proc togglePath*(store: Store, path: string, scope: Scope) =
  let segs = writeTarget(store, path, scope)
  let container = containerFor(store, segs)
  let cur = readLast(container, segs[^1])
  assignLast(container, segs[^1], %(not isTruthy(cur)))

proc appendPath*(store: Store, path: string, scope: Scope, val: JsonNode) =
  let segs = writeTarget(store, path, scope)
  let container = containerFor(store, segs)
  let target = readLast(container, segs[^1])
  if target.kind != JArray:
    raiseState("append target is not an array: '" & path & "'")
  target.add val

proc concretePathString*(store: Store, path: string, scope: Scope): string =
  ## The concrete, writable state path for `path` (dynamic indices/`$item` resolved to
  ## literals), or "" if it is not writable (targets a derived or non-state root). Used
  ## by the renderer to give list items a writable base path.
  var segs: seq[CSeg]
  try:
    segs = writeTarget(store, path, scope)
  except StateError, PathParseError:
    return ""
  for i, s in segs:
    case s.kind
    of csField:
      if i == 0: result = s.name else: result.add "." & s.name
    of csIndex:
      result.add "[" & $s.idx & "]"

proc removeAtPath*(store: Store, path: string, scope: Scope, index: int) =
  let segs = writeTarget(store, path, scope)
  let container = containerFor(store, segs)
  let target = readLast(container, segs[^1])
  if target.kind != JArray:
    raiseState("removeAt target is not an array: '" & path & "'")
  if index < 0 or index >= target.len:
    raiseState("removeAt index " & $index & " out of range")
  target.elems.delete(index)

# --- derived engine --------------------------------------------------------

proc relGet(el: JsonNode, dottedPath: string): JsonNode =
  ## Element-relative getter for where/groupBy/flatMap fields (simple dot access).
  var cur = el
  for part in dottedPath.split('.'):
    if cur == nil or cur.kind != JObject or not cur.hasKey(part):
      return newJNull()
    cur = cur[part]
  cur

proc resolveWhereValue(store: Store, b: Bindable): JsonNode =
  case b.kind
  of bkLiteral: b.lit
  of bkBind: getPath(store, b.path, nil)
  of bkCopy:
    if store.voice.hasKey(b.key): %store.voice[b.key] else: %b.key

proc computeDerived(store: Store, d: Derived): JsonNode =
  let src = getPath(store, d.fromPath, nil)
  if src.kind != JArray:
    raiseState("derived 'from' path '" & d.fromPath & "' is not an array")
  var kept: seq[JsonNode] = @[]
  for el in src:
    if d.hasWhere:
      let lhs = relGet(el, d.where.path)
      let rhs = resolveWhereValue(store, d.where.value)
      if not compareOp(lhs, d.where.op, rhs): continue
    kept.add el
  if d.flatMap.len > 0:
    var flat: seq[JsonNode] = @[]
    for el in kept:
      let arr = relGet(el, d.flatMap)
      if arr.kind == JArray:
        for x in arr: flat.add x
    kept = flat
  if d.groupBy.len > 0:
    var groups = initOrderedTable[string, JsonNode]()
    var keyNodes = initOrderedTable[string, JsonNode]()
    for el in kept:
      let k = relGet(el, d.groupBy)
      let ks = asDisplayString(k)
      if not groups.hasKey(ks):
        groups[ks] = newJArray()
        keyNodes[ks] = k
      groups[ks].add el
    result = newJArray()
    for ks, items in groups:
      let obj = newJObject()
      obj["key"] = keyNodes[ks]
      obj["items"] = items
      result.add obj
  else:
    result = newJArray()
    for el in kept: result.add el

proc recompute*(store: Store) =
  store.derived = newJObject()
  for name, d in store.derivedDefs:
    store.derived[name] = computeDerived(store, d)

# --- subscriptions & commit ------------------------------------------------

proc subscribe*(store: Store, cb: proc() {.closure.}) =
  store.subs.add cb

proc commit*(store: Store) =
  ## Recompute derived collections and notify subscribers. Call once after a batch
  ## of mutations (e.g. an action sequence).
  recompute(store)
  for cb in store.subs: cb()

proc newStore*(ir: IR): Store =
  result = Store(
    state: clone(ir.state),
    derivedDefs: ir.derived,
    voice: ir.theme.voice,
    subs: @[])
  recompute(result)

proc carryForwardState*(ir: IR, prev: JsonNode) =
  ## §M5.b state-preserving morph. Overwrite each top-level `state` key of the new IR with
  ## the previous store's value where BOTH have the key; new-only keys keep their init;
  ## old-only keys are dropped (they simply aren't in the new IR). Derived collections
  ## are never carried — `newStore` recomputes them from the merged state.
  if prev == nil or prev.kind != JObject: return
  var keys: seq[string]
  for k in ir.state.keys: keys.add k
  for k in keys:
    if prev.hasKey(k): ir.state[k] = prev[k]
