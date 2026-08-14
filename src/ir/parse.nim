## Strict JSON -> IR parser with JSON-path-qualified errors (§3.6).
##
## Enforces the same rules as schema/ir.schema.json: unknown fields, unknown node
## types, unknown ops, unknown action verbs, dangling `navigate` targets, dangling
## `$bind`/`source`/condition path roots, and writes to derived paths are all errors,
## each carrying the offending JSON path in the message.

import std/[json, tables, sets]
import ./types
import ./paths

type
  IrError* = object of CatchableError
    path*: string

proc fail(path, msg: string) {.noreturn.} =
  var e = newException(IrError, "at " & path & ": " & msg)
  e.path = path
  raise e

proc checkKeys(n: JsonNode, path: string, allowed: openArray[string]) =
  let allow = toHashSet(@allowed)
  for k in n.keys:
    if k notin allow:
      fail(path & "." & k, "unknown field '" & k & "'")

proc expectObject(n: JsonNode, path: string): JsonNode =
  if n.kind != JObject: fail(path, "expected object, got " & $n.kind)
  n

proc expectArray(n: JsonNode, path: string): JsonNode =
  if n.kind != JArray: fail(path, "expected array, got " & $n.kind)
  n

proc expectString(n: JsonNode, path: string): string =
  if n.kind != JString: fail(path, "expected string, got " & $n.kind)
  n.getStr

proc reqField(n: JsonNode, key, path: string): JsonNode =
  if not n.hasKey(key): fail(path, "missing required field '" & key & "'")
  n[key]

# --- leaf parsers ----------------------------------------------------------

proc parseOp(n: JsonNode, path: string): Op =
  let s = expectString(n, path)
  for op in Op:
    if $op == s: return op
  fail(path, "unknown op '" & s & "'")

proc parseBindable(n: JsonNode, path: string): Bindable =
  if n.kind == JObject:
    if n.hasKey("$bind"):
      checkKeys(n, path, ["$bind"])
      return bindBindable(expectString(n["$bind"], path & ".$bind"))
    elif n.hasKey("$copy"):
      checkKeys(n, path, ["$copy"])
      return copyBindable(expectString(n["$copy"], path & ".$copy"))
    else:
      fail(path, "object value must be a {$bind} or {$copy} binding")
  else:
    return litBindable(n)

proc parseCondition(n: JsonNode, path: string): Condition =
  discard expectObject(n, path)
  checkKeys(n, path, ["path", "op", "value"])
  result.path = expectString(reqField(n, "path", path), path & ".path")
  result.op = parseOp(reqField(n, "op", path), path & ".op")
  if n.hasKey("value"):
    result.value = parseBindable(n["value"], path & ".value")
  else:
    if result.op notin {opTruthy, opFalsy}:
      fail(path, "op '" & $result.op & "' requires a 'value'")
    result.value = litBindable(newJNull())

# --- actions ---------------------------------------------------------------

proc parseAction(n: JsonNode, path: string): Action =
  discard expectObject(n, path)
  let doVal = expectString(reqField(n, "do", path), path & ".do")
  var kind: ActionKind
  var matched = false
  for ak in ActionKind:
    if $ak == doVal:
      kind = ak; matched = true; break
  if not matched:
    fail(path & ".do", "unknown action '" & doVal & "'")
  case kind
  of akSet:
    checkKeys(n, path, ["do", "path", "value"])
    result = Action(kind: akSet,
      setPath: expectString(reqField(n, "path", path), path & ".path"),
      setValue: parseBindable(reqField(n, "value", path), path & ".value"))
  of akToggle:
    checkKeys(n, path, ["do", "path"])
    result = Action(kind: akToggle,
      togglePath: expectString(reqField(n, "path", path), path & ".path"))
  of akAppend:
    checkKeys(n, path, ["do", "path", "value"])
    result = Action(kind: akAppend,
      appendPath: expectString(reqField(n, "path", path), path & ".path"),
      appendValue: parseBindable(reqField(n, "value", path), path & ".value"))
  of akRemoveAt:
    checkKeys(n, path, ["do", "path", "index"])
    result = Action(kind: akRemoveAt,
      removePath: expectString(reqField(n, "path", path), path & ".path"),
      removeIndex: parseBindable(reqField(n, "index", path), path & ".index"))
  of akNavigate:
    checkKeys(n, path, ["do", "screen"])
    result = Action(kind: akNavigate,
      screen: expectString(reqField(n, "screen", path), path & ".screen"))
  of akAlert:
    checkKeys(n, path, ["do", "message"])
    result = Action(kind: akAlert,
      message: parseBindable(reqField(n, "message", path), path & ".message"))

