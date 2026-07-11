## Claude API structured-output client + repair loop (§M4). Native target.
##
## Pipeline: prompt -> generate (tool-use, input_schema = ir.schema.json) -> parse with
## ir/parse -> on failure, one repair round-trip with the pathed errors -> outcome.
## `validateCandidate` is a pure function (no network) so the repair MECHANISM is unit-
## testable offline; only the HTTP call itself needs a key.

import std/[json, strutils, times]
import ../ir/parse

const
  apiUrl* = "https://api.anthropic.com/v1/messages"
  model* = "claude-opus-4-8"
  anthropicVersion = "2023-06-01"
  maxAttempts* = 2

const irSchemaJson* = staticRead("../../schema/ir.schema.json")

const systemPrompt* = """
You generate v0 IR documents describing small apps, via the `emit_ir` tool. The IR is a
closed language — obey the tool's input_schema exactly:
- Top level: irVersion "0.1", meta{name,id}, theme, state (object), optional derived,
  screens (>=1, each {id, root:Node}), entry (an existing screen id).
- Nodes (closed set): stack, grid, text, image, button, input, list, conditional, spacer.
- Bindings: {"$bind":"state.path"} reads state (paths use dot/bracket, e.g. items[2].done;
  inside a list item template use $item and $index). {"$copy":"voiceKey"} reads theme.voice.
- Actions (closed set): set, toggle, append, removeAt, navigate, alert.
- derived: {from, where?, flatMap?, groupBy?} over ONE state array; read-only.
- theme has palette, typography, shape, motion, voice — give it real taste.
Every path root must exist in state or derived; every navigate target must be a real
screen; never write to a derived path. Make a genuinely usable, multi-screen little app.
"""

type
  GenOutcome* = object
    prompt*: string
    valid*: bool
    attempts*: int
    errorPaths*: seq[string]
    ir*: JsonNode ## the accepted IR, or nil

proc toolSchema*(): JsonNode =
  ## The IR schema as an Anthropic tool input_schema (drop JSON Schema meta keys).
  result = parseJson(irSchemaJson)
  if result.hasKey("$schema"): result.delete("$schema")
  if result.hasKey("$id"): result.delete("$id")

proc validateCandidate*(irJson: JsonNode): tuple[valid: bool, err: string] =
  ## Pure validation: run the same strict parser the runtime uses. No network.
  if irJson == nil or irJson.kind != JObject:
    return (false, "no IR object was produced")
  try:
    discard parseIR(irJson)
    (true, "")
  except IrError as e:
    (false, e.msg)

# --- logging ---------------------------------------------------------------

proc logAttempt(logFile: string, rec: JsonNode) =
  if logFile.len == 0: return
  let f = open(logFile, fmAppend)
  defer: f.close()
  f.writeLine($rec)

# --- HTTP (only compiled/exercised on the native path with -d:ssl) ---------

when not defined(js):
  import std/httpclient

  proc extractToolUse(resp: JsonNode): tuple[id: string, input: JsonNode] =
    if resp.hasKey("content") and resp["content"].kind == JArray:
      for i in 0 ..< resp["content"].len:
        let blk = resp["content"][i]
        if blk{"type"}.getStr == "tool_use" and blk{"name"}.getStr == "emit_ir":
          return (blk{"id"}.getStr, blk{"input"})
    ("", nil)

  proc callClaude(apiKey: string, messages: JsonNode): JsonNode =
    var client = newHttpClient(timeout = 120_000)
    defer: client.close()
    client.headers = newHttpHeaders({
      "x-api-key": apiKey,
      "anthropic-version": anthropicVersion,
      "content-type": "application/json"})
    let body = %*{
      "model": model,
      "max_tokens": 8192,
      "system": systemPrompt,
      "tools": [ {"name": "emit_ir",
                  "description": "Emit one complete IR v0 document for the requested app.",
                  "input_schema": toolSchema()} ],
      "tool_choice": {"type": "tool", "name": "emit_ir"},
      "messages": messages}
    parseJson(client.postContent(apiUrl, $body))

  proc generateApp*(apiKey, prompt: string, logFile = ""): GenOutcome =
    ## Full generate + one repair round-trip. Logs every attempt to `logFile`.
    result.prompt = prompt
    var messages = %*[ {"role": "user",
      "content": "Build an app for this request:\n\n" & prompt} ]
    for attempt in 1 .. maxAttempts:
      result.attempts = attempt
      var candidate: JsonNode = nil
      var toolId = ""
      var transportErr = ""
      try:
        let resp = callClaude(apiKey, messages)
        let (id, input) = extractToolUse(resp)
        toolId = id
        candidate = input
      except CatchableError as e:
        transportErr = e.msg

      let (ok, err) = (if transportErr.len > 0: (false, "transport: " & transportErr)
                       else: validateCandidate(candidate))
      logAttempt(logFile, %*{
        "ts": now().format("yyyy-MM-dd'T'HH:mm:ss"),
        "prompt": prompt, "attempt": attempt, "valid": ok,
        "error": (if ok: "" else: err)})
      if ok:
        result.valid = true
        result.ir = candidate
        return
      result.errorPaths.add err
      if attempt < maxAttempts and candidate != nil and toolId.len > 0:
        # repair turn: hand the pathed errors back and ask for a corrected emit_ir
        messages.add %*{"role": "assistant", "content": [
          {"type": "tool_use", "id": toolId, "name": "emit_ir", "input": candidate}]}
        messages.add %*{"role": "user", "content": [
          {"type": "tool_result", "tool_use_id": toolId, "is_error": true,
           "content": "The IR failed validation: " & err &
             "\nFix exactly that and re-emit the full corrected document via emit_ir."}]}
    return
