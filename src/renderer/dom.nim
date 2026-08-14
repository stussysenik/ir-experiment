## JS-only DOM renderer (§M2).
##
## Mounts an IR to the DOM and re-renders the current screen on every state change
## (v0: naive full re-render, with focused-input value + caret preserved). Theme maps
## to CSS custom properties on :root; `variant`/`styleHints` map to class names. The
## renderer holds no app-specific logic — it interprets whatever IR it is given.

when not defined(js):
  {.error: "renderer/dom is JS-only".}

import std/[json, tables]
import ../ir/types
import ../ir/intents
import ../ir/state
import ../ir/actions

# --- thin DOM primitives (importjs keeps the surface explicit and small) ----

type El = ref object of RootObj

proc createEl(tag: cstring): El {.importjs: "document.createElement(#)".}
proc createText(t: cstring): El {.importjs: "document.createTextNode(#)".}
proc appendChild(p, c: El) {.importjs: "#.appendChild(#)".}
proc setAttr(e: El; k, v: cstring) {.importjs: "#.setAttribute(#,#)".}
proc setTextContent(e: El; t: cstring) {.importjs: "(#.textContent = #)".}
proc getById(id: cstring): El {.importjs: "document.getElementById(#)".}
proc clearChildren(e: El) {.importjs: "#.replaceChildren()".}
proc setRootProp(k, v: cstring) {.importjs: "document.documentElement.style.setProperty(#,#)".}
proc addClickListener(e: El; cb: proc()) {.importjs: "#.addEventListener('click', #)".}
proc addInputListener(e: El; cb: proc(v: cstring)) {.importjs:
  "#.addEventListener('input', function(ev){ #(ev.target.value); })".}
proc addKeyDownListener*(e: El; cb: proc(key: cstring; ctrl: bool; shift: bool)) {.importjs:
  "#.addEventListener('keydown', function(ev){ #(ev.key, ev.ctrlKey || ev.metaKey, ev.shiftKey); })".}
proc setValue(e: El; v: cstring) {.importjs: "(#.value = #)".}
proc focusEl(e: El) {.importjs: "#.focus()".}
proc isNilEl(e: El): bool {.importjs: "(# == null)".}
proc activeElement(): El =
  {.emit: "return document.activeElement;".}
proc attrOrEmpty(e: El; k: cstring): cstring =
  {.emit: "return (`e` && `e`.getAttribute(`k`)) || '';".}
proc caretPos(e: El): int =
  {.emit: "return (`e` && `e`.selectionStart) || 0;".}
proc setCaret(e: El; s: int) =
  {.emit: "if (`e` && `e`.setSelectionRange) `e`.setSelectionRange(`s`, `s`);".}
proc querySelectorOne(root: El; sel: cstring): El {.importjs: "#.querySelector(#)".}
proc jsAlert*(m: cstring) {.importjs: "window.alert(#)".}
proc jsLog*(m: cstring) {.importjs: "console.error(#)".}

# --- renderer --------------------------------------------------------------

type
  Renderer* = ref object
    ir*: IR
    store*: Store
    root: El
    current*: string
    rev*: int       ## §3.8 — the shared store's revision this projection was built from.
    applying*: bool ## true while authoritative state is being applied *inbound*; a commit
                    ## raised during it must not be persisted back out, or an external write
                    ## would echo forever between the file and the page.

proc classFor(node: Node, extra: string): string =
  result = extra
  for h in node.styleHints:
    result.add " sh-" & h

proc applyTheme(r: Renderer) =
  let t = r.ir.theme.node
  let pal = t["palette"]
  for k in ["bg", "surface", "primary", "accent", "text", "muted"]:
    setRootProp(cstring("--" & k), cstring(pal[k].getStr))
  let ty = t["typography"]
  setRootProp("--title-font", cstring(ty["titleFont"].getStr))
  setRootProp("--body-font", cstring(ty["bodyFont"].getStr))
  setRootProp("--scale", cstring($ty["scale"].getFloat))
  let sh = t["shape"]
  setRootProp("--radius", cstring(sh["radius"].getStr))
  setRootProp("--border-width", cstring(sh["borderWidth"].getStr))
  setRootProp("--transition", cstring(t["motion"]["transition"].getStr))