# --- intents (§3.7) --------------------------------------------------------

proc isIdent(s: string): bool =
  ## `^[a-z][a-zA-Z0-9]*$`. Intent ids and param names are held to this at parse time so the
  ## Swift emitter can stay a pure formatter: no identifier mangling, no failure modes.
  if s.len == 0 or s[0] notin {'a' .. 'z'}: return false
  for c in s:
    if c notin {'a' .. 'z', 'A' .. 'Z', '0' .. '9'}: return false
  true

proc isSlug(s: string): bool =
  ## `^[a-z0-9-]+$` — the shape `schema/ir.schema.json` has always required of `meta.id`, and
  ## which the parser never actually checked. §M8 is what made that gap load-bearing: `meta.id`
  ## became the shared store's **directory name**, so an id of `../../../etc/passwd` was a path
  ## traversal, and it is also interpolated into a Swift string literal by the emitter. Both
  ## consumers were relying on a guarantee only the schema was making. Now the parser makes it.
  if s.len == 0: return false
  for c in s:
    if c notin {'a' .. 'z', '0' .. '9', '-'}: return false
  true

proc parseParamType(n: JsonNode, path: string): ParamType =
  let s = expectString(n, path)
  for pt in ParamType:
    if $pt == s: return pt
  fail(path, "unknown param type '" & s & "' (expected 'string', 'int' or 'bool')")

proc parseIntent(n: JsonNode, path: string): Intent =
  discard expectObject(n, path)
  checkKeys(n, path, ["title", "params", "run"])
  result.title = expectString(reqField(n, "title", path), path & ".title")
  if n.hasKey("params"):
    let params = expectObject(n["params"], path & ".params")
    for name, p in params.pairs:
      let pp = path & ".params." & name
      if not isIdent(name):
        fail(pp, "invalid param name '" & name & "' (must match ^[a-z][a-zA-Z0-9]*$)")
      discard expectObject(p, pp)
      checkKeys(p, pp, ["type"])
      result.params.add IntentParam(name: name,
        ptype: parseParamType(reqField(p, "type", pp), pp & ".type"))
  let run = expectArray(reqField(n, "run", path), path & ".run")
  for i in 0 ..< run.len:
    result.run.add parseAction(run[i], path & ".run[" & $i & "]")

# --- nodes -----------------------------------------------------------------

proc parseNode(n: JsonNode, path: string): Node {.gcsafe.}
  ## Forward-declared for the mutual recursion with `parseChildren`. The pragma is explicit
  ## because Nim cannot infer effects through a forward declaration: without it the whole
  ## parser is assumed GC-unsafe, and the shell's worker thread (§M6.a) may not validate.

proc parseChildren(n: JsonNode, path: string): seq[Node] =
  let arr = expectArray(n, path)
  for i in 0 ..< arr.len:
    result.add parseNode(arr[i], path & "[" & $i & "]")

proc parseCommon(n: JsonNode, path: string, node: Node) =
  if n.hasKey("id"):
    node.id = expectString(n["id"], path & ".id")
  if n.hasKey("styleHints"):
    let arr = expectArray(n["styleHints"], path & ".styleHints")
    for i in 0 ..< arr.len:
      node.styleHints.add expectString(arr[i], path & ".styleHints[" & $i & "]")

proc parseVariant(n: JsonNode, path: string): TextVariant =
  let s = expectString(n, path)
  for v in TextVariant:
    if $v == s and s.len > 0: return v
  fail(path, "unknown text variant '" & s & "'")

