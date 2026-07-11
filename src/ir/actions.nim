## Action interpreter (§3.4).
##
## `navigate` and `alert` are injected as effects so the core stays platform-free:
## the DOM renderer supplies real navigation/alert; tests supply spies.

import std/[json, tables]
import ./types
import ./state
import ./paths

type
  Effects* = object
    navigate*: proc(screen: string) {.closure.}
    alert*: proc(message: string) {.closure.}

proc resolveBindable*(store: Store, scope: Scope, b: Bindable): JsonNode =
  case b.kind
  of bkLiteral: b.lit
  of bkBind: getPath(store, parsePath(b.path), scope)
  of bkCopy:
    if store.voice.hasKey(b.key): %store.voice[b.key] else: %b.key

proc resolveString*(store: Store, scope: Scope, b: Bindable): string =
  asDisplayString(resolveBindable(store, scope, b))

proc runAction(store: Store, scope: Scope, a: Action, fx: Effects) =
  case a.kind
  of akSet:
    store.setPath(a.setPath, scope, resolveBindable(store, scope, a.setValue))
  of akToggle:
    store.togglePath(a.togglePath, scope)
  of akAppend:
    store.appendPath(a.appendPath, scope, resolveBindable(store, scope, a.appendValue))
  of akRemoveAt:
    let idxNode = resolveBindable(store, scope, a.removeIndex)
    if idxNode.kind != JInt:
      raise newException(StateError, "removeAt index did not resolve to an integer")
    store.removeAtPath(a.removePath, scope, idxNode.getInt)
  of akNavigate:
    if fx.navigate != nil: fx.navigate(a.screen)
  of akAlert:
    if fx.alert != nil: fx.alert(resolveString(store, scope, a.message))

proc runActions*(store: Store, scope: Scope, actions: seq[Action], fx: Effects) =
  ## Execute an action sequence in order, then commit once (recompute derived + notify).
  for a in actions:
    runAction(store, scope, a, fx)
  store.commit()

proc evalCondition*(store: Store, scope: Scope, c: Condition): bool =
  ## Evaluate a `conditional` node's condition against the current scope/store.
  let lhs = getPath(store, parsePath(c.path), scope)
  case c.op
  of opTruthy, opFalsy: compareOp(lhs, c.op, newJNull())
  else:
    let rhs = resolveBindable(store, scope, c.value)
    compareOp(lhs, c.op, rhs)
