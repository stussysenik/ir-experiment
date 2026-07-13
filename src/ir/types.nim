## IR v0 typed representation (§3 of SPEC.md).
##
## Pure and platform-agnostic: object variants mirroring the IR, no I/O.
## `std/json` is a data library (string <-> JsonNode); importing it introduces no
## platform dependency, so the core compiles on both the C and JS backends.

import std/[json, tables]

type
  Op* = enum
    opEq = "eq"
    opNeq = "neq"
    opGt = "gt"
    opLt = "lt"
    opTruthy = "truthy"
    opFalsy = "falsy"

  BindKind* = enum
    bkLiteral, bkBind, bkCopy

  Bindable* = object
    ## A scalar slot: a literal JSON value, a state `$bind` path, or a theme `$copy` key.
    case kind*: BindKind
    of bkLiteral: lit*: JsonNode
    of bkBind: path*: string
    of bkCopy: key*: string

  Condition* = object
    path*: string
    op*: Op
    value*: Bindable ## unused for truthy/falsy

  ActionKind* = enum
    akSet = "set"
    akToggle = "toggle"
    akAppend = "append"
    akRemoveAt = "removeAt"
    akNavigate = "navigate"
    akAlert = "alert"

  Action* = object
    case kind*: ActionKind
    of akSet:
      setPath*: string
      setValue*: Bindable
    of akToggle:
      togglePath*: string
    of akAppend:
      appendPath*: string
      appendValue*: Bindable
    of akRemoveAt:
      removePath*: string
      removeIndex*: Bindable
    of akNavigate:
      screen*: string
    of akAlert:
      message*: Bindable

  Direction* = enum
    dirVertical = "vertical"
    dirHorizontal = "horizontal"

  TextVariant* = enum
    tvNone = ""
    tvTitle = "title"
    tvBody = "body"
    tvCaption = "caption"
    tvWhimsy = "whimsy"

  NodeKind* = enum
    nkStack = "stack"
    nkGrid = "grid"
    nkText = "text"
    nkImage = "image"
    nkButton = "button"
    nkInput = "input"
    nkList = "list"
    nkConditional = "conditional"
    nkSpacer = "spacer"

  Node* = ref object
    id*: string
    styleHints*: seq[string]
    case kind*: NodeKind
    of nkStack:
      direction*: Direction
      gap*: string
      align*: string
      children*: seq[Node]
    of nkGrid:
      columns*: int
      gridGap*: string
      gridChildren*: seq[Node]
    of nkText:
      value*: Bindable
      variant*: TextVariant
    of nkImage:
      src*: Bindable
      alt*: Bindable
    of nkButton:
      label*: Bindable
      onTap*: seq[Action]
    of nkInput:
      bindPath*: string
      placeholder*: string
    of nkList:
      source*: string
      item*: Node
    of nkConditional:
      cond*: Condition
      thenNode*: Node
      elseNode*: Node ## nil when absent
    of nkSpacer:
      size*: string

  Screen* = object
    id*: string
    root*: Node

  Derived* = object
    fromPath*: string
    hasWhere*: bool
    where*: Condition
    flatMap*: string ## "" when absent
    groupBy*: string ## "" when absent

  Theme* = object
    voice*: Table[string, string]
    node*: JsonNode ## the original theme object, used to emit CSS custom properties

  ParamType* = enum
    ptString = "string"
    ptInt = "int"
    ptBool = "bool"

  IntentParam* = object
    ## One declared argument of an intent. The type is *declared*, never inferred from a
    ## sample value: it is the contract both the runtime's arg-check and the Swift emitter's
    ## `@Parameter` read, and inference would put a guess where a contract belongs.
    name*: string
    ptype*: ParamType

  Intent* = object
    ## A named, addressable entry point into the app: the unit of capability an external
    ## system (Siri, a widget, an automation) can call. `params` keeps declaration order,
    ## so emitted code is a deterministic function of the document.
    title*: string
    params*: seq[IntentParam]
    run*: seq[Action]

  IR* = object
    irVersion*: string
    metaName*: string
    metaId*: string
    theme*: Theme
    state*: JsonNode ## seed for the mutable store
    derived*: OrderedTable[string, Derived]
    intents*: OrderedTable[string, Intent]
    screens*: seq[Screen]
    entry*: string

# --- Bindable constructors -------------------------------------------------

proc litBindable*(n: JsonNode): Bindable = Bindable(kind: bkLiteral, lit: n)
proc bindBindable*(p: string): Bindable = Bindable(kind: bkBind, path: p)
proc copyBindable*(k: string): Bindable = Bindable(kind: bkCopy, key: k)

proc screenById*(ir: IR, id: string): int =
  ## Index of the screen with `id`, or -1.
  for i, s in ir.screens:
    if s.id == id: return i
  -1
