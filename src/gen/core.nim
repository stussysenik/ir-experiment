## Provider-agnostic generation core (§M5.a). Native target.
##
## Holds everything that decides *what a good generation is* and *how the ≤2-attempt
## repair loop runs* — independent of which model/transport produced a candidate. A
## provider supplies a single `AttemptFn` (how one attempt calls a model and threads its
## own repair turns); `runGenLoop` owns validation, logging, and the accept/repair
## decision. `validateCandidate` is pure (no network) so the mechanism is unit-testable
## offline; only the HTTP call inside a provider needs a key.

import std/[json, times, monotimes, strutils]
import ../ir/parse

const
  maxAttempts* = 2

  truncErr* = "output truncated at max_tokens"
    ## The one transport error the repair turn must handle specially: a body cut off at the
    ## token limit is not *wrong*, it is *unfinished*. Replaying it teaches the model to
    ## re-emit the same oversized document (observed: two attempts, both `} expected`).

const irSchemaJson* = staticRead("../../schema/ir.schema.json")

const systemPrompt* = """
You generate v0 IR documents describing small apps. Respond with a single JSON object and
nothing else — no prose, no markdown fences. The IR is a CLOSED language: use only the
fields and vocabulary below. Do not invent fields, and do not use MongoDB/JSONLogic-style
operators (no "$eq", "$gt", "$expr", "$and", etc.).

Top level: {"irVersion":"0.1", "meta":{"name","id"}, "theme":{...}, "state":{object},
"derived":{optional}, "screens":[{"id","root":Node}], "entry":"<an existing screen id>"}.

Node "type" is exactly one of: stack, grid, text, image, button, input, list, conditional,
spacer. Any node may add "id" and "styleHints":[strings] — use styleHints for styling;
there is NO "style" field. Fields per type (no others):
- stack: {"direction":"vertical"|"horizontal","children":[Node],"gap"?,"align"?}  (direction is REQUIRED)
- grid: {"columns":int,"children":[Node],"gap"?}
- text: {"value":Bindable,"variant"?:"title"|"body"|"caption"|"whimsy"}
- image: {"src":Bindable,"alt":Bindable}
- button: {"label":Bindable,"onTap":[Action]}   (handler is onTap — never onPress/onClick)
- input: {"bind":"state.path","placeholder"?}
- list: {"source":"<state path or derived name>","item":Node}   (source is a STRING; inside item use $item.field and $index)
- conditional: {"if":Condition,"then":Node,"else"?:Node}
- spacer: {"size"?}

Bindable = a literal (string/number/bool), or {"$bind":"state.path"} to read state, or
{"$copy":"voiceKey"} to read theme.voice. Paths use dot/bracket: meals[2].name.

Condition and derived "where" are ALWAYS {"path":"field","op":OP,"value":V}. OP is exactly
one of: eq, neq, gt, lt, truthy, falsy (truthy/falsy omit "value"). Never use operator
objects like {"$eq":..}.

Action "do" is exactly one of: {"do":"set","path","value"}, {"do":"toggle","path"},
{"do":"append","path","value"}, {"do":"removeAt","path","index"},
{"do":"navigate","screen"}, {"do":"alert","message"}.

derived[name] = {"from":"<state array path>","where"?:Condition,"flatMap"?:"fieldName",
"groupBy"?:"fieldName"} — read-only; never write to a derived name.

theme = {"palette":{"bg","surface","primary","accent","text","muted"},"typography":
{"titleFont","bodyFont","scale"},"shape":{"radius","borderWidth"},"motion":{"transition"},
"voice":{string messages}} — give it real taste.

Every $bind / list source / condition path root must be a state key or derived name; every
navigate target and entry must be a real screen id. Make a genuinely usable, multi-screen
app. Follow this shape exactly:
{"irVersion":"0.1","meta":{"name":"Todos","id":"todos"},
 "theme":{"palette":{"bg":"#fff","surface":"#f4f4f4","primary":"#22bb66","accent":"#ee6633","text":"#111","muted":"#888"},
  "typography":{"titleFont":"Georgia","bodyFont":"system-ui","scale":1.0},
  "shape":{"radius":"8px","borderWidth":"1px"},"motion":{"transition":"150ms ease"},
  "voice":{"empty":"Nothing yet."}},
 "state":{"todos":[{"title":"Milk","done":false}]},
 "derived":{"pending":{"from":"todos","where":{"path":"done","op":"falsy"}}},
 "screens":[{"id":"main","root":{"type":"stack","direction":"vertical","gap":"8px","children":[
  {"type":"text","variant":"title","value":"Todos"},
  {"type":"list","source":"todos","item":{"type":"stack","direction":"horizontal","gap":"6px","children":[
   {"type":"text","value":{"$bind":"$item.title"}},
   {"type":"button","label":"toggle","onTap":[{"do":"toggle","path":"todos[$index].done"}]}]}}]}}],
 "entry":"main"}
"""

