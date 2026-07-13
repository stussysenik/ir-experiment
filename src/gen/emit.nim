## `emit <ir.json> <out-dir> [<info-plist-path>]` — the only I/O in the compiler (§M7.c, §M9.b).
##
## The compilers themselves (`gen/intents.nim`, `gen/bundle.nim`) are pure string -> string
## functions so they can be golden-tested on both backends; this entry is the thin shell that
## reads a document off disk and writes their output out. Keeping the writes here is what leaves
## the compilers with no failure modes of their own.
##
## The plist takes an explicit path rather than landing in `<out-dir>`: §M7's gate asserts that
## `<out-dir>` is byte-identical to the golden Swift directory, and a stray file in it would
## break that equality. Different artifacts, different destinations.

when defined(js):
  {.error: "emit is the native CLI entry".}

import std/[os, strformat]
import ../ir/parse
import ./intents
import ./bundle

proc main() =
  if paramCount() notin {2, 3}:
    quit("usage: emit <ir.json> <out-dir> [<info-plist-path>]", 2)
  let irPath = paramStr(1)
  let outDir = paramStr(2)
  let ir = parseIRString(readFile(irPath))
  createDir(outDir)

  if paramCount() == 3:
    let plistPath = paramStr(3)
    createDir(plistPath.parentDir)
    let plist = emitInfoPlist(ir)
    writeFile(plistPath, plist)
    echo &"wrote {plistPath} ({plist.len} bytes)"

  let files = generateSwift(ir)
  if files.len == 0:
    echo &"{irPath}: no intents declared — no capability surface to emit"
    return
  for (name, contents) in files:
    writeFile(outDir / name, contents)
    echo &"wrote {outDir / name} ({contents.len} bytes)"

main()
