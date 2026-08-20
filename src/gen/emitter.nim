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
    tbReact, tbHtml, tbNim, tbSsrHtml, tbSitemap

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
  of tbSsrHtml:
    return exportToSsrHtml(ir)
  of tbSitemap:
    return exportToSitemap(ir)


# --- SSR / SEO emitter -----------------------------------------------------

proc escapeHtml*(s: string): string =
  ## Escape HTML entities to prevent XSS in SSR output.
  s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    .replace("\"", "&quot;").replace("'", "&#x27;")

proc nodeToSemanticHtml*(n: Node, indent = "    "): string =
  ## Convert an IR node to semantic HTML for SSR. Maps node variants to
  ## semantic tags: title->h1, text->p, button->button, input->input,
  ## stack->div, grid->div, list->ul, image->img.
  if n == nil: return ""
  case n.kind
  of nkText:
    let valStr = if n.value.kind == bkLiteral and n.value.lit.kind == JString: n.value.lit.str
                 elif n.value.kind == bkBind: "{" & n.value.path & "}"
                 else: "Text"
    case n.variant
    of tvTitle:
      return indent & "<h1>" & escapeHtml(valStr) & "</h1>\n"
    of tvWhimsy, tvCaption:
      return indent & "<p class=\"caption\">" & escapeHtml(valStr) & "</p>\n"
    else:
      return indent & "<p>" & escapeHtml(valStr) & "</p>\n"
  of nkButton:
    let lbl = if n.label.kind == bkLiteral and n.label.lit.kind == JString: n.label.lit.str
              elif n.label.kind == bkBind: "{" & n.label.path & "}"
              else: "Button"
    return indent & "<button type=\"button\">" & escapeHtml(lbl) & "</button>\n"
  of nkInput:
    return indent & "<input type=\"text\" placeholder=\"" & escapeHtml(n.placeholder) & "\" />\n"
  of nkStack:
    let flexDir = if n.direction == dirVertical: "flex-col" else: "flex-row"
    var res = indent & "<div class=\"stack " & flexDir & "\">\n"
    for child in n.children:
      res.add(nodeToSemanticHtml(child, indent & "  "))
    res.add(indent & "</div>\n")
    return res
  of nkGrid:
    var res = indent & "<div class=\"grid cols-" & $n.columns & "\">\n"
    for child in n.gridChildren:
      res.add(nodeToSemanticHtml(child, indent & "  "))
    res.add(indent & "</div>\n")
    return res
  of nkList:
    let src = n.source
    var res = indent & "<ul data-source=\"" & escapeHtml(src) & "\">\n"
    res.add(indent & "  <li>" & escapeHtml(src) & "</li>\n")
    res.add(indent & "</ul>\n")
    return res
  of nkConditional:
    return nodeToSemanticHtml(n.thenNode, indent)
  of nkSpacer:
    return indent & "<div class=\"spacer\" style=\"height:" & n.size & "\"></div>\n"
  of nkImage:
    return indent & "<img src=\"https://placehold.co/600x400\" alt=\"Image\" loading=\"lazy\" />\n"

proc screenToSemanticHtml*(ir: IR; screen: Screen): string =
  ## Convert a screen to semantic HTML with a <section> wrapper.
  var res = "  <section data-screen=\"" & escapeHtml(screen.id) & "\">\n"
  res.add(nodeToSemanticHtml(screen.root, "    "))
  res.add("  </section>\n")
  return res