proc renderNode(r: Renderer, node: Node, scope: Scope): El

proc effects(r: Renderer): Effects =
  Effects(
    navigate: proc(screen: string) =
      if r.ir.screenById(screen) >= 0: r.current = screen,
    alert: proc(message: string) = jsAlert(cstring(message)))

proc dispatchIntent*(r: Renderer, id: string, args: JsonNode) =
  ## §M7.b — an external caller (a shortcut, a widget, an automation, the console) enters
  ## through the same door a button tap does: the same store, the same interpreter, the same
  ## single commit. The renderer is subscribed to that commit, so the screen updates without
  ## the renderer knowing an intent happened at all — which is the whole claim, in one line.
  runIntent(r.ir, r.store, id, args, r.effects())

proc renderChildren(r: Renderer, parent: El, kids: seq[Node], scope: Scope) =
  for c in kids:
    let el = renderNode(r, c, scope)
    if not el.isNilEl: parent.appendChild(el)

proc renderNode(r: Renderer, node: Node, scope: Scope): El =
  case node.kind
  of nkStack:
    result = createEl("div")
    setAttr(result, "class", cstring(classFor(node, "ir-stack ir-" & $node.direction)))
    var style = "gap:" & (if node.gap.len > 0: node.gap else: "0")
    if node.align.len > 0: style.add ";align-items:" & node.align
    setAttr(result, "style", cstring(style))
    renderChildren(r, result, node.children, scope)
  of nkGrid:
    result = createEl("div")
    setAttr(result, "class", cstring(classFor(node, "ir-grid")))
    var style = "grid-template-columns:repeat(" & $node.columns & ",1fr);gap:" &
      (if node.gridGap.len > 0: node.gridGap else: "0")
    setAttr(result, "style", cstring(style))
    renderChildren(r, result, node.gridChildren, scope)
  of nkText:
    result = createEl("p")
    let v = if node.variant == tvNone: "body" else: $node.variant
    setAttr(result, "class", cstring(classFor(node, "ir-text v-" & v)))
    setTextContent(result, cstring(resolveString(r.store, scope, node.value)))
  of nkImage:
    result = createEl("img")
    setAttr(result, "class", cstring(classFor(node, "ir-image")))
    setAttr(result, "src", cstring(resolveString(r.store, scope, node.src)))
    setAttr(result, "alt", cstring(resolveString(r.store, scope, node.alt)))
  of nkButton:
    result = createEl("button")
    setAttr(result, "class", cstring(classFor(node, "ir-button")))
    setTextContent(result, cstring(resolveString(r.store, scope, node.label)))
    let taps = node.onTap
    let cap = scope
    addClickListener(result, proc() =
      try:
        runActions(r.store, cap, taps, r.effects())
      except CatchableError as e:
        jsLog(cstring("action error: " & e.msg)))
  of nkInput:
    result = createEl("input")
    setAttr(result, "class", cstring(classFor(node, "ir-input")))
    setAttr(result, "data-bind", cstring(node.bindPath))
    if node.placeholder.len > 0: setAttr(result, "placeholder", cstring(node.placeholder))
    var cur = ""
    try: cur = asDisplayString(r.store.getPath(node.bindPath, scope))
    except CatchableError: cur = ""
    setValue(result, cstring(cur))
    let p = node.bindPath
    let cap = scope
    addInputListener(result, proc(v: cstring) =
      try:
        r.store.setPath(p, cap, %($v))
        r.store.commit()
      except CatchableError as e:
        jsLog(cstring("input error: " & e.msg)))
  of nkList:
    result = createEl("div")
    setAttr(result, "class", cstring(classFor(node, "ir-list")))
    var arr: JsonNode
    try: arr = r.store.getPath(node.source, scope)
    except CatchableError as e:
      jsLog(cstring("list source error: " & e.msg)); return result
    if arr.kind != JArray: return result
    let base = r.store.concretePathString(node.source, scope)
    for i in 0 ..< arr.len:
      let child = Scope(hasItem: true, item: arr[i], index: i,
        itemPath: (if base.len > 0: base & "[" & $i & "]" else: ""))
      let el = renderNode(r, node.item, child)
      if not el.isNilEl: result.appendChild(el)
  of nkConditional:
    var branch: Node
    try:
      branch = if evalCondition(r.store, scope, node.cond): node.thenNode else: node.elseNode
    except CatchableError as e:
      jsLog(cstring("condition error: " & e.msg)); branch = nil
    if branch == nil:
      result = createEl("span")
      setAttr(result, "class", "ir-empty")
    else:
      result = renderNode(r, branch, scope)
  of nkSpacer:
    result = createEl("div")
    setAttr(result, "class", cstring(classFor(node, "ir-spacer")))
    let s = if node.size.len > 0: node.size else: "8px"
    setAttr(result, "style", cstring("width:" & s & ";height:" & s))

