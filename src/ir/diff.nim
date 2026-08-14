## The brownfield primitive: ordered patches over the IR (a `JsonNode` tree).
##
## Pure and backend-agnostic — no platform calls, so it compiles on both the C and JS
## backends and is unit-testable offline (the same portability law as the graph). A patch
## is a list of ops applied in order; later ops see the effect of earlier ones, so a single
## pass applies it. Apply is total over valid IRs — a bad patch fails closed (PatchError)
## instead of corrupting the doc; the *semantic* gate is `validatePatch` (apply, then parse).

import std/[json, strutils, tables, sequtils]
import ../ir/parse

type
  PatchOpKind* = enum
    pkAdd            ## insert a node (object: set key; array: insert at index)
    pkRemove         ## delete a node (object: drop key; array: delete at index)
    pkUpdate         ## replace the node at `path` with `value`
    pkAddToArray     ## append `value` to the array at `path`
    pkRemoveFromArray ## drop the first element of the array at `path` equal to `value`

  PatchOp* = object
    kind*: PatchOpKind
    path*: string          ## dot path, e.g. "screens.0.root.children.2"; numeric segment = array index
    value*: JsonNode       ## for add/update/addToArray/removeFromArray
    oldValue*: JsonNode    ## for update: the value at `path` before the edit — lets `reverse`
                           ## undo an update without the pre-image (it is a pure function of
                           ## the patch). Populated by `diffIR`; nil for every other kind.

  IRPatch* = seq[PatchOp]

  PatchError* = object of CatchableError

# --- path helpers ----------------------------------------------------------

proc parsePath(path: string): seq[string] =
  ## "" is the root (no segments); "a.0.b" -> @["a","0","b"].
  if path.len == 0: return @[]
  path.split('.')

proc isIndex(s: string): bool =
  if s.len == 0: return false
  for c in s:
    if c notin {'0'..'9'}: return false
  true

proc step(cur: JsonNode; seg: string): JsonNode =
  ## Walk one segment, raising PatchError (not KeyError/IndexError) so a bad path fails closed.
  case cur.kind
  of JObject:
    if seg notin cur.fields:
      raise newException(PatchError, "no object key '" & seg & "'")
    cur.fields[seg]
  of JArray:
    let i = parseInt(seg)
    if i < 0 or i >= cur.elems.len:
      raise newException(PatchError, "array index " & seg & " out of range")
    cur.elems[i]
  else:
    raise newException(PatchError, "cannot step into a scalar")

proc navigate(root: JsonNode; segs: seq[string]): JsonNode =
  result = root
  for seg in segs: result = step(result, seg)

proc navigateParent(root: JsonNode; segs: seq[string]): tuple[container: JsonNode; seg: string] =
  if segs.len == 0:
    raise newException(PatchError, "empty path has no parent")
  result.container = root
  for i in 0 ..< segs.len - 1:
    result.container = step(result.container, segs[i])
  result.seg = segs[^1]

# --- child mutation --------------------------------------------------------

proc setChild(c: JsonNode; seg: string; val: JsonNode) =
  case c.kind
  of JObject: c.fields[seg] = val
  of JArray:
    let i = parseInt(seg)
    if i < 0 or i > c.elems.len:
      raise newException(PatchError, "array write " & seg & " out of range")
    if i == c.elems.len: c.elems.add(val)
    else: c.elems[i] = val
  else: raise newException(PatchError, "cannot write a child of a scalar")

proc addChild(c: JsonNode; seg: string; val: JsonNode) =
  ## pkAdd: object sets the key; array inserts at the index (index == len appends).
  case c.kind
  of JObject: c.fields[seg] = val
  of JArray:
    let i = parseInt(seg)
    if i < 0 or i > c.elems.len:
      raise newException(PatchError, "array insert " & seg & " out of range")
    c.elems.insert(val, i)
  else: raise newException(PatchError, "cannot add a child of a scalar")

proc delChild(c: JsonNode; seg: string) =
  case c.kind
  of JObject:
    if seg notin c.fields:
      raise newException(PatchError, "no object key '" & seg & "' to remove")
    c.fields.del(seg)
  of JArray:
    let i = parseInt(seg)
    if i < 0 or i >= c.elems.len:
      raise newException(PatchError, "array delete " & seg & " out of range")
    c.elems.delete(i)
  else: raise newException(PatchError, "cannot remove a child of a scalar")

# --- structural equality (JsonNode is a ref, so `==` is identity) ---------

proc jsonEqual*(a, b: JsonNode): bool =
  if a.isNil or b.isNil: return a.isNil == b.isNil
  if a.kind != b.kind: return false
  case a.kind
  of JString: a.str == b.str
  of JInt:    a.num == b.num
  of JFloat:  a.fnum == b.fnum
  of JBool:   a.bval == b.bval
  of JNull:   true
  of JObject:
    if a.fields.len != b.fields.len: return false
    for k, v in a.fields:
      if not b.fields.hasKey(k) or not jsonEqual(v, b.fields[k]): return false
    true
  of JArray:
    if a.elems.len != b.elems.len: return false
    for i in 0 ..< a.elems.len:
      if not jsonEqual(a.elems[i], b.elems[i]): return false
    true

