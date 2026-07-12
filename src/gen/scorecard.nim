## Generation-loop scorecard (§M4 acceptance b, §M5.c). Runs 10 varied app prompts through
## the generate + one-repair pipeline headlessly and prints a scorecard. Drives whichever
## provider `resolveProvider()` picks (Cerebras by default in M5); skips gracefully (exit 0)
## if no provider key is set, so M1–M4 still verify without one.

import std/[os, strutils]
import ../gen/provider

const prompts = [
  "A weekly meal planner where I can mark meals cooked and see a grocery list.",
  "A daily habit tracker with a streak count and a screen to add new habits.",
  "A reading list app: books to read, currently reading, and finished, with notes.",
  "A chore wheel for a household that assigns and checks off chores per person.",
  "A workout log where I pick a routine and tick off each exercise as done.",
  "A simple budget tracker with expense entries grouped by category.",
  "A plant-watering reminder app listing plants and which need water today.",
  "A trip packing list grouped by bag, with a progress view of what's packed.",
  "A gratitude journal with one entry per day and a review screen.",
  "A movie watchlist where I rate films and filter by watched or unwatched.",
]

proc main() =
  let prov = resolveProvider()
  let logFile = getEnv("IR_GEN_LOG", "gen/log.jsonl")
  if prov.key.len == 0:
    echo "SKIP: no generation provider key set (CEREBRAS_API_KEY or ANTHROPIC_API_KEY) — ",
         "scorecard skipped (M1–M4 still verify)."
    quit(0)

  echo "Provider: ", prov.name, "   model: ", prov.model
  echo "Running ", prompts.len, " prompts through generate + repair (<= ", maxAttempts,
       " attempts each)…\n"
  var passed = 0
  for i, p in prompts:
    let o = prov.call(prov.key, p, "", logFile, nil)
    let mark = if o.valid: "PASS" else: "FAIL"
    echo align($(i + 1), 2), ". [", mark, "] attempts=", o.attempts, "  ", p
    if not o.valid and o.errorPaths.len > 0:
      echo "      last error: ", o.errorPaths[^1]
    if o.valid: inc passed

  echo "\nScorecard: ", passed, "/", prompts.len, " valid within <= ", maxAttempts,
       " attempts (", prov.name, " ", prov.model, ")"
  if passed >= 7:
    echo "RESULT: PASS (>= 7/10)"
    quit(0)
  else:
    echo "RESULT: FAIL (< 7/10)"
    quit(1)

when isMainModule:
  main()
