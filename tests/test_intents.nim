## Emitter suite (§M7.c). Runs identically on the C backend (`nim c -r`) and the JS backend
## (`nim js` + node): the compiler is pure Nim over the parsed document, so "which backend
## compiled the compiler" must not be observable in a single byte of its output.
##
## The assertion is equality against a committed golden file, never a regex over the Swift.
## A pattern match would pass on output that merely *resembles* Swift; a byte comparison is
## the only check that a document compiles to one exact artifact.

import std/[unittest, strutils, tables]
import ir/types
import ir/parse
import gen/intents

const mealShamer = staticRead("../fixtures/meal-shamer.ir.json")
const goldenApp = staticRead("../fixtures/golden/intents/MealShamerIntents.swift")
const goldenSupport = staticRead("../fixtures/golden/intents/IRRuntimeSupport.swift")

# A document whose title is hostile (a quote and a backslash) and whose param exercises the
# third declared type. Titles are free text and must be escaped; identifiers are guaranteed
# safe by the parser, so the emitter never touches them.
const nasty = """
{
  "irVersion": "0.1",
  "meta": { "name": "Edge", "id": "edge-case" },
  "theme": {
    "palette": { "bg": "#fff", "surface": "#eee", "primary": "#111", "accent": "#c90",
                 "text": "#000", "muted": "#999" },
    "typography": { "titleFont": "sans-serif", "bodyFont": "serif", "scale": 1.0 },
    "shape": { "radius": "8px", "borderWidth": "1px" },
    "motion": { "transition": "200ms ease", "confetti": false },
    "voice": {}
  },
  "state": { "loud": false },
  "intents": {
    "shoutIt": {
      "title": "Nonna says \"cook\" \\ now",
      "params": { "loud": { "type": "bool" } },
      "run": [ { "do": "set", "path": "loud", "value": { "$bind": "$params.loud" } } ]
    }
  },
  "screens": [ { "id": "home", "root": { "type": "spacer" } } ],
  "entry": "home"
}
"""

suite "intent emitter — the same document compiles to the same bytes":
  test "meal-shamer emits the golden Swift, byte for byte":
    let files = generateSwift(parseIRString(mealShamer))
    check files.len == 2
    check files[0][0] == "MealShamerIntents.swift"
    check files[1][0] == "IRRuntimeSupport.swift"
    check files[0][1] == goldenApp
    check files[1][1] == goldenSupport

  test "emission is a pure function of the document":
    check generateSwift(parseIRString(mealShamer)) == generateSwift(parseIRString(mealShamer))

  test "declared types drive @Parameter — they are never inferred from a value":
    let swift = generateSwift(parseIRString(mealShamer))[0][1]
    check "    var mealIndex: Int" in swift
    check "    var note: String" in swift
    # the param-less intent declares no parameters and sends an empty argument object
    check "IRArgs.encode([])" in swift

  test "a hostile title is escaped; identifiers are not touched":
    let swift = generateSwift(parseIRString(nasty))[0][1]
    check "static var title: LocalizedStringResource = \"Nonna says \\\"cook\\\" \\\\ now\"" in swift
    check "struct EdgeCaseShoutItIntent: AppIntent" in swift
    check "    var loud: Bool" in swift
    check "IRArgs.encode([(\"loud\", .bool(loud))])" in swift

  test "no intents means no capability surface, and no files":
    var ir = parseIRString(mealShamer)
    ir.intents.clear()
    check generateSwift(ir).len == 0
