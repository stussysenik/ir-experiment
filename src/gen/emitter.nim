## Multitarget Exporter for IR Apps (Vercel v0 & Notion Launch Platform).
## Pure platform-agnostic Nim module for compiling IR Documents to React/Next.js TSX,
## Standalone HTML, and Nim code.

import std/[json, strutils]
import ../ir/types

proc nodeToReactTsx*(n: Node, indent = "        "): string =
  if n == nil: return ""
  case n.kind
  of nkText:
    let valStr = if n.value.kind == bkLiteral and n.value.lit.kind == JString: n.value.lit.str
                 elif n.value.kind == bkBind: "{state." & n.value.path & "}"
                 else: "Text"
    case n.variant
    of tvTitle:
      return indent & "<h1 className=\"text-3xl font-bold tracking-tight text-neutral-900 dark:text-neutral-100\">" & valStr & "</h1>\n"
    of tvWhimsy, tvCaption:
      return indent & "<p className=\"text-sm text-neutral-500 italic\">" & valStr & "</p>\n"
    else:
      return indent & "<p className=\"text-base text-neutral-700 dark:text-neutral-300\">" & valStr & "</p>\n"
  of nkButton:
    let lbl = if n.label.kind == bkLiteral and n.label.lit.kind == JString: n.label.lit.str
              elif n.label.kind == bkBind: "{state." & n.label.path & "}"
              else: "Button"
    return indent & "<button className=\"px-4 py-2 bg-indigo-600 hover:bg-indigo-700 text-white rounded-lg font-medium transition-all shadow-sm active:scale-95\">\n" &
           indent & "  " & lbl & "\n" &
           indent & "</button>\n"
  of nkInput:
    return indent & "<input type=\"text\" placeholder=\"" & n.placeholder & "\" className=\"w-full px-3 py-2 border border-neutral-300 rounded-md focus:ring-2 focus:ring-indigo-500 focus:outline-none\" />\n"
  of nkStack:
    let flexDir = if n.direction == dirVertical: "flex-col" else: "flex-row"
    var res = indent & "<div className=\"flex " & flexDir & " gap-4 align-" & n.align & "\">\n"
    for child in n.children:
      res.add(nodeToReactTsx(child, indent & "  "))
    res.add(indent & "</div>\n")
    return res
  of nkGrid:
    var res = indent & "<div className=\"grid grid-cols-" & $n.columns & " gap-4\">\n"
    for child in n.gridChildren:
      res.add(nodeToReactTsx(child, indent & "  "))
    res.add(indent & "</div>\n")
    return res
  of nkList:
    let src = n.source
    var res = indent & "{(state." & src & " || []).map((item, idx) => (\n"
    res.add(indent & "  <div key={idx} className=\"p-3 border rounded-lg shadow-sm bg-white dark:bg-neutral-800\">\n")
    res.add(nodeToReactTsx(n.item, indent & "    "))
    res.add(indent & "  </div>\n")
    res.add(indent & "))}\n")
    return res
  of nkConditional:
    return nodeToReactTsx(n.thenNode, indent)
  of nkSpacer:
    return indent & "<div style={{ height: '" & n.size & "' }} />\n"
  of nkImage:
    return indent & "<img src=\"https://placehold.co/600x400\" alt=\"Image\" className=\"rounded-lg shadow\" />\n"

type
  TargetBackend* = enum
    tbReact, tbHtml, tbNim

proc exportTo*(ir: IR; backend: TargetBackend): string =
  ## The single multitarget entry point — every target is one arm of this case, so the
  ## IR->text pipeline has exactly one implementation. The named procs below are thin
  ## wrappers that keep the old call sites working.
  case backend
  of tbReact:
    var tsx = "\"use client\";\n\n"
    tsx.add("import React, { useState } from 'react';\n\n")
    tsx.add("export default function " & ir.metaId.replace("-", "_") & "App() {\n")
    tsx.add("  const [state, setState] = useState(" & $ir.state & ");\n\n")
    tsx.add("  return (\n")
    tsx.add("    <div className=\"min-h-screen bg-neutral-50 dark:bg-neutral-900 text-neutral-900 dark:text-neutral-100 p-8 max-w-4xl mx-auto space-y-6\">\n")
    tsx.add("      <header className=\"border-b pb-4 mb-6\">\n")
    tsx.add("        <h1 className=\"text-4xl font-extrabold\">" & ir.metaName & "</h1>\n")
    tsx.add("        <p className=\"text-sm text-neutral-500\">v0 App Generator &bull; Notion Ready</p>\n")
    tsx.add("      </header>\n")

    if ir.screens.len > 0:
      tsx.add(nodeToReactTsx(ir.screens[0].root, "      "))

    tsx.add("    </div>\n")
    tsx.add("  );\n")
    tsx.add("}\n")
    return tsx
  of tbHtml:
    var html = "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n"
    html.add("  <meta charset=\"UTF-8\">\n")
    html.add("  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">\n")
    html.add("  <title>" & ir.metaName & "</title>\n")
    html.add("  <style>\n")
    html.add("    body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; background: #fafafa; color: #171717; margin: 0; padding: 32px; }\n")
    html.add("    .container { max-width: 800px; margin: 0 auto; background: white; border: 1px solid #e5e5e5; border-radius: 12px; padding: 24px; box-shadow: 0 4px 6px -1px rgba(0,0,0,0.1); }\n")
    html.add("    h1 { margin-top: 0; font-size: 28px; font-weight: 700; }\n")
    html.add("    .btn { background: #4f46e5; color: white; border: none; padding: 10px 18px; border-radius: 6px; font-weight: 600; cursor: pointer; }\n")
    html.add("    .btn:hover { background: #4338ca; }\n")
    html.add("  </style>\n</head>\n<body>\n")
    html.add("  <div class=\"container\">\n")
    html.add("    <h1>" & ir.metaName & "</h1>\n")
    html.add("    <p style=\"color: #666;\">App ID: " & ir.metaId & "</p>\n")
    html.add("    <hr style=\"margin: 20px 0; border: none; border-top: 1px solid #eee;\" />\n")
    html.add("    <div id=\"app-root\"></div>\n")
    html.add("  </div>\n")
    html.add("  <script>\n")
    html.add("    const state = " & $ir.state & ";\n")
    html.add("    console.log('App Mounted', state);\n")
    html.add("  </script>\n</body>\n</html>")
    return html
  of tbNim:
    var nimCode = "import ir/[types, parse]\n\n"
    nimCode.add("proc build" & ir.metaId.replace("-", "_") & "App*(): IR =\n")
    nimCode.add("  result.irVersion = \"" & ir.irVersion & "\"\n")
    nimCode.add("  result.metaName = \"" & ir.metaName & "\"\n")
    nimCode.add("  result.metaId = \"" & ir.metaId & "\"\n")
    nimCode.add("  result.entry = \"" & ir.entry & "\"\n")
    nimCode.add("  result.state = parseJson(\"\"\"" & $ir.state & "\"\"\")\n")
    return nimCode

# --- thin wrappers (keep the old call sites working) ------------------------

proc exportToReactComponent*(ir: IR): string =
  ## Compiles IR Document to production-grade Next.js / React TSX component.
  exportTo(ir, tbReact)

proc exportToHtmlStandalone*(ir: IR): string =
  ## Compiles IR Document to a single self-contained HTML file.
  exportTo(ir, tbHtml)

proc exportToNimCode*(ir: IR): string =
  ## Compiles IR Document to readable Nim codebase initialization.
  exportTo(ir, tbNim)
