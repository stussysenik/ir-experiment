## CLI tool for exporting IR apps to React TSX, Standalone HTML, or Nim code.

import std/[os, json, parseopt]
import ../ir/parse
import emitter

proc printUsage() =
  echo "Usage: emit_export --target=react|html|nim <path/to/doc.ir.json> [output_file]"

proc main() =
  var target = "react"
  var inputPath = ""
  var outputPath = ""

  var p = initOptParser(commandLineParams())
  while true:
    p.next()
    case p.kind
    of cmdEnd: break
    of cmdLongOption, cmdShortOption:
      if p.key == "target" or p.key == "t":
        target = p.val
    of cmdArgument:
      if inputPath.len == 0: inputPath = p.key
      elif outputPath.len == 0: outputPath = p.key

  if inputPath.len == 0:
    printUsage()
    quit(1)

  let content = readFile(inputPath)
  let root = parseJson(content)
  let ir = parseIR(root)

  var resultText = ""
  case target
  of "react", "tsx":
    resultText = exportToReactComponent(ir)
  of "html":
    resultText = exportToHtmlStandalone(ir)
  of "nim":
    resultText = exportToNimCode(ir)
  else:
    echo "Unknown target format: ", target
    quit(1)

  if outputPath.len > 0:
    writeFile(outputPath, resultText)
    echo "Exported ", target, " to: ", outputPath
  else:
    echo resultText

main()
