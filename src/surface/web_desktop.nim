## JS-only Surface desktop renderer — the visible layout shuffler.
##
## Draws the tiling desktop (panes positioned by `layout.solve`), a focus ring, a top
## bar with a dice (shuffle layout) and export (copy config) button, and a command bar
## float at the bottom. This is the first end-to-end screen: you reshuffle the pane
## arrangement at the keyboard level, find one you like, and export its config.

when not defined(js):
  {.error: "surface/web_desktop is JS-only".}

import std/[tables, json]
import ../renderer/dom_el
import ../surface/layout
import ../surface/surface
import ../surface/rng

type
  PreviewMode* = enum
    ## Which viewport the desktop is previewed at. Desktop bleeds full-bleed; Tablet/Mobile
    ## reflow the layout inside a centered device bezel of the chosen breakpoint.
    pmDesktop, pmTablet, pmMobile

  DesktopView* = ref object
    desktop*: Desktop
    layout*: Layout
    seed*: uint64
    paneIds*: seq[string]          # the set of panes the dice rearranges
    root*: El
    bar: El                        # top bar (dice + export + seed readout)
    frame: El                      # device bezel (non-desktop modes); nil when desktop
    preview*: PreviewMode
    onExport*: proc(cfg: string) {.gcsafe, closure.}   # hook for tests/boot

const
  TOP_BAR_H = 40
  COLORS = ["#8c3b2e", "#c9a227", "#3a6b7a", "#6b4a8c", "#3a7a4a", "#a0522d"]
  BP_TABLET = 768
  BP_MOBILE = 375
  FRAME_PAD = 16                  # bezel thickness around the preview viewport

# forward decls — render calls these helpers, which in turn (via button closures)
# call roll/exportCfg; declaring them up front breaks the cycle and keeps render
# itself fully typed (concrete void) for importers.
proc renderPane(v: DesktopView; id: string; r: Rect; focused: bool)
proc renderTopBar(v: DesktopView)
proc renderCommandBar(v: DesktopView)

proc screenRect(v: DesktopView): Rect =
  ## The viewport the layout solves against: full-bleed for Desktop, a centered breakpoint
  ## box for Tablet/Mobile. The 30px deduction is the command bar pinned to the bottom.
  ## Panes are absolutely positioned in #root, and the non-desktop origin is the bezel's
  ## top-left, so they land inside the frame automatically — no per-pane offset needed.
  let fullW = viewportW()
  let fullH = viewportH()
  let usableH = fullH - TOP_BAR_H - 30
  case v.preview
  of pmDesktop:
    Rect(x: 0, y: TOP_BAR_H, w: fullW, h: usableH)
  of pmTablet, pmMobile:
    let w = if v.preview == pmTablet: BP_TABLET else: BP_MOBILE
    Rect(x: (fullW - w) div 2, y: TOP_BAR_H, w: min(w, fullW), h: usableH)

proc render*(v: DesktopView): void =
  clearChildren(v.root)
  renderTopBar(v)
  let screen = screenRect(v)
  let rects = solve(v.layout, screen)
  v.desktop.updateRects(rects)
  # device bezel behind the panes (non-desktop). Recreated each frame; cheap and stateless.
  if v.preview != pmDesktop:
    let f = createEl("div")
    setAttr(f, "class", "surface-frame")
    setAttr(f, "style", cstring(
      "position:absolute;left:" & $screen.x & "px;top:" & $screen.y &
      "px;width:" & $screen.w & "px;height:" & $screen.h &
      "px;border-radius:18px;padding:0;background:var(--chrome-surface-2);" &
      "box-shadow:0 8px 40px rgba(0,0,0,0.5);box-sizing:border-box;"))
    v.root.appendChild(f)
    v.frame = f
  let f = v.desktop.focused
  for id, r in rects:
    renderPane(v, id, r, id == f)
  renderCommandBar(v)

proc roll*(v: DesktopView) =
  ## Roll a new random seed and rebuild the layout over the same panes.
  v.seed = (v.seed * 6364136223846793005'u64 + 1442695040888963407'u64) or 1'u64
  v.layout = shuffle(seedRng(v.seed), v.paneIds)
  v.desktop = newDesktop(v.layout)
  render(v)

proc exportCfg*(v: DesktopView) =
  let cfg = v.layout.toJson.pretty
  copyToClipboard(cstring(cfg))
  if v.onExport != nil: v.onExport(cfg)

proc paneColor(id: string): string =
  var h = 0'u64
  for c in id: h = h * 31'u64 + uint64(ord(c))
  COLORS[int(h mod COLORS.len.uint64)]

proc renderPane(v: DesktopView; id: string; r: Rect; focused: bool) =
  let pane = createEl("div")
  let cls = "surface-pane" & (if focused: " surface-focus" else: "")
  setAttr(pane, "class", cstring(cls))
  setAttr(pane, "data-id", cstring(id))
  setAttr(pane, "tabindex", "0")
  let accent = paneColor(id)
  let border = if focused: $accent else: "transparent"
  var style = "position:absolute;left:" & $r.x & "px;top:" & $r.y &
    "px;width:" & $r.w & "px;height:" & $r.h & "px;border:2px solid " & border &
    ";box-sizing:border-box;background:var(--surface);overflow:hidden;" &
    "transition:border-color 120ms ease;"
  setAttr(pane, "style", cstring(style))

  # title bar
  let title = createEl("div")
  setAttr(title, "style", cstring(
    "height:22px;line-height:22px;padding:0 8px;font-size:11px;letter-spacing:0.08em;" &
    "text-transform:uppercase;background:" & accent & ";color:var(--surface);"))
  setTextContent(title, cstring(id))
  appendChild(pane, title)

  # body — a little live content so the pane isn't empty
  let body = createEl("div")
  setAttr(body, "style", cstring("padding:10px;font-size:13px;color:var(--text);"))
  setTextContent(body, cstring("pane · " & id))
  appendChild(pane, body)

  addClickListener(pane, proc() = v.desktop.setFocus(id))

  v.root.appendChild(pane)

