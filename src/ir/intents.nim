## Intent dispatch (§3.7) — the runtime's side of the capability surface.
##
## An intent is a named, typed entry point: the thing a Siri phrase, a widget, or a
## background automation actually calls. Dispatch validates the call against the intent's
## *declared* contract (never against the shape of the arguments it happens to receive),
## binds the arguments into scope as `$params.<name>`, and hands the action list to the same
## interpreter a button tap uses. That sameness is the point: an external caller mutates the
## one store the UI renders from, so the screen updates with no renderer involvement at all.
##
## Pure and platform-agnostic (effects stay injected), so it compiles on both backends.

import std/[json, tables]
import ./types
import ./state
import ./actions

type
  IntentError* = object of CatchableError
    ## A bad *call*, reported the way a bad document is: with the JSON path of the offending
    ## part of the contract. Raised before any mutation, so a rejected call leaves no trace.
    path*: string

proc fail(path, msg: string) {.noreturn.} =
  var e = newException(IntentError, "at " & path & ": " & msg)
  e.path = path
  raise e

proc expected(pt: ParamType): string =
  case pt
  of ptString: "string"
  of ptInt: "int"
  of ptBool: "bool"

proc matches(n: JsonNode, pt: ParamType): bool =
  ## Exact: a stringly int is not an int. Coercion here would let a caller's sloppiness
  ## decide the type, which is precisely what declaring the type is for.
  case pt
  of ptString: n.kind == JString
  of ptInt: n.kind == JInt
  of ptBool: n.kind == JBool

proc checkArgs(intent: Intent, id: string, args: JsonNode): JsonNode =
  ## Validate the call against the declared params and return the scope-ready argument
  ## object. Every failure is pathed at the contract it violates.
  let base = "$.intents." & id
  let given = if args == nil: newJObject() else: args
  if given.kind != JObject:
    fail(base, "arguments must be a JSON object, got " & $given.kind)
  result = newJObject()
  for p in intent.params:
    let pp = base & ".params." & p.name
    if not given.hasKey(p.name):
      fail(pp, "missing argument '" & p.name & "' (declared " & expected(p.ptype) & ")")
    let v = given[p.name]
    if not matches(v, p.ptype):
      fail(pp, "argument '" & p.name & "' expected " & expected(p.ptype) &
        ", got " & $v.kind)
    result[p.name] = v
  for name in given.keys:
    var declared = false
    for p in intent.params:
      if p.name == name: declared = true; break
    if not declared:
      fail(base & ".params", "extra argument '" & name & "' is not a declared param")

proc runIntent*(ir: IR, store: Store, id: string, args: JsonNode, fx: Effects) =
  ## Execute intent `id` with `args`. Raises IntentError (before mutating) on an unknown id
  ## or a call that does not satisfy the declared params.
  if not ir.intents.hasKey(id):
    fail("$.intents", "unknown intent '" & id & "'")
  let intent = ir.intents[id]
  let scope = Scope(params: checkArgs(intent, id, args))
  runActions(store, scope, intent.run, fx)
