## The medium's devtools (§M6.d). JS-only, compiled into the shared `web/app.js` payload —
## so the plain web build and the native shell render the *same* panels, and Playwright can
## drive them without a webview.
##
## An app here has no source file to view and no framework to step through: it is an IR
## document plus a live store, shaped by prompting. Browser devtools can only ever show the
## rendered projection of that. So the runtime ships the three views the medium actually
## needs, each defined over a real artifact — never over rendering internals:
##
##   activity  = the build log       (the generation event stream)
##   timeline  = version control     (the edit graph, head highlighted, click to check out)
##   inspector = view-source + elements (the head version's IR; the live store + derived)
##
## Panels are `UI = f(events)`: they hold nothing the graph and the log do not already have,
## so a reload rebuilds them from disk. Intents go out through one bridge — `window.external`
## in the shell, a spy-able array in the web build.

when not defined(js):
  {.error: "renderer/panels is JS-only".}

import std/[json, strutils]
import ../ir/state

# --- DOM primitives --------------------------------------------------------

type El = ref object of RootObj

proc createEl(tag: cstring): El {.importjs: "document.createElement(#)".}
proc appendChild(p, c: El) {.importjs: "#.appendChild(#)".}
proc setAttr(e: El; k, v: cstring) {.importjs: "#.setAttribute(#,#)".}
proc setText(e: El; t: cstring) {.importjs: "(#.textContent = #)".}
proc setHtml(e: El; h: cstring) {.importjs: "(#.innerHTML = #)".}
proc clearChildren(e: El) {.importjs: "#.replaceChildren()".}
proc getById(id: cstring): El {.importjs: "document.getElementById(#)".}
proc appendToBody(e: El) {.importjs: "document.body.appendChild(#)".}
proc appendToHead(e: El) {.importjs: "document.head.appendChild(#)".}
proc onClick(e: El; cb: proc()) {.importjs: "#.addEventListener('click', #)".}
proc onSubmit(e: El; cb: proc()) {.importjs:
  "#.addEventListener('submit', function(ev){ ev.preventDefault(); #(); })".}
proc isNilEl(e: El): bool {.importjs: "(# == null)".}
proc valueOf(e: El): cstring {.importjs: "(#.value || '')".}
proc setValue(e: El; v: cstring) {.importjs: "(#.value = #)".}
proc setDisabled(e: El; d: bool) {.importjs: "(#.disabled = #)".}
proc scrollToEnd(e: El) =
  {.emit: "`e`.scrollTop = `e`.scrollHeight;".}

proc sendIntent*(payload: cstring) =
  ## The one bridge out. In the shell this reaches native code; in the web build it lands in
  ## `window.__intents`, which Playwright reads — same call site, no branch in the panels.
  ## §M8 sends `install` and `persist` through it too: the shared store is not a second
  ## channel, it is another thing this one channel carries.
  {.emit: """
  if (window.external && window.external.invoke) window.external.invoke(`payload`);
  else { window.__intents = window.__intents || []; window.__intents.push(JSON.parse(`payload`)); }
  """.}

proc intent(o: JsonNode) = sendIntent(cstring($o))

# --- module state ----------------------------------------------------------

var
  liveStore: Store    ## the running app's store (State tab)
  headIr: JsonNode    ## the head version's IR *as generated* (IR tab)
  tab = "state"
  busy = false
  errors = 0          ## failed attempts in the current run
  elapsedMs = 0       ## cumulative attempt latency in the current run
  mounted = false

# --- chrome ----------------------------------------------------------------

