## Anthropic (Claude) transport for the generation loop (§M4, refactored §M5.a). Native
## target. The accept/repair MECHANISM lives in `gen/core`; this module only knows how one
## attempt calls Claude via tool-use structured output (`input_schema` = ir.schema.json)
## and how a repair turn is threaded back as a `tool_result`.

import std/[json, strutils]
import ./core
export core

const
  apiUrl* = "https://api.anthropic.com/v1/messages"
  model* = "claude-opus-4-8"
  anthropicVersion = "2023-06-01"

proc toolSchema*(): JsonNode =
  ## The IR schema as an Anthropic tool input_schema (drop JSON Schema meta keys).
  result = parseJson(irSchemaJson)
  if result.hasKey("$schema"): result.delete("$schema")
  if result.hasKey("$id"): result.delete("$id")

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

  proc generateApp*(apiKey, prompt, context, logFile: string,
                    events: EventFn = nil): GenOutcome {.gcsafe.} =
    ## Full generate + one repair round-trip via Claude. `context` is the parent version's IR
    ## on a `morph` edit, "" on a `new` one (§M6.c). Logs every attempt to `logFile` and
    ## announces each one on `events`. (No truncation branch: a `max_tokens` stop yields no
    ## `tool_use` block at all, which the loop already reports as "no IR object was produced"
    ## and repairs without replaying anything.)
    var messages = newJArray()
    if context.len > 0:
      messages.add %*{"role": "user", "content":
        "This app is currently running. Here is its IR document:\n\n" & context &
        "\n\nReshape it to satisfy the next request. Keep the state keys that still apply, " &
        "so the user's data survives the change."}
    messages.add %*{"role": "user",
                    "content": "Build an app for this request:\n\n" & prompt}
    var lastCandidate: JsonNode = nil
    var lastToolId = ""
    proc attempt(repairErr: string): AttemptResult =
      if repairErr.len > 0 and lastCandidate != nil and lastToolId.len > 0:
        # repair turn: hand the pathed error back and ask for a corrected emit_ir
        messages.add %*{"role": "assistant", "content": [
          {"type": "tool_use", "id": lastToolId, "name": "emit_ir", "input": lastCandidate}]}
        messages.add %*{"role": "user", "content": [
          {"type": "tool_result", "tool_use_id": lastToolId, "is_error": true,
           "content": "The IR failed validation: " & repairErr &
             "\nFix exactly that and re-emit the full corrected document via emit_ir."}]}
      try:
        let resp = callClaude(apiKey, messages)
        let (id, input) = extractToolUse(resp)
        lastToolId = id
        lastCandidate = input
        (input, "")
      except CatchableError as e:
        (nil.JsonNode, e.msg)
    runGenLoop(prompt, logFile, "anthropic", model, attempt, events)
