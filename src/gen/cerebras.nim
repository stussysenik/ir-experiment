## Cerebras transport for the generation loop (§M5.a). Native target. OpenAI-compatible
## chat/completions in JSON mode.
##
## Why JSON mode, not `json_schema`: the IR schema is recursive ($defs/node self-references
## for nested layout); constrained json_schema decoders reject recursion. So we ask for a
## bare JSON object and let our own strict parser + repair loop (gen/core) enforce
## correctness — exactly the validate-and-repair design this repo was built around.

import std/[json, os, strutils]
import ./core
export core

const
  cerebrasUrl* = "https://api.cerebras.ai/v1/chat/completions"
  defaultModel* = "gpt-oss-120b"
  maxRateRetries = 6   ## Cerebras free tier is ~5 req/min; wait out 429s rather than failing.

proc modelName*(): string = getEnv("CEREBRAS_MODEL", defaultModel)

proc repairTurns*(repairErr, lastContent: string): JsonNode =
  ## The messages appended before a repair attempt — pure, so the repair *strategy* is
  ## testable without a key. Two distinct failures need two distinct turns:
  ##
  ## - Invalid IR: replay the model's own JSON, hand back the pathed error, ask for a fix.
  ## - Truncated IR: the body is unfinished, not wrong. Replaying it would re-teach the very
  ##   document that overran the limit, so we replay nothing and ask for a smaller one.
  result = newJArray()
  if repairErr.len == 0: return
  if isTruncation(repairErr):
    result.add %*{"role": "user", "content":
      "Your previous JSON was cut off at the token limit. Re-emit the complete app more " &
      "compactly: fewer sample items in state, same screens."}
    return
  if lastContent.len == 0: return
  result.add %*{"role": "assistant", "content": lastContent}
  result.add %*{"role": "user", "content":
    "The IR failed validation: " & repairErr &
    "\nFix the error specifically (remember: 'screens' is an array of objects [{\"id\":\"...\",\"root\":Node}], every path root must be a declared state key, and action values must be scalars or {$bind}/{$copy}). Re-emit the full corrected JSON object, nothing else."}

when not defined(js):
  import std/httpclient

  proc callCerebras(apiKey, model: string, messages: JsonNode,
                    events: EventFn): tuple[content, finish: string] =
    ## One chat completion; returns choices[0].message.content plus its finish_reason
    ## ("length" ⇒ the JSON is cut off). Transparently waits out 429 rate-limit responses
    ## (honoring Retry-After) so pacing never consumes a repair attempt — announcing each
    ## wait, since an unannounced multi-minute sleep is indistinguishable from a hang.
    ## Raises on any other non-2xx or a malformed body.
    var client = newHttpClient(timeout = 120_000)
    defer: client.close()
    client.headers = newHttpHeaders({
      "Authorization": "Bearer " & apiKey,
      "content-type": "application/json"})
    let body = $ %*{
      "model": model,
      "messages": messages,
      "response_format": {"type": "json_object"},
      "temperature": 0.2,
      "max_tokens": 32768}
      ## Observed, in order: 8192 truncated larger apps mid-JSON; 16384 still truncated a
      ## *morph* (§M6.c), which re-emits an already-grown document — and on a reasoning model
      ## the cap covers reasoning tokens as well as the JSON, so the effective room for output
      ## is well under the number. A truncation on the final attempt is simply a failure, so
      ## the ceiling has to be generous enough that repair, not luck, is what saves the run.
    var rateRetries = 0
    while true:
      let r = client.request(cerebrasUrl, HttpPost, body)
      let code = r.code.int
      if code == 429 and rateRetries < maxRateRetries:
        inc rateRetries
        var waitS = 15
        let ra = ($r.headers.getOrDefault("retry-after")).strip()
        if ra.len > 0:
          try: waitS = max(1, parseInt(ra)) except ValueError: discard
        waitS = min(waitS, 65)
        events.emit(%*{"ev": "rateLimited", "waitS": waitS})
        sleep(waitS * 1000)
        continue
      if code < 200 or code >= 300:
        raise newException(IOError, $code & " " & r.status & ": " & r.body)
      let parsed = parseJson(r.body)
      if parsed{"choices"}.kind != JArray or parsed["choices"].len == 0:
        raise newException(ValueError, "no choices in Cerebras response")
      let choice = parsed["choices"][0]
      return (choice{"message"}{"content"}.getStr, choice{"finish_reason"}.getStr)

  proc generateApp*(apiKey, prompt, context, logFile: string,
                    events: EventFn = nil): GenOutcome {.gcsafe.} =
    ## Full generate + one repair round-trip via Cerebras. `context` is the *produce* half of
    ## an edit mode (§M6.c): empty for a `new` app, the parent version's IR for a `morph`, so
    ## the model reshapes what is running instead of reinventing it. It stays out of `prompt`
    ## on purpose — the log records what the user asked for, not a 50 KB document.
    let model = modelName()
    var messages = %*[{"role": "system", "content": systemPrompt}]
    if context.len > 0:
      messages.add %*{"role": "user", "content":
        "This app is currently running. Here is its IR document:\n\n" & context &
        "\n\nReshape it to satisfy the next request. Keep the state keys that still apply, " &
        "so the user's data survives the change."}
    messages.add %*{"role": "user",
                    "content": "Build an app for this request:\n\n" & prompt}
    var lastContent = ""
    proc attempt(repairErr: string): AttemptResult =
      for m in repairTurns(repairErr, lastContent): messages.add m
      try:
        let (content, finish) = callCerebras(apiKey, model, messages, events)
        if finish == "length":
          lastContent = ""   ## nothing to replay: the body is unfinished, not wrong
          return (nil.JsonNode, truncErr)
        lastContent = content
        (parseJson(content), "")
      except JsonParsingError as e:
        (nil.JsonNode, "response was not valid JSON: " & e.msg)
      except CatchableError as e:
        (nil.JsonNode, e.msg)
    runGenLoop(prompt, logFile, "cerebras", model, attempt, events)