const devtoolsCss = """
#dt{position:fixed;top:0;right:0;width:380px;height:100vh;overflow-y:auto;z-index:99;
 background:#14161a;color:#e6e6e6;font:13px/1.45 ui-monospace,SFMono-Regular,Menlo,monospace;
 border-left:1px solid #2c2f36;box-sizing:border-box;padding:10px}
body{margin-right:380px}
#dt-bar{display:flex;gap:6px;flex-wrap:wrap;margin-bottom:6px}
#dt-prompt{flex:1 1 100%;padding:6px;background:#0e1013;color:#e6e6e6;
 border:1px solid #2c2f36;border-radius:4px;font:inherit}
#dt select,#dt button{background:#22262d;color:#e6e6e6;border:1px solid #3a3f48;
 border-radius:4px;padding:5px 9px;font:inherit;cursor:pointer}
#dt button:disabled{opacity:.4;cursor:default}
.dt-status{margin:2px 0 8px;color:#9aa4b2;min-height:1.4em}
.dt-panel{border-top:1px solid #2c2f36;padding:6px 0}
.dt-panel>summary{cursor:pointer;color:#8fb7ff;letter-spacing:.04em;text-transform:uppercase;
 font-size:11px}
.dt-rows{max-height:30vh;overflow:auto;margin-top:6px}
.dt-row{padding:2px 0;white-space:pre-wrap;word-break:break-word}
.dt-ok{color:#7fd18b} .dt-bad{color:#ff8f8f} .dt-wait{color:#e8c46a} .dt-dim{color:#8b93a1}
.dt-node{display:block;width:100%;text-align:left;background:none;border:none;
 padding:2px 4px;color:#e6e6e6;border-radius:3px}
.dt-node:hover{background:#22262d}
.dt-head{background:#25406b;color:#fff}
.dt-tabs{display:flex;gap:4px;margin-top:6px}
.dt-tab-on{background:#3a4250;color:#fff}
.dt-tree{margin:0;padding-left:12px}
.dt-leaf{display:flex;gap:6px}
.dt-key{color:#8fb7ff} .dt-val{color:#e6e6e6}
.dt-ro{color:#8b93a1;font-size:11px;text-transform:uppercase;letter-spacing:.04em;
 margin:8px 0 2px}
"""

const chromeHtml = """
<form id="dt-bar">
  <input id="dt-prompt" placeholder="Describe an app — or how to change this one"/>
  <select id="dt-mode" aria-label="Edit mode">
    <option value="new">New</option>
    <option value="morph">Morph</option>
  </select>
  <button id="dt-generate" type="submit">Generate</button>
  <button id="dt-cancel" type="button" disabled>Cancel</button>
</form>
<p id="dt-status" class="dt-status"></p>
<details class="dt-panel" id="dt-activity-panel" open>
  <summary>Activity</summary><div id="dt-activity" class="dt-rows"></div>
</details>
<details class="dt-panel" id="dt-timeline-panel" open>
  <summary>Timeline</summary><div id="dt-timeline" class="dt-rows"></div>
</details>
<details class="dt-panel" id="dt-inspector-panel" open>
  <summary>Inspector</summary>
  <div class="dt-tabs">
    <button id="dt-tab-state" class="dt-tab dt-tab-on" type="button">State</button>
    <button id="dt-tab-ir" class="dt-tab" type="button">IR</button>
  </div>
  <div id="dt-inspect" class="dt-rows"></div>
</details>
"""

# --- status line & activity log -------------------------------------------

proc setStatus(msg: string) =
  let el = getById("dt-status")
  if not el.isNilEl: setText(el, cstring(msg))

proc addRow(text: string, cls: string) =
  let box = getById("dt-activity")
  if box.isNilEl: return
  let row = createEl("div")
  setAttr(row, "class", cstring("dt-row " & cls))
  setText(row, cstring(text))
  box.appendChild(row)
  box.scrollToEnd()

proc secs(ms: int): string = formatFloat(ms.float / 1000.0, ffDecimal, 1) & " s"

proc setBusy(b: bool) =
  busy = b
  let g = getById("dt-generate")
  let c = getById("dt-cancel")
  if not g.isNilEl: g.setDisabled(b)
  if not c.isNilEl: c.setDisabled(not b)

# --- inspector -------------------------------------------------------------

proc scalarText(n: JsonNode): string =
  case n.kind
  of JString: "\"" & n.getStr & "\""
  of JNull: "null"
  else: $n

proc jsonTree(parent: El, n: JsonNode, path: string, depth = 0)

proc treeChild(parent: El, key, path: string, v: JsonNode, depth: int) =
  if v != nil and v.kind in {JObject, JArray} and v.len > 0:
    let d = createEl("details")
    setAttr(d, "class", "dt-tree")
    if depth < 1: setAttr(d, "open", "") ## the top level opens; below that you go looking
    let s = createEl("summary")
    setAttr(s, "class", "dt-key")
    setText(s, cstring(key & (if v.kind == JArray: "  [" & $v.len & "]" else: "")))
    d.appendChild(s)
    jsonTree(d, v, path, depth + 1)
    parent.appendChild(d)
  else:
    let row = createEl("div")
    setAttr(row, "class", "dt-leaf")
    setAttr(row, "data-path", cstring(path))
    let k = createEl("span")
    setAttr(k, "class", "dt-key")
    setText(k, cstring(key & ":"))
    let val = createEl("span")
    setAttr(val, "class", "dt-val")
    setText(val, cstring(if v == nil: "null"
                         elif v.kind == JArray: "[]"
                         elif v.kind == JObject: "{}"
                         else: scalarText(v)))
    row.appendChild(k)
    row.appendChild(val)
    parent.appendChild(row)