type
  GenOutcome* = object
    prompt*: string
    valid*: bool
    attempts*: int
    errorPaths*: seq[string]
    ir*: JsonNode ## the accepted IR, or nil

  AttemptResult* = tuple[candidate: JsonNode, transportErr: string]
    ## One model round-trip: the parsed candidate (or nil), plus a non-empty transport
    ## error string if the call/parse itself failed (as opposed to schema validation).

  AttemptFn* = proc(repairErr: string): AttemptResult {.closure, gcsafe.}
    ## Runs one attempt. `repairErr` is "" on the first call; on later calls it carries the
    ## prior attempt's pathed validation error so the provider can append a repair turn to
    ## its own (provider-specific) message history before calling the model again.

  EventFn* = proc(ev: JsonNode) {.closure, gcsafe.}
    ## Sink for the generation event stream (§M6.b): one vocabulary feeding the status line,
    ## the activity panel, and the log. Nil-safe — pass nothing and generation is silent.
    ## `attemptStart` / `attemptResult` / `accepted` / `failed` come from the loop below;
    ## transports add `rateLimited` for waits the user would otherwise experience as a hang.

proc emit*(events: EventFn, ev: JsonNode) =
  if events != nil: events(ev)

proc isTruncation*(err: string): bool =
  ## True for the loop's own "transport: "-prefixed form as well as the bare message.
  truncErr in err

proc validateCandidate*(irJson: JsonNode): tuple[valid: bool, err: string] =
  ## Pure validation: run the same strict parser the runtime uses. No network.
  if irJson == nil or irJson.kind != JObject:
    return (false, "no IR object was produced")
  try:
    discard parseIR(irJson)
    (true, "")
  except IrError as e:
    (false, e.msg)

proc logAttempt*(logFile, provider, model, prompt: string, attempt: int,
                 ok: bool, err: string, ms: int) =
  if logFile.len == 0: return
  let rec = %*{
    "ts": now().format("yyyy-MM-dd'T'HH:mm:ss"),
    "provider": provider, "model": model,
    "prompt": prompt, "attempt": attempt, "valid": ok, "ms": ms,
    "error": (if ok: "" else: err)}
  let f = open(logFile, fmAppend)
  defer: f.close()
  f.writeLine($rec)

proc runGenLoop*(prompt, logFile, provider, model: string, attempt: AttemptFn,
                 events: EventFn = nil): GenOutcome {.gcsafe.} =
  ## The provider-agnostic ≤2-attempt generate + repair loop. Unchanged across providers:
  ## only `attempt` (how one round-trip calls a model) is swapped. Every decision it makes
  ## is announced on `events`, so the log, the status line and the activity panel are three
  ## views of one stream rather than three reimplementations of the loop's state.
  result.prompt = prompt
  var priorErr = ""
  for n in 1 .. maxAttempts:
    result.attempts = n
    events.emit(%*{"ev": "attemptStart", "attempt": n,
                   "provider": provider, "model": model})
    let started = getMonoTime()
    let (candidate, transportErr) = attempt(priorErr)
    let (ok, err) =
      if transportErr.len > 0: (false, "transport: " & transportErr)
      else: validateCandidate(candidate)
    let ms = (getMonoTime() - started).inMilliseconds.int
    logAttempt(logFile, provider, model, prompt, n, ok, err, ms)
    events.emit(%*{"ev": "attemptResult", "attempt": n, "valid": ok,
                   "ms": ms, "error": err})
    if ok:
      result.valid = true
      result.ir = candidate
      events.emit(%*{"ev": "accepted", "attempts": n})
      return
    result.errorPaths.add err
    priorErr = err
  events.emit(%*{"ev": "failed", "errors": %result.errorPaths})
  return