# --- apply -----------------------------------------------------------------

proc applyOp(root: var JsonNode; op: PatchOp) =
  case op.kind
  of pkUpdate:
    let (parent, seg) = navigateParent(root, parsePath(op.path))
    setChild(parent, seg, op.value)
  of pkAdd:
    let (parent, seg) = navigateParent(root, parsePath(op.path))
    addChild(parent, seg, op.value)
  of pkRemove:
    let (parent, seg) = navigateParent(root, parsePath(op.path))
    delChild(parent, seg)
  of pkAddToArray:
    let arr = navigate(root, parsePath(op.path))
    if arr.kind != JArray:
      raise newException(PatchError, "addToArray needs an array at '" & op.path & "'")
    arr.elems.add(op.value)
  of pkRemoveFromArray:
    let arr = navigate(root, parsePath(op.path))
    if arr.kind != JArray:
      raise newException(PatchError, "removeFromArray needs an array at '" & op.path & "'")
    var found = false
    for i in 0 ..< arr.elems.len:
      if jsonEqual(arr.elems[i], op.value):
        arr.elems.delete(i)
        found = true
        break
    if not found:
      raise newException(PatchError, "no matching element to remove at '" & op.path & "'")

proc applyPatch*(base: JsonNode; patch: IRPatch): JsonNode =
  ## Returns a NEW tree (`base` untouched — deep-copied) with the patch applied in order.
  result = copy(base)
  for op in patch: applyOp(result, op)

# --- validate --------------------------------------------------------------

proc validatePatch*(base: JsonNode; patch: IRPatch): tuple[ok: bool; err: string] =
  ## The gate: apply, then run the SAME strict parser the runtime uses. A patch is valid iff
  ## its application is a valid IR — one definition of "valid," no second validator to drift.
  try:
    let (valid, err) = validateCandidate(applyPatch(base, patch))
    result = (valid, err)
  except CatchableError as e:
    result = (false, e.msg)

proc parsePatchKind(s: string): PatchOpKind =
  ## The wire format uses short names ("update", "add", ...); Nim's enum is pkUpdate/pkAdd/...,
  ## so normalize: a leading "pk" is passed through, otherwise it's prepended. Anything else
  ## raises so `parsePatch` fails closed on a malformed kind.
  let norm =
    if s.startsWith("pk"): s
    else: "pk" & s
  try:
    return parseEnum[PatchOpKind](norm)
  except ValueError:
    raise newException(PatchError, "unknown patch kind: " & s)

proc parsePatch*(candidate: JsonNode): IRPatch =
  ## Decode the patch JSON an `attempt` produced into an IRPatch. A patch is a JSON array of
  ## {"kind","path","value","oldValue"} objects; anything malformed raises PatchError so the
  ## loop's validate step fails closed (a bad patch is rejected, never applied).
  if candidate == nil or candidate.kind != JArray:
    raise newException(PatchError, "patch candidate must be a JSON array")
  for op in candidate.elems:
    if op.kind != JObject:
      raise newException(PatchError, "patch op is not an object")
    result.add PatchOp(kind: parsePatchKind(op{"kind"}.getStr),
                       path: op{"path"}.getStr,
                       value: op{"value"},
                       oldValue: op{"oldValue"})

# --- reverse (undo) --------------------------------------------------------

proc invert(op: PatchOp): PatchOp =
  ## The single-op inverse. Order reversal is done by `reverse`, not here.
  case op.kind
  of pkAdd:
    PatchOp(kind: pkRemove, path: op.path, value: op.value)
  of pkRemove:
    PatchOp(kind: pkAdd, path: op.path, value: op.value)
  of pkUpdate:
    if op.oldValue.isNil:
      raise newException(PatchError, "cannot reverse an update without oldValue")
    PatchOp(kind: pkUpdate, path: op.path, value: op.oldValue, oldValue: op.value)
  of pkAddToArray:
    PatchOp(kind: pkRemoveFromArray, path: op.path, value: op.value)
  of pkRemoveFromArray:
    PatchOp(kind: pkAddToArray, path: op.path, value: op.value)

proc reverse*(patch: IRPatch): IRPatch =
  ## The ordered inverse: invert each op AND walk it backwards, so undoing a later mutation
  ## never invalidates the index an earlier inverse targets.
  for i in countdown(patch.len - 1, 0):
    result.add(invert(patch[i]))