proc jsonTree(parent: El, n: JsonNode, path: string, depth = 0) =
  ## `data-path` on every leaf is the store path it came from — the inspector names values
  ## the same way the IR's bindings do, so what you read here is what a `$bind` would read.
  if n == nil: return
  case n.kind
  of JObject:
    for k, v in n.pairs:
      treeChild(parent, k, (if path.len > 0: path & "." & k else: k), v, depth)
  of JArray:
    for i in 0 ..< n.len:
      treeChild(parent, "[" & $i & "]", path & "[" & $i & "]", n[i], depth)
  else:
    treeChild(parent, "value", path, n, depth)

proc section(parent: El, label: string) =
  let h = createEl("p")
  setAttr(h, "class", "dt-ro")
  setText(h, cstring(label))
  parent.appendChild(h)

proc renderInspector() =
  let box = getById("dt-inspect")
  if box.isNilEl: return
  box.clearChildren()
  if tab == "ir":
    if headIr == nil:
      section(box, "no version generated yet")
    else:
      jsonTree(box, headIr, "")
    return
  if liveStore == nil:
    section(box, "nothing mounted")
    return
  section(box, "state")
  jsonTree(box, liveStore.state, "")
  if liveStore.derived != nil and liveStore.derived.len > 0:
    section(box, "derived — read-only")
    jsonTree(box, liveStore.derived, "")

proc selectTab(which: string) =
  tab = which
  for id in ["dt-tab-state", "dt-tab-ir"]:
    let el = getById(cstring(id))
    if not el.isNilEl:
      let on = (which == "state" and id == "dt-tab-state") or
               (which == "ir" and id == "dt-tab-ir")
      setAttr(el, "class", cstring(if on: "dt-tab dt-tab-on" else: "dt-tab"))
  renderInspector()

# --- hooks the runtime and the shell drive ---------------------------------

proc attachStore*(s: Store) =
  ## Called on every mount/remount. The State tab rides the store's existing subscription —
  ## the same signal the DOM renderer redraws on — so it cannot drift out of sync with the
  ## rendered app, and it reads the store without ever writing to it.
  liveStore = s
  mounted = true
  let mode = getById("dt-mode")
  if not mode.isNilEl: setValue(mode, "morph") ## once something is running, the default edit is a morph
  s.subscribe(proc() = (if tab == "state": renderInspector()))
  renderInspector()

proc setHeadIR*(ir: JsonNode) =
  headIr = ir
  if tab == "ir": renderInspector()

proc onEvent(ev: JsonNode) =
  ## The whole UI of a generation run is a fold over this stream.
  let kind = ev{"ev"}.getStr
  case kind
  of "attemptStart":
    if ev{"attempt"}.getInt == 1:
      errors = 0
      elapsedMs = 0
    setBusy(true)
    let who = ev{"provider"}.getStr.capitalizeAscii & " (" & ev{"model"}.getStr & ")"
    setStatus(
      if errors > 0: "Repairing (" & $errors & (if errors == 1: " error" else: " errors") &
                     ")… attempt " & $ev{"attempt"}.getInt
      else: "Asking " & who & "… attempt " & $ev{"attempt"}.getInt)
    addRow("→ attempt " & $ev{"attempt"}.getInt & " · " & ev{"provider"}.getStr & " " &
           ev{"model"}.getStr, "dt-dim")
  of "rateLimited":
    let w = ev{"waitS"}.getInt
    setStatus("Rate-limited — waiting " & $w & " s…")
    addRow("⏳ rate-limited — waiting " & $w & " s", "dt-wait")
  of "attemptResult":
    let ms = ev{"ms"}.getInt
    elapsedMs += ms
    if ev{"valid"}.getBool:
      addRow("✓ valid IR in " & secs(ms), "dt-ok")
    else:
      inc errors
      addRow("✗ " & ev{"error"}.getStr & "  (" & secs(ms) & ")", "dt-bad")
  of "accepted":
    setBusy(false)
    let v = ev{"versionId"}.getStr
    setStatus("Rendered " & (if v.len > 0: v & " " else: "") & "in " & secs(elapsedMs) &
              ", attempt " & $ev{"attempts"}.getInt)
    addRow("● accepted" & (if v.len > 0: " as " & v else: "") & " after " &
           $ev{"attempts"}.getInt & " attempt(s)", "dt-ok")
  of "failed":
    setBusy(false)
    let errs = ev{"errors"}
    let last = if errs != nil and errs.len > 0: errs[errs.len - 1].getStr else: "unknown error"
    setStatus("Could not produce valid IR: " & last)
    addRow("● failed after " & (if errs != nil: $errs.len else: "0") & " attempts", "dt-bad")
  of "cancelled":
    setBusy(false)
    setStatus("Cancelled.")
    addRow("● cancelled", "dt-dim")
  of "notice":
    ## the shell's own voice (no key, busy, checkout) — same stream, so it lands in the log too
    setStatus(ev{"msg"}.getStr)
    addRow("· " & ev{"msg"}.getStr, "dt-dim")
  else: discard