proc parseNode(n: JsonNode, path: string): Node {.gcsafe.} =
  discard expectObject(n, path)
  let typeStr = expectString(reqField(n, "type", path), path & ".type")
  var kind: NodeKind
  var matched = false
  for nk in NodeKind:
    if $nk == typeStr:
      kind = nk; matched = true; break
  if not matched:
    fail(path & ".type", "unknown node type '" & typeStr & "'")
  case kind
  of nkStack:
    checkKeys(n, path, ["type", "id", "styleHints", "direction", "gap", "align", "children"])
    result = Node(kind: nkStack)
    let dir = expectString(reqField(n, "direction", path), path & ".direction")
    result.direction =
      if dir == "vertical": dirVertical
      elif dir == "horizontal": dirHorizontal
      else: fail(path & ".direction", "unknown direction '" & dir & "'")
    if n.hasKey("gap"): result.gap = expectString(n["gap"], path & ".gap")
    if n.hasKey("align"): result.align = expectString(n["align"], path & ".align")
    result.children = parseChildren(reqField(n, "children", path), path & ".children")
  of nkGrid:
    checkKeys(n, path, ["type", "id", "styleHints", "columns", "gap", "children"])
    result = Node(kind: nkGrid)
    let cols = reqField(n, "columns", path)
    if cols.kind != JInt: fail(path & ".columns", "expected integer")
    result.columns = cols.getInt
    if n.hasKey("gap"): result.gridGap = expectString(n["gap"], path & ".gap")
    result.gridChildren = parseChildren(reqField(n, "children", path), path & ".children")
  of nkText:
    checkKeys(n, path, ["type", "id", "styleHints", "value", "variant"])
    result = Node(kind: nkText)
    result.value = parseBindable(reqField(n, "value", path), path & ".value")
    if n.hasKey("variant"): result.variant = parseVariant(n["variant"], path & ".variant")
  of nkImage:
    checkKeys(n, path, ["type", "id", "styleHints", "src", "alt"])
    result = Node(kind: nkImage)
    result.src = parseBindable(reqField(n, "src", path), path & ".src")
    result.alt = parseBindable(reqField(n, "alt", path), path & ".alt")
  of nkButton:
    checkKeys(n, path, ["type", "id", "styleHints", "label", "onTap"])
    result = Node(kind: nkButton)
    result.label = parseBindable(reqField(n, "label", path), path & ".label")
    let taps = expectArray(reqField(n, "onTap", path), path & ".onTap")
    for i in 0 ..< taps.len:
      result.onTap.add parseAction(taps[i], path & ".onTap[" & $i & "]")
  of nkInput:
    checkKeys(n, path, ["type", "id", "styleHints", "bind", "placeholder"])
    result = Node(kind: nkInput)
    result.bindPath = expectString(reqField(n, "bind", path), path & ".bind")
    if n.hasKey("placeholder"):
      result.placeholder = expectString(n["placeholder"], path & ".placeholder")
  of nkList:
    checkKeys(n, path, ["type", "id", "styleHints", "source", "item"])
    result = Node(kind: nkList)
    result.source = expectString(reqField(n, "source", path), path & ".source")
    result.item = parseNode(reqField(n, "item", path), path & ".item")
  of nkConditional:
    checkKeys(n, path, ["type", "id", "styleHints", "if", "then", "else"])
    result = Node(kind: nkConditional)
    result.cond = parseCondition(reqField(n, "if", path), path & ".if")
    result.thenNode = parseNode(reqField(n, "then", path), path & ".then")
    if n.hasKey("else"):
      result.elseNode = parseNode(n["else"], path & ".else")
  of nkSpacer:
    checkKeys(n, path, ["type", "id", "styleHints", "size"])
    result = Node(kind: nkSpacer)
    if n.hasKey("size"): result.size = expectString(n["size"], path & ".size")
  parseCommon(n, path, result)

# --- derived, theme, screens ----------------------------------------------

proc parseDerived(n: JsonNode, path: string): Derived =
  discard expectObject(n, path)
  checkKeys(n, path, ["from", "where", "flatMap", "groupBy"])
  result.fromPath = expectString(reqField(n, "from", path), path & ".from")
  if n.hasKey("where"):
    result.hasWhere = true
    result.where = parseCondition(n["where"], path & ".where")
  if n.hasKey("flatMap"): result.flatMap = expectString(n["flatMap"], path & ".flatMap")
  if n.hasKey("groupBy"): result.groupBy = expectString(n["groupBy"], path & ".groupBy")