proc renderTopBar(v: DesktopView) =
  v.bar = createEl("div")
  setAttr(v.bar, "style", cstring(
    "position:absolute;left:0;top:0;right:0;height:" & $TOP_BAR_H &
    "px;display:flex;align-items:center;gap:8px;padding:0 12px;" &
    "background:var(--bg);border-bottom:2px solid color-mix(in srgb, var(--muted) 40%, transparent);"))

  let title = createEl("span")
  setAttr(title, "style", cstring("font-family:var(--title-font);font-weight:700;font-size:13px;letter-spacing:0.06em;text-transform:uppercase;color:var(--primary);"))
  setTextContent(title, "surface")
  appendChild(v.bar, title)

  let mkBtn = proc(label, hint: cstring; cb: proc()): El =
    let b = createEl("button")
    setTextContent(b, label)
    setAttr(b, "title", hint)
    setAttr(b, "style", cstring(
      "font-family:var(--title-font);font-size:11px;letter-spacing:0.06em;text-transform:uppercase;" &
      "border:2px solid var(--primary);border-radius:var(--radius);background:transparent;" &
      "color:var(--primary);padding:4px 12px;cursor:pointer;"))
    addClickListener(b, cb)
    b

  appendChild(v.bar, mkBtn("dice", "Shuffle the layout", proc() = roll(v)))
  appendChild(v.bar, mkBtn("export", "Copy layout config", proc() = exportCfg(v)))

  # --- preview-mode switcher (Desktop / Tablet / Mobile) --------------------------
  # A segmented control; the active breakpoint is filled, the rest are ghosted. Clicking
  # one reflows the layout inside a centered device bezel of that size (see screenRect).
  let seg = createEl("div")
  setAttr(seg, "style", cstring(
    "display:flex;align-items:center;gap:0;margin-left:16px;" &
    "border:2px solid var(--primary);border-radius:var(--radius);overflow:hidden;"))
  proc mkSeg(label: cstring; mode: PreviewMode) =
    let b = createEl("button")
    let active = v.preview == mode
    setTextContent(b, label)
    setAttr(b, "title", cstring("Preview at " & $label & " width"))
    setAttr(b, "style", cstring(
      "font-family:var(--title-font);font-size:10px;letter-spacing:0.06em;text-transform:uppercase;" &
      "border:none;padding:5px 12px;cursor:pointer;transition:background 120ms ease;" &
      (if active: "background:var(--primary);color:var(--surface);"
       else: "background:transparent;color:var(--primary);")))
    addClickListener(b, proc() = v.preview = mode; render(v))
    seg.appendChild(b)
  mkSeg("Desktop", pmDesktop)
  mkSeg("Tablet", pmTablet)
  mkSeg("Mobile", pmMobile)
  appendChild(v.bar, seg)

  let seed = createEl("span")
  setAttr(seed, "id", "seed-readout")
  setAttr(seed, "style", cstring("margin-left:auto;font-size:11px;color:var(--muted);font-variant-numeric:tabular-nums;"))
  setTextContent(seed, cstring("seed " & $v.seed))
  appendChild(v.bar, seed)

  v.root.appendChild(v.bar)

proc renderCommandBar(v: DesktopView) =
  let bar = createEl("div")
  setAttr(bar, "style", cstring(
    "position:absolute;left:0;right:0;bottom:0;height:30px;display:flex;align-items:center;" &
    "gap:8px;padding:0 12px;background:var(--surface);border-top:2px solid var(--muted);"))
  let prompt = createEl("span")
  setAttr(prompt, "style", cstring("font-size:11px;color:var(--primary);font-family:var(--title-font);"))
  setTextContent(prompt, ">")
  appendChild(bar, prompt)
  let cmd = createEl("input")
  setAttr(cmd, "id", "cmd-input")
  setAttr(cmd, "placeholder", "type a command  (d=dice  e=export  arrows=move focus)")
  setAttr(cmd, "style", cstring(
    "flex:1;border:none;background:transparent;font-size:13px;color:var(--text);" &
    "font-family:var(--body-font);outline:none;"))
  appendChild(bar, cmd)
  v.root.appendChild(bar)

# --- public API -------------------------------------------------------------

proc newDesktopView*(paneIds: seq[string]; seed: uint64; rootId = "root"): DesktopView =
  let layout = shuffle(seedRng(seed), paneIds)
  result = DesktopView(layout: layout, seed: seed, paneIds: paneIds,
    root: getById(cstring(rootId)), desktop: newDesktop(layout), preview: pmDesktop)
  result.desktop.updateRects(solve(layout, screenRect(result)))
  render(result)
  let v = result
  addResizeListener(proc() = render(v))

# --- JS boot hook -----------------------------------------------------------
#
# The IR app owns #root in the main build (app.nim); the Surface desktop is a separate
# surface booted from surface.html via this hook — the same window.__* pattern app.nim
# uses. Keeps the desktop self-contained and previewable in isolation.
var view: DesktopView

proc bootDesktop(paneIdsJson: cstring; seed: uint64) {.exportc.} =
  let ids = parseJson($paneIdsJson)
  var paneIds: seq[string] = @[]
  for e in ids.elems: paneIds.add e.getStr
  view = newDesktopView(paneIds, seed)

proc bootDesktopDefault() {.exportc.} =
  ## Boot the demo desktop (six sample panes, fixed seed) — what surface.html calls.
  view = newDesktopView(@["editor", "preview", "outline", "assets", "inspect", "console"], 1'u64)