# --- structural diff -------------------------------------------------------
#
# The rule the renderer reconciles on, here as a pure function: a pair of arrays is matched on
# the stable node `id` when both sides carry one, else on structural position. The array diffs
# keep a mutable `work` mirror in lockstep with the ops they emit — `applyPatch` applies those
# same ops in order, so the mirror is always `applyPatch`'s true intermediate state and every
# path they write is valid at the moment it fires. Round-trip (`applyPatch(a, diffIR(a,b)) == b`)
# is then a consequence, not an assumption — the tests make it a law.

proc child(path, seg: string): string =
  if path.len == 0: seg else: path & "." & seg

proc idKey(e: JsonNode): string =
  ## The stable key of a node, or "" when it has none. Stringifies any id shape so an int id
  ## and its stringified form still match.
  if e.kind == JObject and e.hasKey("id"):
    let id = e["id"]
    case id.kind
    of JString: id.str
    of JInt: $id.num
    else: $id
  else: ""

proc idKeyed(arr: JsonNode): bool =
  if arr.elems.len == 0: return false
  for e in arr.elems:
    if e.kind != JObject or idKey(e).len == 0: return false
  true

proc diffAt(path: string; a, b: JsonNode; acc: var IRPatch) ## fwd-declared for the array diffs

proc diffArrayKeyed(path: string; a, b: JsonNode; work: var seq[JsonNode]; acc: var IRPatch) =
  let bKeys = b.elems.map(idKey)
  # 1. drop elements that vanish (high -> low so earlier indices stay valid)
  for i in countdown(work.len - 1, 0):
    if idKey(work[i]) notin bKeys:
      acc.add(PatchOp(kind: pkRemove, path: child(path, $i), value: copy(work[i])))
      work.delete(i)
  # 2. walk the target left to right: insert the new, move the shared into place, update content
  for i in 0 ..< b.elems.len:
    let bid = idKey(b.elems[i])
    var j = -1
    for k in i ..< work.len:
      if idKey(work[k]) == bid: j = k; break
    if j < 0:  # brand new
      acc.add(PatchOp(kind: pkAdd, path: child(path, $i), value: copy(b.elems[i])))
      work.insert(b.elems[i], i)
    else:
      if j > i:  # shared but out of position: move = remove at j, add at i (a's content)
        let ac = work[j]
        acc.add(PatchOp(kind: pkRemove, path: child(path, $j), value: copy(ac)))
        work.delete(j)
        acc.add(PatchOp(kind: pkAdd, path: child(path, $i), value: copy(ac)))
        work.insert(ac, i)
      # work[i] now holds a's version of this node; reconcile its contents
      diffAt(child(path, $i), work[i], b.elems[i], acc)
      work[i] = copy(b.elems[i])

proc diffArrayPos(path: string; a, b: JsonNode; work: var seq[JsonNode]; acc: var IRPatch) =
  let common = min(work.len, b.elems.len)
  for i in 0 ..< common:
    diffAt(child(path, $i), work[i], b.elems[i], acc)
    work[i] = copy(b.elems[i])
  for i in countdown(work.len - 1, common):
    acc.add(PatchOp(kind: pkRemove, path: child(path, $i), value: copy(work[i])))
    work.delete(i)
  for i in common ..< b.elems.len:
    acc.add(PatchOp(kind: pkAdd, path: child(path, $i), value: copy(b.elems[i])))
    work.insert(b.elems[i], i)

proc diffAt(path: string; a, b: JsonNode; acc: var IRPatch) =
  if jsonEqual(a, b): return
  if a.kind != b.kind:
    acc.add(PatchOp(kind: pkUpdate, path: path, value: copy(b), oldValue: copy(a)))
    return
  case a.kind
  of JObject:
    for k, v in a.fields:
      if k notin b.fields:
        acc.add(PatchOp(kind: pkRemove, path: child(path, k), value: copy(v)))
    for k, v in b.fields:
      if k notin a.fields:
        acc.add(PatchOp(kind: pkAdd, path: child(path, k), value: copy(v)))
      else:
        diffAt(child(path, k), a.fields[k], v, acc)
  of JArray:
    var work: seq[JsonNode] = @[]
    for e in a.elems: work.add(e)
    if idKeyed(a) and idKeyed(b): diffArrayKeyed(path, a, b, work, acc)
    else: diffArrayPos(path, a, b, work, acc)
  else:
    acc.add(PatchOp(kind: pkUpdate, path: path, value: copy(b), oldValue: copy(a)))

proc diffIR*(a, b: JsonNode): IRPatch =
  ## Structural diff: the ordered patch that turns IR `a` into IR `b`. Pure. Keys a pair of
  ## arrays on the stable node `id` when both sides carry one, else on structural position —
  ## the same rule the renderer reconciles on, so a generated patch and a DOM morph never
  ## disagree. Round-trips for every valid IR pair (apply then diff back is the identity).
  diffAt("", a, b, result)