proc parseTheme(n: JsonNode, path: string): Theme =
  discard expectObject(n, path)
  checkKeys(n, path, ["palette", "typography", "shape", "motion", "voice"])
  for key in ["palette", "typography", "shape", "motion", "voice"]:
    discard expectObject(reqField(n, key, path), path & "." & key)
  result.node = n
  result.voice = initTable[string, string]()
  for k, v in n["voice"].pairs:
    result.voice[k] = expectString(v, path & ".voice." & k)

proc parseScreen(n: JsonNode, path: string): Screen =
  discard expectObject(n, path)
  checkKeys(n, path, ["id", "root"])
  result.id = expectString(reqField(n, "id", path), path & ".id")
  result.root = parseNode(reqField(n, "root", path), path & ".root")

# --- semantic validation (roots, navigate targets, derived writes) ---------

type
  ValCtx = object
    stateKeys: HashSet[string]
    derivedNames: HashSet[string]
    screenIds: HashSet[string]
    inIntent: bool ## true while validating an intent's `run`
    paramNames: HashSet[string] ## that intent's declared params; empty outside one

proc parsedOr(pathStr, jsonPath: string): ParsedPath =
  try:
    return parsePath(pathStr)
  except PathParseError as e:
    fail(jsonPath, e.msg)

proc validateReadPath(ctx: ValCtx, pathStr, jsonPath: string, inList: bool) {.gcsafe.}
  ## Forward-declared for the mutual recursion with `validateDynIndices`, and `{.gcsafe.}` for
  ## the same reason `parseNode` is (§M6.a): Nim cannot infer effects through a forward
  ## declaration, so without the pragma the whole parser — and every caller up to
  ## `runGenLoop` — is assumed GC-unsafe, and the shell's worker thread will not compile.

proc validateDynIndices(ctx: ValCtx, p: ParsedPath, jsonPath: string, inList: bool) {.gcsafe.} =
  ## A dynamic bracket index (§3.1) is itself a binding path — `meals[$params.mealIndex]`,
  ## `list[$index]` — so it gets the same root check as any read. Validating it here is what
  ## makes an undeclared `$params.x` an error rather than a runtime surprise.
  for seg in p.segs:
    if seg.kind == psIndexDyn:
      validateReadPath(ctx, seg.expr, jsonPath, inList)

proc validateParamRef(ctx: ValCtx, p: ParsedPath, jsonPath: string) =
  if not ctx.inIntent:
    fail(jsonPath, "'$params' used outside an intent")
  if p.segs.len != 1 or p.segs[0].kind != psField:
    fail(jsonPath, "'$params' must name exactly one declared param, e.g. '$params.mealIndex'")
  if p.segs[0].name notin ctx.paramNames:
    fail(jsonPath, "undeclared intent param '$params." & p.segs[0].name & "'")

proc validateReadPath(ctx: ValCtx, pathStr, jsonPath: string, inList: bool) {.gcsafe.} =
  let p = parsedOr(pathStr, jsonPath)
  if p.root == "$params":
    validateParamRef(ctx, p, jsonPath)
    return
  if p.root == "$item" or p.root == "$index":
    if not inList:
      fail(jsonPath, "'" & p.root & "' used outside a list template")
  elif p.root notin ctx.stateKeys and p.root notin ctx.derivedNames:
    fail(jsonPath, "dangling path root '" & p.root & "' (not a state key or derived name)")
  validateDynIndices(ctx, p, jsonPath, inList)

proc validateWritePath(ctx: ValCtx, pathStr, jsonPath: string, inList: bool) =
  let p = parsedOr(pathStr, jsonPath)
  if p.root == "$index":
    fail(jsonPath, "cannot write to '$index'")
  elif p.root == "$params":
    fail(jsonPath, "cannot write to '$params' (intent arguments are read-only)")
  elif p.root == "$item":
    if not inList:
      fail(jsonPath, "'$item' used outside a list template")
  elif p.root in ctx.derivedNames:
    fail(jsonPath, "write to derived (read-only) path root '" & p.root & "'")
  elif p.root notin ctx.stateKeys:
    fail(jsonPath, "dangling write path root '" & p.root & "'")
  validateDynIndices(ctx, p, jsonPath, inList)

proc validateBindable(ctx: ValCtx, b: Bindable, jsonPath: string, inList: bool) =
  if b.kind == bkBind:
    validateReadPath(ctx, b.path, jsonPath, inList)

