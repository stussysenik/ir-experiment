## Unit tests for Notion Block & Database Interop (pure C & JS backend).

import std/[unittest, json]
import ir/[types, parse, notion], ir/diff

suite "notion interop — export & import":
  test "export IR reference app to Notion block payload":
    let fixture = """{
      "irVersion": "0.1",
      "meta": { "name": "Notion Test App", "id": "notion-test" },
      "theme": {
        "palette": { "bg": "#FFF", "surface": "#F7F7F5", "primary": "#2EAADC", "accent": "#0F7B6C", "text": "#37352F", "muted": "#787774" },
        "typography": { "titleFont": "sans-serif", "bodyFont": "sans-serif", "scale": 1.0 },
        "shape": { "radius": "6px", "borderWidth": "1px" },
        "motion": { "transition": "150ms ease", "confetti": false },
        "voice": { "default": "Notion Test" }
      },
      "state": { "todos": [] },
      "derived": {},
      "intents": {},
      "screens": [{
        "id": "main",
        "root": {
          "id": "stack1",
          "type": "stack",
          "direction": "vertical",
          "gap": "12px",
          "align": "stretch",
          "children": [
            { "id": "txt1", "type": "text", "variant": "title", "value": "Welcome to Notion" },
            { "id": "btn1", "type": "button", "label": "Click Me", "onTap": [] }
          ]
        }
      }],
      "entry": "main"
    }"""
    let irNode = parseJson(fixture)
    let ir = parseIR(irNode)
    check ir.metaName == "Notion Test App"
    let blocks = exportToNotionBlocks(ir)
    check blocks.kind == JObject
    check blocks.hasKey("results")
    check blocks["results"].kind == JArray
    check blocks["results"].len >= 3

  test "import Notion block payload back into executable IR":
    let notionPayload = %*{
      "results": [
        {
          "object": "block",
          "type": "heading_1",
          "heading_1": { "rich_text": [{ "text": { "content": "My Notion Page App" } }] }
        },
        {
          "object": "block",
          "type": "paragraph",
          "paragraph": { "rich_text": [{ "text": { "content": "This paragraph becomes IR text." } }] }
        },
        {
          "object": "block",
          "type": "to_do",
          "to_do": { "rich_text": [{ "text": { "content": "Buy Coffee" } }], "checked": false }
        }
      ]
    }
    let ir = importFromNotionBlocks(notionPayload, "Imported Notion App", "imported-app")
    check ir.metaName == "Imported Notion App"
    check ir.metaId == "imported-app"
    check ir.screens.len == 1
    check ir.screens[0].root.kind == nkStack
    check ir.screens[0].root.children.len == 3
    check ir.state.hasKey("todo_2")

  test "sync Notion database into IR state":
    var irDoc: IR
    irDoc.state = newJObject()
    let dbItems = %[%{ "id": %1, "title": %"Task 1", "done": %false }]
    syncNotionDatabase(irDoc, "notionTasks", dbItems)
    check irDoc.state.hasKey("notionTasks")
    check irDoc.state["notionTasks"].len == 1

  test "publishPatch republishes only the screens the patch touched":
    ## A two-screen IR. A patch touching ONLY screen 0 must republish only screen 0's blocks
    ## (plus the title/callout header) — NOT screen 1's. This is the "brownfield edit
    ## re-publishes only what changed" capability (design §6.11.e). Offline: FakeNotionTransport.
    let twoScreen = """{
      "irVersion": "0.1",
      "meta": { "name": "Two Screen App", "id": "two-screen" },
      "theme": {
        "palette": { "bg": "#FFF", "surface": "#F7F7F5", "primary": "#2EAADC", "accent": "#0F7B6C", "text": "#37352F", "muted": "#787774" },
        "typography": { "titleFont": "sans-serif", "bodyFont": "sans-serif", "scale": 1.0 },
        "shape": { "radius": "6px", "borderWidth": "1px" },
        "motion": { "transition": "150ms ease", "confetti": false },
        "voice": { "default": "Two Screen" }
      },
      "state": {},
      "derived": {},
      "intents": {},
      "screens": [
        { "id": "home", "root": { "id": "stack_home", "type": "stack", "direction": "vertical", "gap": "12px", "align": "stretch",
            "children": [ { "id": "title_home", "type": "text", "variant": "title", "value": "Home" } ] } },
        { "id": "settings", "root": { "id": "stack_settings", "type": "stack", "direction": "vertical", "gap": "12px", "align": "stretch",
            "children": [ { "id": "title_settings", "type": "text", "variant": "title", "value": "Settings" } ] } }
      ],
      "entry": "home"
    }"""
    let ir = parseIR(parseJson(twoScreen))
    check ir.screens.len == 2

    # A patch that only rewrites a field on screen 0.
    let patch = parsePatch(%*[
      { "kind": "update", "path": "screens.0.root.gap", "value": "24px", "oldValue": "12px" }
    ])
    let t = newFakeNotionTransport()
    publishPatch(ir, patch, t)
    check t.published.len == 1
    let results = t.published[0]["results"]
    # Header (heading_1 + callout) + screen 0's heading_2 + screen 0's block = 4 blocks.
    # If the leak were present, screen 1's heading_2 would appear too (6 blocks).
    check results.len == 4
    var screenHeadings: seq[string] = @[]
    for b in results:
      if b["type"].getStr == "heading_2":
        screenHeadings.add extractRichTextContent(b["heading_2"])
    check screenHeadings.len == 1
    check screenHeadings[0] == "Screen: home"
