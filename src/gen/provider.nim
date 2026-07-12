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
  GenFn* = proc(apiKey, prompt, logFile: string, events: EventFn): GenOutcome {.nimcall.}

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
