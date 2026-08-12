## Surface focus model + command registry (pure, platform-agnostic — both backends).
##
## A Surface is one window on the screen. Exactly one surface has focus at a time; focus
## moves by shortcut, command, or (in the web build) click. The focus stack powers "return
## to where I was" (Esc pops). The command registry is the Pico-8-style chord layer: a global
## leader + a key dispatches a command; the command palette (`C-S-p`) lists every command so
## nothing is ever unreachable by keyboard.
##
## This module holds only data + pure dispatch. The actual command *handlers* (which touch
## the store, the DOM, navigation) live in the web build and are registered at boot — so the
## core stays render-backend-free and unit-testable.

import std/[tables, strutils, algorithm]
import ./layout

type
  CommandId* = string

  Command* = object
    id*: CommandId
    help*: string
    chords*: seq[string]        # global keys that fire this command (e.g. "w", "S-p")
    run*: proc() {.gcsafe, closure.}   # invoked on dispatch; registered by the backend

  Surface* = ref object
    id*: SurfaceId
    title*: string
    ## `focusKeys` are the per-surface keymap supplied by the cart that owns this surface
    ## when it holds focus. Global chords always win; per-surface keys fill the rest.
    focusKeys*: Table[string, CommandId]

  Desktop* = ref object
    layout*: Layout
    surfaces*: Table[SurfaceId, Surface]
    focusStack*: seq[SurfaceId]   # head = current focus
    commands*: Table[CommandId, Command]
    chordIndex*: Table[string, CommandId]   # "w" -> command id
    leaderActive*: bool
    lastRects*: Table[SurfaceId, Rect]   # resolved each frame by the renderer

proc surfaceById*(d: Desktop; id: SurfaceId): Surface =
  d.surfaces.getOrDefault(id)

proc focused*(d: Desktop): SurfaceId =
  if d.focusStack.len > 0: d.focusStack[^1] else: ""

proc pushFocus*(d: Desktop; id: SurfaceId) =
  if id == d.focused: return
  d.focusStack.add id

proc popFocus*(d: Desktop): SurfaceId =
  ## Pop the focus stack, returning the surface now focused (the new head). Returns "" if
  ## the stack had nothing to pop.
  if d.focusStack.len > 1:
    discard d.focusStack.pop
  if d.focusStack.len > 0: d.focusStack[^1] else: ""

proc setFocus*(d: Desktop; id: SurfaceId) =
  ## Replace the current focus (no stack push) — used by commands that jump.
  if d.focused == id: return
  if d.focusStack.len > 0:
    d.focusStack[^1] = id
  else:
    d.focusStack.add id

proc focusInDirection*(d: Desktop; dir: Dir): SurfaceId =
  ## Move focus to the geometrically nearest surface in `dir` (tiling-WM directional nav).
  ## horizontal = left/right neighbor; vertical = up/down neighbor. Uses rects the
  ## renderer resolved last frame. Returns the new focused id (unchanged if no neighbor).
  let ids = d.layout.surfaceIds
  let cur = d.focused
  if cur == "" or ids.len < 2: return cur
  let here = d.lastRects.getOrDefault(cur)
  var best = cur
  var bestScore = high(int)
  for id in ids:
    if id == cur: continue
    let r = d.lastRects.getOrDefault(id)
    var score: int
    case dir
    of horizontal:
      # must be horizontally separated; distance along x, penalty along y
      let dx = r.cx - here.cx
      if dx == 0: continue
      score = abs(dx) + abs(r.cy - here.cy) * 4
      if dx < 0: score += 1000000  # wrong side is heavily penalized, not excluded
    of vertical:
      let dy = r.cy - here.cy
      if dy == 0: continue
      score = abs(dy) + abs(r.cx - here.cx) * 4
      if dy < 0: score += 1000000
    if score < bestScore:
      bestScore = score
      best = id
  if best != cur: d.setFocus(best)
  best

proc newDesktop*(layout: Layout): Desktop =
  result = Desktop(layout: layout, focusStack: @[])
  for id in layout.surfaceIds:
    result.surfaces[id] = Surface(id: id, title: id, focusKeys: initTable[string, CommandId]())

# --- commands ---------------------------------------------------------------

proc register*(d: Desktop; c: Command) =
  d.commands[c.id] = c
  for ch in c.chords:
    d.chordIndex[ch] = c.id

proc registerFocusKey*(d: Desktop; surface: SurfaceId; chord: string; cmd: CommandId) =
  if d.surfaces.hasKey(surface):
    d.surfaces[surface].focusKeys[chord] = cmd

proc dispatch*(d: Desktop; chord: string): bool =
  ## Fire the command bound to `chord`. Global chords win; if none, the focused surface's
  ## per-surface keymap is consulted. Returns true if a command ran.
  if d.chordIndex.hasKey(chord):
    let c = d.commands[d.chordIndex[chord]]
    if c.run != nil: c.run()
    return true
  let f = d.focused
  if f != "" and d.surfaces[f].focusKeys.hasKey(chord):
    let cid = d.surfaces[f].focusKeys[chord]
    if d.commands.hasKey(cid):
      let c = d.commands[cid]
      if c.run != nil: c.run()
      return true
  false

# --- palette ----------------------------------------------------------------

type
  PaletteEntry* = object
    id*: CommandId
    help*: string
    chord*: string

proc palette*(d: Desktop; filter = ""): seq[PaletteEntry] =
  ## All commands, optionally substring-filtered by help text (the command palette).
  var seen = initTable[CommandId, bool]()
  for id, c in d.commands:
    if seen.hasKey(id): continue
    seen[id] = true
    let match = filter.len == 0 or c.help.toLowerAscii.contains(filter.toLowerAscii)
    if not match: continue
    var ch = ""
    if c.chords.len > 0: ch = c.chords[0]
    result.add(PaletteEntry(id: id, help: c.help, chord: ch))
  sort(result, proc(a, b: PaletteEntry): int = cmp(a.help, b.help))

# --- lastRects hook ---------------------------------------------------------

proc updateRects*(d: Desktop; rects: Table[SurfaceId, Rect]) {.inline.} =
  d.lastRects = rects