proc validateCondition(ctx: ValCtx, c: Condition, jsonPath: string, inList: bool) =
  validateReadPath(ctx, c.path, jsonPath & ".path", inList)
  if c.op notin {opTruthy, opFalsy}:
    validateBindable(ctx, c.value, jsonPath & ".value", inList)

proc validateActions(ctx: ValCtx, actions: seq[Action], jsonPath: string, inList: bool) =
  for i, a in actions:
    let ap = jsonPath & "[" & $i & "]"
    case a.kind
    of akSet:
      validateWritePath(ctx, a.setPath, ap & ".path", inList)
      validateBindable(ctx, a.setValue, ap & ".value", inList)
    of akToggle:
      validateWritePath(ctx, a.togglePath, ap & ".path", inList)
    of akAppend:
      validateWritePath(ctx, a.appendPath, ap & ".path", inList)
      validateBindable(ctx, a.appendValue, ap & ".value", inList)
    of akRemoveAt:
      validateWritePath(ctx, a.removePath, ap & ".path", inList)
      validateBindable(ctx, a.removeIndex, ap & ".index", inList)
    of akNavigate:
      if a.screen notin ctx.screenIds:
        fail(ap & ".screen", "navigate to unknown screen '" & a.screen & "'")
    of akAlert:
      validateBindable(ctx, a.message, ap & ".message", inList)

proc validateNode(ctx: ValCtx, node: Node, jsonPath: string, inList: bool) =
  case node.kind
  of nkStack:
    for i, c in node.children:
      validateNode(ctx, c, jsonPath & ".children[" & $i & "]", inList)
  of nkGrid:
    for i, c in node.gridChildren:
      validateNode(ctx, c, jsonPath & ".children[" & $i & "]", inList)
  of nkText:
    validateBindable(ctx, node.value, jsonPath & ".value", inList)
  of nkImage:
    validateBindable(ctx, node.src, jsonPath & ".src", inList)
    validateBindable(ctx, node.alt, jsonPath & ".alt", inList)
  of nkButton:
    validateBindable(ctx, node.label, jsonPath & ".label", inList)
    validateActions(ctx, node.onTap, jsonPath & ".onTap", inList)
  of nkInput:
    validateWritePath(ctx, node.bindPath, jsonPath & ".bind", inList)
  of nkList:
    validateReadPath(ctx, node.source, jsonPath & ".source", inList)
    validateNode(ctx, node.item, jsonPath & ".item", true)
  of nkConditional:
    validateCondition(ctx, node.cond, jsonPath & ".if", inList)
    validateNode(ctx, node.thenNode, jsonPath & ".then", inList)
    if node.elseNode != nil:
      validateNode(ctx, node.elseNode, jsonPath & ".else", inList)
  of nkSpacer:
    discard

proc validateDerivedFrom(ir: IR, seed: JsonNode) =
  ## Statically ensure each derived reads from a state array (using the seed state).
  for name, d in ir.derived:
    let jp = "$.derived." & name & ".from"
    let p = parsedOr(d.fromPath, jp)
    if not seed.hasKey(p.root):
      fail(jp, "derived reads from unknown state root '" & p.root & "'")
    var cur = seed[p.root]
    var ok = true
    for seg in p.segs:
      case seg.kind
      of psField:
        if cur.kind == JObject and cur.hasKey(seg.name): cur = cur[seg.name] else: ok = false
      of psIndexLit:
        if cur.kind == JArray and seg.idx < cur.len: cur = cur[seg.idx] else: ok = false
      of psIndexDyn:
        ok = false
      if not ok: break
    if not ok or cur.kind != JArray:
      fail(jp, "derived 'from' path '" & d.fromPath & "' does not resolve to a state array")

# --- top level -------------------------------------------------------------

