## Path parsing for IR bindings and action targets (§3.1).
##
## Grammar (v0):
##   path    := root ( "." field | "[" index "]" )*
##   root    := "$item" | "$index" | NAME
##   index   := INT            -- a literal element index, e.g. meals[2]
##            | EXPR           -- a dynamic index (any non-integer bracket content),
##                               resolved as a binding path in the current scope and
##                               coerced to int, e.g. meals[selectedMeal], list[$index]
##
## Dynamic bracket indices are the one extension over the SPEC's original
## `meals[2].cooked` example: they let a "detail of the selected item" screen bind
## to `meals[selectedMeal]`. The bracket content, when not all-digits, is resolved
## exactly like a `$bind` root (state key, derived name, `$item`, or `$index`) and
## coerced to an int. This is the smallest primitive that solves the general
## "reference a selected element" problem without an expression language, so it lives
## in the spec rather than being faked in the app.

import std/strutils

type
  PathSegKind* = enum
    psField, psIndexLit, psIndexDyn

  PathSeg* = object
    case kind*: PathSegKind
    of psField: name*: string
    of psIndexLit: idx*: int
    of psIndexDyn: expr*: string

  ParsedPath* = object
    root*: string
    segs*: seq[PathSeg]

  PathParseError* = object of CatchableError

proc parsePath*(s: string): ParsedPath =
  ## Tokenize a path string. Raises PathParseError on malformed syntax.
  if s.len == 0:
    raise newException(PathParseError, "empty path")
  var i = 0
  # root: up to first '.' or '['
  var start = 0
  while i < s.len and s[i] != '.' and s[i] != '[':
    inc i
  result.root = s[start ..< i]
  if result.root.len == 0:
    raise newException(PathParseError, "path must not start with a separator: '" & s & "'")
  while i < s.len:
    if s[i] == '.':
      inc i
      start = i
      while i < s.len and s[i] != '.' and s[i] != '[':
        inc i
      let field = s[start ..< i]
      if field.len == 0:
        raise newException(PathParseError, "empty field after '.' in '" & s & "'")
      result.segs.add PathSeg(kind: psField, name: field)
    elif s[i] == '[':
      inc i
      start = i
      while i < s.len and s[i] != ']':
        inc i
      if i >= s.len:
        raise newException(PathParseError, "unterminated '[' in '" & s & "'")
      let inner = s[start ..< i]
      inc i # consume ']'
      if inner.len == 0:
        raise newException(PathParseError, "empty '[]' in '" & s & "'")
      var asInt: int
      if inner.allCharsInSet({'0'..'9'}) and inner.len > 0:
        asInt = parseInt(inner)
        result.segs.add PathSeg(kind: psIndexLit, idx: asInt)
      else:
        result.segs.add PathSeg(kind: psIndexDyn, expr: inner)
    else:
      raise newException(PathParseError, "unexpected char '" & $s[i] & "' in '" & s & "'")

proc isItemRoot*(root: string): bool = root == "$item"
proc isIndexRoot*(root: string): bool = root == "$index"
proc isScopeRoot*(root: string): bool = root.len > 0 and root[0] == '$'
