## Generation-provider selection (§M5.a). Native target.
##
## Chooses between the Cerebras (demo default) and Anthropic transports and hands the
## caller a uniform `(name, model, key, call)` handle. `call` is the provider's full
## generate+repair entry point; both share the mechanism in `gen/core`.

import std/[os, strutils]
import ./core
import ./client as anthropic
import ./cerebras
export core

type
  GenFn* = proc(apiKey, prompt, context, logFile: string,
                events: EventFn): GenOutcome {.nimcall, gcsafe.}
    ## `context`: the parent version's IR on a `morph`, "" on a `new` — the *produce* half of
    ## an edit mode. `events`: the generation event stream (nil for a silent, headless run).
    ##
    ## `gcsafe` is load-bearing, not decoration: the shell runs this on a worker thread, so a
    ## transport that reached for shared mutable state would be a data race. The type forbids
    ## it — a provider may read its environment and its arguments, and nothing else. (The one
    ## global a transport does touch is `httpclient`'s lazily-created default SSL context; the
    ## shell primes it on the main thread before any worker exists — see `shell/main.nim`.)

  Provider* = object
    name*: string   ## "cerebras" | "anthropic" | "none"
    model*: string
    key*: string    ## the resolved API key ("" when no provider is available)
    call*: GenFn

proc cerebrasProvider(): Provider =
  Provider(name: "cerebras", model: cerebras.modelName(),
           key: getEnv("CEREBRAS_API_KEY"), call: cerebras.generateApp)

proc anthropicProvider(): Provider =
  Provider(name: "anthropic", model: anthropic.model,
           key: getEnv("ANTHROPIC_API_KEY"), call: anthropic.generateApp)

proc resolveProvider*(): Provider =
  ## Honor IR_GEN_PROVIDER (cerebras|anthropic); otherwise auto — Cerebras if its key is
  ## set, else Anthropic if its key is set, else "none" (a graceful no-op with key == "").
  case getEnv("IR_GEN_PROVIDER").strip().toLowerAscii()
  of "cerebras": cerebrasProvider()
  of "anthropic": anthropicProvider()
  of "":
    if getEnv("CEREBRAS_API_KEY").len > 0: cerebrasProvider()
    elif getEnv("ANTHROPIC_API_KEY").len > 0: anthropicProvider()
    else: Provider(name: "none", model: "", key: "", call: nil)
  else: Provider(name: "none", model: "", key: "", call: nil)
