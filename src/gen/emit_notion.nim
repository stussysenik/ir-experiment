## CLI tool for Notion Block conversion, export, and live sync.
##
## Modes:
##   <doc.ir.json> [out.notion.json]   export IR -> Notion blocks
##   --import <notion.json> [out.ir.json]   import Notion blocks -> IR JSON
##   --sync <database> <doc.ir.json>       pull a Notion collection into IR state (uses a fake
##                                          transport offline — no secrets, no network)
##   --patch <patch.json> <doc.ir.json>    apply a patch, republish only the touched screens

import std/[os, json, parseopt]
import ../ir/[types, parse, notion]

proc printUsage() =
  echo "Usage: emit_notion <path/to/doc.ir.json> [output.notion.json]"
  echo "       emit_notion --import <path/to/notion.json> [output.ir.json]"
  echo "       emit_notion --sync <database> <path/to/doc.ir.json> [output.ir.json]"
  echo "       emit_notion --patch <patch.json> <path/to/doc.ir.json> [output.notion.json]"

proc main() =
  var importMode, syncMode, patchMode = false
  var databaseName, patchPath, inputPath, outputPath = ""

  var p = initOptParser(commandLineParams())
  while true:
    p.next()
    case p.kind
    of cmdEnd: break
    of cmdLongOption, cmdShortOption:
      if p.key == "import" or p.key == "i": importMode = true
      elif p.key == "sync" or p.key == "s": syncMode = true
      elif p.key == "patch" or p.key == "p": patchMode = true
      elif p.key == "database" or p.key == "d": databaseName = p.val
    of cmdArgument:
      if syncMode and databaseName.len == 0: databaseName = p.key
      elif patchMode and patchPath.len == 0: patchPath = p.key
      elif inputPath.len == 0: inputPath = p.key
      elif outputPath.len == 0: outputPath = p.key

  if inputPath.len == 0:
    printUsage()
    quit(1)

  if importMode:
    let ir = importFromNotionBlocks(parseJson(readFile(inputPath)))
    let irJson = serializeIR(ir)
    if outputPath.len > 0:
      writeFile(outputPath, pretty(irJson))
      echo "Imported Notion blocks to IR JSON: ", outputPath
    else:
      echo pretty(irJson)
  elif syncMode:
    var doc = parseIR(parseJson(readFile(inputPath)))
    syncFromNotion(doc, newFakeNotionTransport(), databaseName)
    let irJson = serializeIR(doc)
    if outputPath.len > 0:
      writeFile(outputPath, pretty(irJson))
      echo "Synced database '", databaseName, "' into IR JSON: ", outputPath
    else:
      echo pretty(irJson)
  elif patchMode:
    let ir = parseIR(parseJson(readFile(inputPath)))
    let patch = parsePatch(parseJson(readFile(patchPath)))
    let t = newFakeNotionTransport()
    publishPatch(ir, patch, t)
    let outJson = if t.published.len == 0: %*{"object": "list", "results": []}
                  else: t.published[0]
    if outputPath.len > 0:
      writeFile(outputPath, pretty(outJson))
      echo "Published patch (touched screens only) to Notion payload: ", outputPath
    else:
      echo pretty(outJson)
  else:
    let ir = parseIR(parseJson(readFile(inputPath)))
    let notionJson = exportToNotionBlocks(ir)
    if outputPath.len > 0:
      writeFile(outputPath, pretty(notionJson))
      echo "Exported IR to Notion Blocks payload: ", outputPath
    else:
      echo pretty(notionJson)

main()
