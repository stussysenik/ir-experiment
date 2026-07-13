## Bundle emitter suite (§M9.b). Same law as the Swift emitter, same reason: the assertion is
## equality against a committed golden file, never a regex over the plist. A pattern match would
## pass on output that merely *resembles* an Info.plist; a byte comparison is the only check that
## a document packages to one exact artifact.
##
## Runs on the C and JS backends alike — the emitter is pure Nim over the parsed document, so
## which backend compiled it must not be observable in a byte of its output.

import std/[unittest, strutils]
import ir/parse
import gen/bundle

const mealShamer = staticRead("../fixtures/meal-shamer.ir.json")
const goldenPlist = staticRead("../fixtures/golden/bundle/Info.plist")

# A second document, so "a different document yields a different app" is a check and not a hope.
# Its name carries an `&`: a display name is free text and lands in XML, so it must be escaped —
# unlike every identifier the emitters format, which the parser has already made safe.
const other = """
{
  "irVersion": "0.1",
  "meta": { "name": "Salt & Pepper", "id": "salt-pepper" },
  "theme": {
    "palette": { "bg": "#fff", "surface": "#eee", "primary": "#111", "accent": "#c90",
                 "text": "#000", "muted": "#999" },
    "typography": { "titleFont": "sans-serif", "bodyFont": "serif", "scale": 1.0 },
    "shape": { "radius": "8px", "borderWidth": "1px" },
    "motion": { "transition": "200ms ease", "confetti": false },
    "voice": { "missedMeal": "-", "cooked": "-", "groceryHeader": "-", "detailNote": "-" }
  },
  "state": {},
  "screens": [ { "id": "home", "root":
    { "type": "text", "value": "hi", "variant": "body" } } ],
  "entry": "home"
}
"""

suite "M9.b — the bundle is a function of the document":
  test "meal-shamer emits the golden Info.plist, byte for byte":
    check emitInfoPlist(parseIRString(mealShamer)) == goldenPlist

  test "emission is deterministic":
    let ir = parseIRString(mealShamer)
    check emitInfoPlist(ir) == emitInfoPlist(ir)

  test "a second document yields a second app":
    let ir = parseIRString(other)
    check bundleId(ir) == "com.irruntime.salt-pepper"
    check pascal(ir.metaId) == "SaltPepper"
    check emitInfoPlist(ir) != goldenPlist

  test "a display name is escaped; it is free text, not an identifier":
    let plist = emitInfoPlist(parseIRString(other))
    check "<string>Salt &amp; Pepper</string>" in plist
    check "Salt & Pepper</string>" notin plist

  test "the executable and the identifier both come from meta.id":
    let ir = parseIRString(mealShamer)
    check "<string>" & pascal(ir.metaId) & "</string>" in emitInfoPlist(ir)
    check "<string>" & bundleId(ir) & "</string>" in emitInfoPlist(ir)