proc renderScreen*(r: Renderer) =
  let idx = r.ir.screenById(r.current)
  if idx < 0: return
  # preserve focused input across the full re-render
  let active = activeElement()
  let activeBind = $attrOrEmpty(active, "data-bind")
  let caret = caretPos(active)
  clearChildren(r.root)
  let screenEl = createEl("div")
  setAttr(screenEl, "class", cstring("ir-screen screen-" & r.current))
  setAttr(screenEl, "data-screen", cstring(r.current))
  let content = renderNode(r, r.ir.screens[idx].root, nil)
  if not content.isNilEl: screenEl.appendChild(content)
  r.root.appendChild(screenEl)
  if activeBind.len > 0:
    let el = querySelectorOne(r.root, cstring("[data-bind=\"" & activeBind & "\"]"))
    if not el.isNilEl:
      focusEl(el)
      setCaret(el, caret)

proc newRenderer*(ir: IR, rootId: string = "root"): Renderer =
  result = Renderer(ir: ir, store: newStore(ir), root: getById(cstring(rootId)),
    current: ir.entry)
  let r = result
  r.store.subscribe(proc() = renderScreen(r))
  applyTheme(r)
  renderScreen(r)

proc applyState*(r: Renderer, rev: int, screen: string, state: JsonNode) =
  ## §3.8 — the renderer is a **projection** of the shared store, and this is where the
  ## authority lands. Somebody else (a Siri phrase, a widget, a background job, another
  ## window) moved the file; we swap their state in and `commit()`.
  ##
  ## `commit()` and not a bespoke redraw: it recomputes derived collections and notifies every
  ## subscriber through the exact signal a button tap raises. So the grocery list cannot drift
  ## from the meals it is derived from, and the renderer still does not know intents exist.
  r.applying = true
  try:
    r.rev = rev
    if screen.len > 0 and r.ir.screenById(screen) >= 0:
      r.current = screen ## navigation is state an external caller may legitimately move
    r.store.state = state
    r.store.commit()
  finally:
    r.applying = false

proc remountIR*(old: Renderer, ir: IR, rootId = "root"): Renderer =
  ## §M5.b state-preserving morph: build a fresh renderer for a newly-generated IR, but
  ## carry forward the current store's value for every top-level state key present in both.
  ## Structure/theme come from the new IR; overlapping data survives the swap.
  if old != nil:
    carryForwardState(ir, old.store.state)
  newRenderer(ir, rootId)

proc setTheme*(r: Renderer, themeJson: string) =
  ## Live theme swap (§M3): re-style and re-voice with zero structural change.
  let node = parseJson(themeJson)
  r.ir.theme.node = node
  r.ir.theme.voice = initTable[string, string]()
  if node.hasKey("voice"):
    for k, v in node["voice"].pairs:
      r.ir.theme.voice[k] = v.getStr
  r.store.voice = r.ir.theme.voice
  applyTheme(r)
  renderScreen(r)