proc exportToSsrHtml*(ir: IR; description = ""; url = ""; theme = "light"): string =
  ## Emit a full SEO-optimized static HTML document. Includes meta tags,
  ## Open Graph, Twitter Card, JSON-LD structured data, and semantic HTML.
  let desc = if description.len > 0: description: ir.metaName
  var head = ""
  head.add("  <meta charset=\"UTF-8\">\n")
  head.add("  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">\n")
  head.add("  <title>" & escapeHtml(ir.metaName) & "</title>\n")
  head.add("  <meta name=\"description\" content=\"" & escapeHtml(desc) & "\">\n")
  head.add("  <meta property=\"og:title\" content=\"" & escapeHtml(ir.metaName) & "\">\n")
  head.add("  <meta property=\"og:description\" content=\"" & escapeHtml(desc) & "\">\n")
  head.add("  <meta property=\"og:type\" content=\"website\">\n")
  head.add("  <meta name=\"twitter:card\" content=\"summary_large_image\">\n")
  head.add("  <meta name=\"twitter:title\" content=\"" & escapeHtml(ir.metaName) & "\">\n")
  head.add("  <meta name=\"twitter:description\" content=\"" & escapeHtml(desc) & "\">\n")
  if url.len > 0:
    head.add("  <meta property=\"og:url\" content=\"" & escapeHtml(url) & "\">\n")
    head.add("  <link rel=\"canonical\" href=\"" & escapeHtml(url) & "\">\n")
  head.add("  <style>\n")
  head.add("    *,*::before,*::after{box-sizing:border-box}\n")
  head.add("    body{margin:0;font-family:system-ui,sans-serif;padding:2rem;background:#fafafa;color:#171717;line-height:1.6}\n")
  head.add("    .dark{background:#0a0a0a;color:#fafafa}\n")
  head.add("    main{max-width:800px;margin:0 auto}\n")
  head.add("    h1{font-size:2rem;margin:0 0 1rem}\n")
  head.add("    p{margin:0 0 0.75rem}\n")
  head.add("    .caption{color:#666;font-style:italic}\n")
  head.add("    button{padding:0.5rem 1rem;border:none;border-radius:6px;background:#4f46e5;color:#fff;cursor:pointer;font-weight:600}\n")
  head.add("    button:hover{background:#4338ca}\n")
  head.add("    input{width:100%;padding:0.5rem;border:1px solid #ddd;border-radius:6px}\n")
  head.add("    .stack{display:flex;gap:1rem;margin:1rem 0}\n")
  head.add("    .flex-col{flex-direction:column}\n")
  head.add("    .flex-row{flex-direction:row}\n")
  head.add("    .grid{display:grid;gap:1rem;margin:1rem 0}\n")
  head.add("    .cols-2{grid-template-columns:repeat(2,1fr)}\n")
  head.add("    .cols-3{grid-template-columns:repeat(3,1fr)}\n")
  head.add("    .cols-4{grid-template-columns:repeat(4,1fr)}\n")
  head.add("    ul{padding-left:1.5rem}\n")
  head.add("    img{max-width:100%;height:auto;border-radius:8px}\n")
  head.add("    .spacer{margin:1rem 0}\n")
  head.add("  </style>\n")

  # JSON-LD structured data
  if url.len > 0:
    head.add("  <script type=\"application/ld+json\">\n")
    head.add("  {\n")
    head.add("    \"@context\": \"https://schema.org\",\n")
    head.add("    \"@type\": \"WebApplication\",\n")
    head.add("    \"name\": \"" & escapeHtml(ir.metaName) & "\",\n")
    head.add("    \"description\": \"" & escapeHtml(desc) & "\",\n")
    head.add("    \"url\": \"" & escapeHtml(url) & "\"\n")
    head.add("  }\n")
    head.add("  </script>\n")

  # Build body from screens
  var body = "\n<body"
  if theme == "dark": body.add(" class=\"dark\"")
  body.add(">\n  <main>\n")
  for screen in ir.screens:
    body.add(screenToSemanticHtml(ir, screen))
  body.add("  </main>\n</body>\n</html>")

  result = "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n" & head & "</head>" & body

proc exportToSitemap*(ir: IR; baseUrl = ""): string =
  ## Emit a sitemap.xml for all screens in the IR document.
  var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
  xml.add("<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n")
  for screen in ir.screens:
    xml.add("  <url>\n")
    if baseUrl.len > 0:
      xml.add("    <loc>" & escapeHtml(baseUrl) & "/" & escapeHtml(screen.id) & "</loc>\n")
    xml.add("    <changefreq>weekly</changefreq>\n")
    xml.add("    <priority>0.8</priority>\n")
    xml.add("  </url>\n")
  xml.add("</urlset>")
  return xml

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
