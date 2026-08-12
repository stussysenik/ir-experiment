## The Surface compositor's layout tree (pure, platform-agnostic — both backends).
##
## The screen is a tree of Surfaces (windows). A Layout is the purely-declarative
## description; `solve` is the total function that turns a Layout + a screen Rect into
## concrete Rect per surface id. Split / Stack / Float are the only layout ops — the same
## primitive set every tiling WM uses, but WYSIWYG and mouse-optional. Because solve() is
## pure, it is unit-tested on both the C and JS backends with golden rects.

import std/[tables, json, sequtils]
import ./rng

type
  Dir* = enum
    ## Axis a `Split` divides.
    horizontal, vertical

  SurfaceId* = string

  LayoutKind* = enum
    lkLeaf, lkSplit, lkFloat

  Layout* = ref object
    case kind*: LayoutKind
    of lkLeaf:
      id*: SurfaceId
    of lkSplit:
      dir*: Dir
      ratio*: float            # fraction given to the first child (0..1)
      first*, second*: Layout
    of lkFloat:
      fid*: SurfaceId
      z*: int
      anchorBottom*: bool      # v0: the only float is the command bar, pinned to bottom
      height*: int             # fixed height in px for a bottom-anchored float

  Rect* = object
    x*, y*, w*, h*: int

proc cx*(r: Rect): int = r.x + r.w div 2
proc cy*(r: Rect): int = r.y + r.h div 2

proc rect*(x, y, w, h: int): Rect =
  Rect(x: x, y: y, w: w, h: h)

proc solve*(root: Layout, screen: Rect): Table[SurfaceId, Rect] =
  ## Total function: Layout + screen -> concrete rect per leaf. Floats are excluded
  ## here (they overlay); see `solveFloats`.
  proc rec(lo: Layout, r: Rect; acc: var Table[SurfaceId, Rect]) =
    case lo.kind
    of lkLeaf:
      acc[lo.id] = r
    of lkSplit:
      if lo.dir == vertical:
        let split = (r.h.float * lo.ratio).int.clamp(0, r.h)
        rec(lo.first, Rect(x: r.x, y: r.y, w: r.w, h: split), acc)
        rec(lo.second, Rect(x: r.x, y: r.y + split, w: r.w, h: r.h - split), acc)
      else:
        let split = (r.w.float * lo.ratio).int.clamp(0, r.w)
        rec(lo.first, Rect(x: r.x, y: r.y, w: split, h: r.h), acc)
        rec(lo.second, Rect(x: r.x + split, y: r.y, w: r.w - split, h: r.h), acc)
    of lkFloat:
      discard  # floats overlay; handled by solveFloats
  rec(root, screen, result)

proc collectFloats*(root: Layout): seq[Layout] =
  ## Gather float nodes (v0: the command bar) so the renderer can overlay them last.
  proc rec(lo: Layout; acc: var seq[Layout]) =
    case lo.kind
    of lkLeaf: discard
    of lkSplit: rec(lo.first, acc); rec(lo.second, acc)
    of lkFloat: acc.add lo
  rec(root, result)

proc solveFloats*(root: Layout, screen: Rect): Table[SurfaceId, Rect] =
  ## v0: every float is bottom-anchored with a fixed height, full screen width.
  for f in collectFloats(root):
    result[f.fid] = Rect(x: screen.x, y: screen.y + screen.h - f.height,
                         w: screen.w, h: f.height)

# --- builders ---------------------------------------------------------------

proc leaf*(id: SurfaceId): Layout =
  Layout(kind: lkLeaf, id: id)

proc split*(dir: Dir; ratio: float; a, b: Layout): Layout =
  Layout(kind: lkSplit, dir: dir, ratio: ratio.clamp(0.05, 0.95), first: a, second: b)

proc hsplit*(ratio: float; a, b: Layout): Layout =
  split(horizontal, ratio, a, b)

proc vsplit*(ratio: float; a, b: Layout): Layout =
  split(vertical, ratio, a, b)

proc floatBottom*(id: SurfaceId; height: int; z = 100): Layout =
  Layout(kind: lkFloat, fid: id, z: z, anchorBottom: true, height: height)

proc surfaceIds*(root: Layout): seq[SurfaceId] =
  case root.kind
  of lkLeaf: result.add root.id
  of lkSplit: result.add surfaceIds(root.first); result.add surfaceIds(root.second)
  of lkFloat: result.add root.fid

# --- serialization (powers export + the shuffler's save/load) ---------------

proc toJson*(root: Layout): JsonNode =
  ## Encode a layout tree as JSON so it can be exported, stored, and replayed.
  case root.kind
  of lkLeaf:
    result = %*{"t": "leaf", "id": root.id}
  of lkSplit:
    result = %*{"t": "split", "dir": (if root.dir == horizontal: "h" else: "v"),
                "ratio": root.ratio,
                "a": root.first.toJson, "b": root.second.toJson}
  of lkFloat:
    result = %*{"t": "float", "id": root.fid, "z": root.z, "h": root.height}

proc parseLayout*(node: JsonNode): Layout =
  ## Decode a layout tree from `toJson` output. Raises on malformed input.
  case node{"t"}.getStr
  of "leaf":
    leaf(node{"id"}.getStr)
  of "split":
    split((if node{"dir"}.getStr == "h": horizontal else: vertical),
          node{"ratio"}.getFloat,
          parseLayout(node{"a"}), parseLayout(node{"b"}))
  of "float":
    floatBottom(node{"id"}.getStr, node{"h"}.getInt, node{"z"}.getInt)
  else:
    raise newException(ValueError, "unknown layout node: " & node{"t"}.getStr)

# --- random layout generator (the dice) -------------------------------------

proc shuffle*(r: Rng; ids: seq[string]): Layout =
  ## Build a random tiling layout over `ids`. Recursively splits the pane list in a
  ## random direction at a random ratio until one pane remains. Deterministic for a
  ## seed, so a seed reproduces a layout exactly.
  if ids.len == 0: return leaf("empty")
  if ids.len == 1: return leaf(ids[0])
  let dir = if randBool(r): horizontal else: vertical
  # ratio in [0.2, 0.8] so no pane ever gets squeezed to a sliver
  let ratio = 0.2 + randFloat(r) * 0.6
  let splitAt = randInt(r, 1, ids.len - 1)
  split(dir, ratio, shuffle(r, ids[0 ..< splitAt].toSeq), shuffle(r, ids[splitAt ..< ids.len].toSeq))
