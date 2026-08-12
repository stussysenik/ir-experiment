## Unit tests for Multitarget Vercel v0 Exporters (pure C & JS backend).

import std/[unittest, json, strutils]
import ir/[types, parse]
import gen/emitter

suite "v0 exporter — React TSX, HTML, and Nim code":
  test "export IR reference app to React Next.js TSX":
    let fixture = """{
      "irVersion": "0.1",
      "meta": { "name": "V0 Export Test", "id": "v0-export" },
      "theme": {
        "palette": { "bg": "#FFF", "surface": "#F7F7F5", "primary": "#2EAADC", "accent": "#0F7B6C", "text": "#37352F", "muted": "#787774" },
        "typography": { "titleFont": "sans-serif", "bodyFont": "sans-serif", "scale": 1.0 },
        "shape": { "radius": "6px", "borderWidth": "1px" },
        "motion": { "transition": "150ms ease", "confetti": false },
        "voice": { "default": "V0 Export Test" }
      },
      "state": { "count": 0 },
      "derived": {},
      "intents": {},
      "screens": [{
        "id": "main",
        "root": {
          "id": "s1",
          "type": "stack",
          "direction": "vertical",
          "gap": "16px",
          "align": "stretch",
          "children": [
            { "id": "t1", "type": "text", "variant": "title", "value": "Dashboard" },
            { "id": "b1", "type": "button", "label": "Add Item", "onTap": [] }
          ]
        }
      }],
      "entry": "main"
    }"""
    let irNode = parseJson(fixture)
    let ir = parseIR(irNode)
    check ir.metaName == "V0 Export Test"

    let tsx = exportToReactComponent(ir)
    check tsx.contains("\"use client\";")
    check tsx.contains("export default function v0_exportApp()")
    check tsx.contains("<h1 className=")
    check tsx.contains("Dashboard")

    let html = exportToHtmlStandalone(ir)
    check html.contains("<!DOCTYPE html>")
    check html.contains("V0 Export Test")
    check html.contains("id=\"app-root\"")

    let nimCode = exportToNimCode(ir)
    check nimCode.contains("proc buildv0_exportApp*(): IR =")
    check nimCode.contains("result.metaName = \"V0 Export Test\"")

  test "exportTo is byte-identical to the per-target procs (consolidation changed nothing)":
    let fixture = """{
      "irVersion": "0.1",
      "meta": { "name": "V0 Export Test", "id": "v0-export" },
      "theme": { "palette": { "bg": "#FFF", "surface": "#F7F7F5", "primary": "#2EAADC",
        "accent": "#0F7B6C", "text": "#37352F", "muted": "#787774" },
        "typography": { "titleFont": "sans-serif", "bodyFont": "sans-serif", "scale": 1.0 },
        "shape": { "radius": "6px", "borderWidth": "1px" },
        "motion": { "transition": "150ms ease", "confetti": false },
        "voice": { "default": "V0 Export Test" } },
      "state": { "count": 0 }, "derived": {}, "intents": {},
      "screens": [{ "id": "main", "root": { "id": "s1", "type": "stack",
        "direction": "vertical", "gap": "16px", "align": "stretch",
        "children": [
          { "id": "t1", "type": "text", "variant": "title", "value": "Dashboard" },
          { "id": "b1", "type": "button", "label": "Add Item", "onTap": [] }] } }],
      "entry": "main"
    }"""
    let ir = parseIR(parseJson(fixture))
    check exportTo(ir, tbReact) == exportToReactComponent(ir)
    check exportTo(ir, tbHtml) == exportToHtmlStandalone(ir)
    check exportTo(ir, tbNim) == exportToNimCode(ir)