proc checkoutHandler(id: string): proc() =
  ## A factory, not an inline closure: closures made inside a `for` body share one environment,
  ## so an inline handler would capture the loop variable by reference and every row in the
  ## timeline would check out the *last* version. Calling a proc per row gives each its own.
  result = proc() =
    if not busy: intent(%*{"cmd": "checkout", "id": id})

proc renderTimeline(t: JsonNode) =
  ## The forest in creation order; indent = depth. Clicking a node checks it out — and
  ## generating from a non-leaf head is exactly how you branch.
  let box = getById("dt-timeline")
  if box.isNilEl: return
  box.clearChildren()
  let head = t{"head"}.getStr
  let nodes = t{"nodes"}
  if nodes == nil or nodes.len == 0:
    section(box, "no versions yet")
    return
  for n in nodes:
    let id = n{"id"}.getStr
    let isHead = id == head
    let btn = createEl("button")
    setAttr(btn, "type", "button")
    setAttr(btn, "class", cstring("dt-node" & (if isHead: " dt-head" else: "")))
    setAttr(btn, "data-id", cstring(id))
    setAttr(btn, "style", cstring("padding-left:" & $(4 + 14 * n{"depth"}.getInt) & "px"))
    if isHead: setAttr(btn, "aria-current", "true")
    setText(btn, cstring((if isHead: "● " else: "○ ") & id & " · " & n{"mode"}.getStr &
                         " · " & n{"prompt"}.getStr))
    btn.onClick(checkoutHandler(id))
    box.appendChild(btn)

# --- boot ------------------------------------------------------------------

proc submit() =
  let input = getById("dt-prompt")
  let mode = getById("dt-mode")
  if input.isNilEl or busy: return
  let prompt = ($input.valueOf).strip()
  if prompt.len == 0: return
  setValue(input, "")
  intent(%*{"cmd": "generate", "prompt": prompt,
            "mode": (if mode.isNilEl: "new" else: $mode.valueOf)})

proc mountPanels*() =
  ## Self-mounting: the devtools come with the runtime, not with the page. index.html and the
  ## native shell both get them from this one payload, so what Playwright drives here is the
  ## same DOM the shell shows.
  if not getById("dt").isNilEl: return
  let style = createEl("style")
  setText(style, devtoolsCss)
  appendToHead(style)
  let aside = createEl("aside")
  setAttr(aside, "id", "dt")
  setHtml(aside, chromeHtml)
  appendToBody(aside)

  getById("dt-bar").onSubmit(submit)
  getById("dt-cancel").onClick(proc() =
    if busy: intent(%*{"cmd": "cancel"}))
  getById("dt-tab-state").onClick(proc() = selectTab("state"))
  getById("dt-tab-ir").onClick(proc() = selectTab("ir"))
  renderTimeline(%*{"head": "", "nodes": []})
  renderInspector()

  proc eventHook(ev: cstring) = onEvent(parseJson($ev))
  proc timelineHook(t: cstring) = renderTimeline(parseJson($t))
  {.emit: "window.__genEvent = function(e){ `eventHook`(typeof e === 'string' ? e : JSON.stringify(e)); };".}
  {.emit: "window.__timeline = function(t){ `timelineHook`(typeof t === 'string' ? t : JSON.stringify(t)); };".}

proc notifyReady*() =
  ## Announce that the hooks exist. The host cannot know this by itself — evaluating into a
  ## page whose script has not run yet is a race — so the page is what says when it is ready,
  ## and the shell restores the session's head version only after hearing it.
  intent(%*{"cmd": "ready"})
