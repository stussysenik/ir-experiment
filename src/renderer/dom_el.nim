## Shared DOM primitives for the JS renderers (importjs surface).
##
## Extracted from the IR renderer so the Surface renderer can reuse the same thin
## layer without duplicating the declarations. Each proc is one JS call; keeping them
## here means a DOM capability lives in exactly one place.

type El* = ref object of RootObj

proc createEl*(tag: cstring): El {.importjs: "document.createElement(#)".}
proc createText*(t: cstring): El {.importjs: "document.createTextNode(#)".}
proc appendChild*(p, c: El) {.importjs: "#.appendChild(#)".}
proc setAttr*(e: El; k, v: cstring) {.importjs: "#.setAttribute(#,#)".}
proc setTextContent*(e: El; t: cstring) {.importjs: "(#.textContent = #)".}
proc getById*(id: cstring): El {.importjs: "document.getElementById(#)".}
proc clearChildren*(e: El) {.importjs: "#.replaceChildren()".}
proc setRootProp*(k, v: cstring) {.importjs: "document.documentElement.style.setProperty(#,#)".}
proc addClickListener*(e: El; cb: proc()) {.importjs: "#.addEventListener('click', #)".}
proc addInputListener*(e: El; cb: proc(v: cstring)) {.importjs:
  "#.addEventListener('input', function(ev){ #(ev.target.value); })".}
proc addKeyDownListener*(e: El; cb: proc(key: cstring; ctrl: bool; shift: bool)) {.importjs:
  "#.addEventListener('keydown', function(ev){ #(ev.key, ev.ctrlKey || ev.metaKey, ev.shiftKey); })".}
proc setValue*(e: El; v: cstring) {.importjs: "(#.value = #)".}
proc focusEl*(e: El) {.importjs: "#.focus()".}
proc isNilEl*(e: El): bool {.importjs: "(# == null)".}
proc activeElement*(): El =
  {.emit: "return document.activeElement;".}
proc attrOrEmpty*(e: El; k: cstring): cstring =
  {.emit: "return (`e` && `e`.getAttribute(`k`)) || '';".}
proc caretPos*(e: El): int =
  {.emit: "return (`e` && `e`.selectionStart) || 0;".}
proc setCaret*(e: El; s: int) =
  {.emit: "if (`e` && `e`.setSelectionRange) `e`.setSelectionRange(`s`, `s);".}
proc querySelectorOne*(root: El; sel: cstring): El {.importjs: "#.querySelector(#)".}
proc jsAlert*(m: cstring) {.importjs: "window.alert(#)".}
proc jsLog*(m: cstring) {.importjs: "console.error(#)".}
proc copyToClipboard*(t: cstring) {.importjs: "navigator.clipboard.writeText(#)".}
proc viewportW*(): int =
  {.emit: "return document.documentElement.clientWidth;".}
proc viewportH*(): int =
  {.emit: "return document.documentElement.clientHeight;".}
proc addResizeListener*(cb: proc()) {.importjs:
  "window.addEventListener('resize', #)".}