proc parseIR*(root: JsonNode): IR =
  ## Parse and strictly validate an IR document. Raises IrError with a pathed message.
  discard expectObject(root, "$")
  checkKeys(root, "$",
    ["irVersion", "meta", "theme", "state", "derived", "intents", "screens", "entry"])

  result.irVersion = expectString(reqField(root, "irVersion", "$"), "$.irVersion")
  if result.irVersion != "0.1":
    fail("$.irVersion", "unsupported irVersion '" & result.irVersion & "' (expected '0.1')")

  let meta = expectObject(reqField(root, "meta", "$"), "$.meta")
  checkKeys(meta, "$.meta", ["name", "id"])
  result.metaName = expectString(reqField(meta, "name", "$.meta"), "$.meta.name")
  result.metaId = expectString(reqField(meta, "id", "$.meta"), "$.meta.id")
  if not isSlug(result.metaId):
    fail("$.meta.id", "invalid app id '" & result.metaId & "' (must match ^[a-z0-9-]+$)")

  result.theme = parseTheme(reqField(root, "theme", "$"), "$.theme")

  result.state = expectObject(reqField(root, "state", "$"), "$.state")

  result.derived = initOrderedTable[string, Derived]()
  if root.hasKey("derived"):
    let der = expectObject(root["derived"], "$.derived")
    for name, d in der.pairs:
      result.derived[name] = parseDerived(d, "$.derived." & name)

  result.intents = initOrderedTable[string, Intent]()
  if root.hasKey("intents"):
    let ints = expectObject(root["intents"], "$.intents")
    for id, intent in ints.pairs:
      let ip = "$.intents." & id
      if not isIdent(id):
        fail(ip, "invalid intent id '" & id & "' (must match ^[a-z][a-zA-Z0-9]*$)")
      result.intents[id] = parseIntent(intent, ip)

  let screens = expectArray(reqField(root, "screens", "$"), "$.screens")
  if screens.len < 1: fail("$.screens", "at least one screen is required")
  for i in 0 ..< screens.len:
    result.screens.add parseScreen(screens[i], "$.screens[" & $i & "]")

  result.entry = expectString(reqField(root, "entry", "$"), "$.entry")

  # --- semantic validation ---
  var ctx = ValCtx(
    stateKeys: initHashSet[string](),
    derivedNames: initHashSet[string](),
    screenIds: initHashSet[string]())
  for k in result.state.keys: ctx.stateKeys.incl k
  for name in result.derived.keys: ctx.derivedNames.incl name
  var seenScreen = initHashSet[string]()
  for s in result.screens:
    if s.id in seenScreen:
      fail("$.screens", "duplicate screen id '" & s.id & "'")
    seenScreen.incl s.id
    ctx.screenIds.incl s.id

  # state key / derived name collision is ambiguous for path resolution
  for name in ctx.derivedNames:
    if name in ctx.stateKeys:
      fail("$.derived." & name, "derived name collides with a state key '" & name & "'")

  validateDerivedFrom(result, result.state)

  for i, s in result.screens:
    validateNode(ctx, s.root, "$.screens[" & $i & "].root", false)

  # An intent's `run` is an ordinary action list validated by the ordinary rules; the only
  # difference is that its declared params are in scope (and `$params` is in scope nowhere
  # else, which is what the `inIntent` flag buys).
  for id, intent in result.intents:
    var ictx = ctx
    ictx.inIntent = true
    for p in intent.params: ictx.paramNames.incl p.name
    validateActions(ictx, intent.run, "$.intents." & id & ".run", false)

  if result.entry notin ctx.screenIds:
    fail("$.entry", "entry references unknown screen '" & result.entry & "'")

proc parseIRString*(s: string): IR =
  parseIR(parseJson(s))

proc validateCandidate*(irJson: JsonNode): tuple[valid: bool; err: string] =
  ## Pure validation: run the same strict parser the runtime uses. No network.
  if irJson == nil or irJson.kind != JObject:
    return (false, "no IR object was produced")
  try:
    discard parseIR(irJson)
    (true, "")
  except IrError as e:
    (false, e.msg)

# --- serialize: the inverse of parseIR (typed IR -> JsonNode) ----------------
#
# `parseIR` reads a JsonNode into the typed model; `serializeIR` writes it back. The two are a
# round-trip pair — `parseIR(serializeIR(ir))` reproduces `ir` — so the `--import` path can emit
# IR JSON that re-parses into the same document. Field shapes mirror `parseNode`/`parseAction`/...
# exactly, or the parser would reject its own output.

proc serializeBindable*(b: Bindable): JsonNode =
  case b.kind
  of bkLiteral: b.lit
  of bkBind: %*{"$bind": b.path}
  of bkCopy: %*{"$copy": b.key}

