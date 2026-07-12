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

when not defined(js):
  import std/httpclient

  proc callCerebras(apiKey, model: string, messages: JsonNode): string =
    ## One chat completion; returns choices[0].message.content. Transparently waits out
    ## 429 rate-limit responses (honoring Retry-After) so pacing never consumes a repair
    ## attempt; raises on any other non-2xx or a malformed body.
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
      "max_tokens": 16384}   ## 8192 truncated larger apps mid-JSON (~22k chars of IR)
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
        sleep(min(waitS, 65) * 1000)
        continue
      if code < 200 or code >= 300:
        raise newException(IOError, $code & " " & r.status & ": " & r.body)
      let parsed = parseJson(r.body)
      if parsed{"choices"}.kind != JArray or parsed["choices"].len == 0:
        raise newException(ValueError, "no choices in Cerebras response")
      return parsed["choices"][0]{"message"}{"content"}.getStr

  proc generateApp*(apiKey, prompt: string, logFile = ""): GenOutcome =
    ## Full generate + one repair round-trip via Cerebras. Logs every attempt to `logFile`.
    let model = modelName()
    var messages = %*[
      {"role": "system", "content": systemPrompt},
      {"role": "user", "content": "Build an app for this request:\n\n" & prompt}]
    var lastContent = ""
    proc attempt(repairErr: string): AttemptResult =
      if repairErr.len > 0 and lastContent.len > 0:
        # repair turn: replay the model's raw JSON, then hand back the pathed error
        messages.add %*{"role": "assistant", "content": lastContent}
        messages.add %*{"role": "user", "content":
          "The IR failed validation: " & repairErr &
          "\nRe-emit the full corrected JSON object, nothing else."}
      try:
        let content = callCerebras(apiKey, model, messages)
        lastContent = content
        (parseJson(content), "")
      except JsonParsingError as e:
        (nil.JsonNode, "response was not valid JSON: " & e.msg)
      except CatchableError as e:
        (nil.JsonNode, e.msg)
    runGenLoop(prompt, logFile, "cerebras", model, attempt)
