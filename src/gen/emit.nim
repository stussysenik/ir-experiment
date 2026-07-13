## `emit <ir.json> <out-dir>` — the only I/O in the intent compiler (§M7.c).
##
## The compiler itself (`gen/intents.nim`) is a pure string -> string function so it can be
## golden-tested on both backends; this entry is the thin shell that reads a document off
## disk and writes the emitted Swift out. Keeping the writes here is what leaves the
## compiler with no failure modes of its own.

when defined(js):
  {.error: "emit is the native CLI entry".}

import std/[os, strformat]
import ../ir/parse
import ./intents

proc main() =
  if paramCount() != 2:
    quit("usage: emit <ir.json> <out-dir>", 2)
  let irPath = paramStr(1)
  let outDir = paramStr(2)
  let ir = parseIRString(readFile(irPath))
  createDir(outDir)
  let files = generateSwift(ir)
  if files.len == 0:
    echo &"{irPath}: no intents declared — no capability surface to emit"
    return
  for (name, contents) in files:
    writeFile(outDir / name, contents)
    echo &"wrote {outDir / name} ({contents.len} bytes)"

main()