proc serializeCondition*(c: Condition): JsonNode =
  %*{"path": c.path, "op": $c.op, "value": serializeBindable(c.value)}

proc serializeAction*(a: Action): JsonNode =
  var obj = newJObject()
  obj["do"] = % $a.kind
  case a.kind
  of akSet:
    obj["path"] = % a.setPath
    obj["value"] = serializeBindable(a.setValue)
  of akToggle:
    obj["path"] = % a.togglePath
  of akAppend:
    obj["path"] = % a.appendPath
    obj["value"] = serializeBindable(a.appendValue)
  of akRemoveAt:
    obj["path"] = % a.removePath
    obj["index"] = serializeBindable(a.removeIndex)
  of akNavigate:
    obj["screen"] = % a.screen
  of akAlert:
    obj["message"] = serializeBindable(a.message)
  obj

proc serializeActions*(actions: seq[Action]): JsonNode =
  result = newJArray()
  for a in actions: result.add serializeAction(a)

proc serializeNode*(n: Node): JsonNode
  ## Forward-declared for the mutual recursion with `serializeNodes`.

proc serializeNodes*(nodes: seq[Node]): JsonNode =
  result = newJArray()
  for n in nodes: result.add serializeNode(n)

proc serializeNode*(n: Node): JsonNode =
  if n == nil: return newJNull()
  var obj = newJObject()
  obj["type"] = % $n.kind
  if n.id.len > 0: obj["id"] = % n.id
  if n.styleHints.len > 0: obj["styleHints"] = % n.styleHints
  case n.kind
  of nkStack:
    obj["direction"] = % $n.direction
    if n.gap.len > 0: obj["gap"] = % n.gap
    if n.align.len > 0: obj["align"] = % n.align
    obj["children"] = serializeNodes(n.children)
  of nkGrid:
    obj["columns"] = % n.columns
    if n.gridGap.len > 0: obj["gap"] = % n.gridGap
    obj["children"] = serializeNodes(n.gridChildren)
  of nkText:
    obj["value"] = serializeBindable(n.value)
    if n.variant != tvNone: obj["variant"] = % $n.variant
  of nkImage:
    obj["src"] = serializeBindable(n.src)
    obj["alt"] = serializeBindable(n.alt)
  of nkButton:
    obj["label"] = serializeBindable(n.label)
    obj["onTap"] = serializeActions(n.onTap)
  of nkInput:
    obj["bind"] = % n.bindPath
    if n.placeholder.len > 0: obj["placeholder"] = % n.placeholder
  of nkList:
    obj["source"] = % n.source
    obj["item"] = serializeNode(n.item)
  of nkConditional:
    obj["if"] = serializeCondition(n.cond)
    obj["then"] = serializeNode(n.thenNode)
    if n.elseNode != nil: obj["else"] = serializeNode(n.elseNode)
  of nkSpacer:
    if n.size.len > 0: obj["size"] = % n.size
  obj

proc serializeScreen*(s: Screen): JsonNode =
  %*{"id": s.id, "root": serializeNode(s.root)}

proc serializeDerived*(d: Derived): JsonNode =
  result = %*{"from": d.fromPath}
  if d.hasWhere: result["where"] = serializeCondition(d.where)
  if d.flatMap.len > 0: result["flatMap"] = % d.flatMap
  if d.groupBy.len > 0: result["groupBy"] = % d.groupBy

proc serializeIntent*(i: Intent): JsonNode =
  var params = newJObject()
  for p in i.params:
    params[p.name] = %*{"type": $p.ptype}
  %*{"title": i.title, "params": params, "run": serializeActions(i.run)}

proc serializeIR*(ir: IR): JsonNode =
  var derived = newJObject()
  for name, d in ir.derived: derived[name] = serializeDerived(d)
  var intents = newJObject()
  for id, intent in ir.intents: intents[id] = serializeIntent(intent)
  var screens = newJArray()
  for s in ir.screens: screens.add serializeScreen(s)
  %*{
    "irVersion": ir.irVersion,
    "meta": {"name": ir.metaName, "id": ir.metaId},
    "theme": ir.theme.node,
    "state": ir.state,
    "derived": derived,
    "intents": intents,
    "screens": screens,
    "entry": ir.entry}
