## Notion Block & Database Interop for IR Runtime (§11 of SPEC.md).
## Pure and platform-agnostic Nim module for Notion API integration.

import std/[json, tables, strutils]
import types
import ../ir/diff

type
  NotionBlockKind* = enum
    nbParagraph = "paragraph"
    nbHeading1 = "heading_1"
    nbHeading2 = "heading_2"
    nbHeading3 = "heading_3"
    nbBulletedListItem = "bulleted_list_item"
    nbToDo = "to_do"
    nbCallout = "callout"
    nbCode = "code"
    nbToggle = "toggle"
    nbTable = "table"
    nbChildDatabase = "child_database"
    nbButton = "button"

proc richTextNode*(text: string): JsonNode =
  %*[
    {
      "type": "text",
      "text": { "content": text }
    }
  ]

proc nodeToNotionBlock*(n: Node): JsonNode =
  if n == nil: return newJNull()
  case n.kind
  of nkText:
    let txt = if n.value.kind == bkLiteral and n.value.lit != nil and n.value.lit.kind == JString: n.value.lit.str
              elif n.value.kind == bkBind: "${" & n.value.path & "}"
              else: "Text Node"
    case n.variant
    of tvTitle:
      return %*{
        "object": "block",
        "type": "heading_1",
        "heading_1": { "rich_text": richTextNode(txt) }
      }
    of tvWhimsy, tvCaption:
      return %*{
        "object": "block",
        "type": "callout",
        "callout": { "rich_text": richTextNode(txt), "icon": { "emoji": "✨" } }
      }
    else:
      return %*{
        "object": "block",
        "type": "paragraph",
        "paragraph": { "rich_text": richTextNode(txt) }
      }
  of nkButton:
    let lbl = if n.label.kind == bkLiteral and n.label.lit != nil and n.label.lit.kind == JString: n.label.lit.str
              elif n.label.kind == bkBind: "${" & n.label.path & "}"
              else: "Button"
    return %*{
      "object": "block",
      "type": "button",
      "button": { "caption": richTextNode(lbl) }
    }
  of nkInput:
    return %*{
      "object": "block",
      "type": "to_do",
      "to_do": { "rich_text": richTextNode("[" & n.placeholder & "]"), "checked": false }
    }
  of nkStack:
    var childrenBlocks = newJArray()
    for child in n.children:
      let b = nodeToNotionBlock(child)
      if b != nil and b.kind != JNull: childrenBlocks.add(b)
    return %*{
      "object": "block",
      "type": "toggle",
      "toggle": {
        "rich_text": richTextNode(if n.direction == dirVertical: "VStack Container" else: "HStack Container"),
        "children": childrenBlocks
      }
    }
  of nkList:
    return %*{
      "object": "block",
      "type": "child_database",
      "child_database": { "title": n.source }
    }
  of nkGrid:
    var childrenBlocks = newJArray()
    for child in n.gridChildren:
      let b = nodeToNotionBlock(child)
      if b != nil and b.kind != JNull: childrenBlocks.add(b)
    return %*{
      "object": "block",
      "type": "table",
      "table": { "table_width": n.columns, "children": childrenBlocks }
    }
  of nkConditional:
    let bThen = nodeToNotionBlock(n.thenNode)
    return bThen
  of nkSpacer:
    return %*{
      "object": "block",
      "type": "paragraph",
      "paragraph": { "rich_text": richTextNode(" ") }
    }
  of nkImage:
    return %*{
      "object": "block",
      "type": "paragraph",
      "paragraph": { "rich_text": richTextNode("[Image]") }
    }

proc exportToNotionBlocks*(ir: IR): JsonNode =
  ## Serializes an IR document to Notion Block API payload.
  var blocks = newJArray()

  # Title block
  blocks.add(%*{
    "object": "block",
    "type": "heading_1",
    "heading_1": { "rich_text": richTextNode(ir.metaName) }
  })

  # Callout with metadata
  blocks.add(%*{
    "object": "block",
    "type": "callout",
    "callout": {
      "rich_text": richTextNode("IR App ID: " & ir.metaId & " | Entry Screen: " & ir.entry),
      "icon": { "emoji": "⚡" }
    }
  })

  for s in ir.screens:
    blocks.add(%*{
      "object": "block",
      "type": "heading_2",
      "heading_2": { "rich_text": richTextNode("Screen: " & s.id) }
    })
    let screenBlock = nodeToNotionBlock(s.root)
    if screenBlock != nil and screenBlock.kind != JNull:
      blocks.add(screenBlock)

  return %*{
    "object": "list",
    "results": blocks
  }

proc extractRichTextContent*(node: JsonNode): string =
  if node == nil or node.kind != JObject: return ""
  if node.hasKey("rich_text") and node["rich_text"].kind == JArray and node["rich_text"].len > 0:
    let first = node["rich_text"][0]
    if first != nil and first.kind == JObject:
      if first.hasKey("text") and first["text"].kind == JObject and first["text"].hasKey("content"):
        return first["text"]["content"].getStr()
      elif first.hasKey("plain_text") and first["plain_text"].kind == JString:
        return first["plain_text"].getStr()
  return ""

proc getStrOrDefault*(node: JsonNode, key: string, defaultVal: string = ""): string =
  if node != nil and node.kind == JObject and node.hasKey(key) and node[key].kind == JString:
    return node[key].getStr()
  return defaultVal

proc defaultNotionThemeNode*(): JsonNode =
  %*{
    "palette": {
      "bg": "#FFFFFF",
      "surface": "#F7F7F5",
      "primary": "#2EAADC",
      "accent": "#0F7B6C",
      "text": "#37352F",
      "muted": "#787774"
    },
    "typography": {
      "titleFont": "ui-sans-serif, -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif",
      "bodyFont": "ui-sans-serif, -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif",
      "scale": 1.0
    },
    "shape": { "radius": "6px", "borderWidth": "1px" },
    "motion": { "transition": "150ms ease", "confetti": false },
    "voice": { "default": "Notion Workspace" }
  }

proc importFromNotionBlocks*(blocksJson: JsonNode, appName = "Notion App", appId = "notion-app"): IR =
  ## Converts Notion Block array into a valid, runnable IR document.
  var irDoc: IR
  irDoc.irVersion = "0.1"
  irDoc.metaName = appName
  irDoc.metaId = appId
  irDoc.entry = "main"
  irDoc.theme.node = defaultNotionThemeNode()
  irDoc.state = newJObject()

  var rootChildren: seq[Node] = @[]
  let results = if blocksJson != nil and blocksJson.kind == JObject and blocksJson.hasKey("results") and blocksJson["results"].kind == JArray: blocksJson["results"]
                elif blocksJson != nil and blocksJson.kind == JArray: blocksJson
                else: newJArray()

  for idx, b in results.elems:
    if b == nil or b.kind != JObject: continue
    let bType = getStrOrDefault(b, "type", "")
    if bType.len == 0: continue
    case bType
    of "heading_1":
      let txt = extractRichTextContent(b["heading_1"])
      rootChildren.add(Node(
        id: "text_" & $idx,
        kind: nkText,
        variant: tvTitle,
        value: litBindable(%txt)
      ))
    of "heading_2", "heading_3":
      let txt = extractRichTextContent(b[bType])
      rootChildren.add(Node(
        id: "text_" & $idx,
        kind: nkText,
        variant: tvBody,
        value: litBindable(%txt)
      ))
    of "paragraph":
      let txt = extractRichTextContent(b["paragraph"])
      if txt.len > 0:
        rootChildren.add(Node(
          id: "text_" & $idx,
          kind: nkText,
          variant: tvBody,
          value: litBindable(%txt)
        ))
    of "to_do":
      let txt = extractRichTextContent(b["to_do"])
      let key = "todo_" & $idx
      irDoc.state[key] = %false
      rootChildren.add(Node(
        id: "input_" & $idx,
        kind: nkInput,
        bindPath: key,
        placeholder: txt
      ))
    of "button":
      let txt = extractRichTextContent(b["button"])
      rootChildren.add(Node(
        id: "btn_" & $idx,
        kind: nkButton,
        label: litBindable(%txt),
        onTap: @[]
      ))
    of "child_database":
      let title = if b["child_database"].hasKey("title"): b["child_database"]["title"].getStr() else: "items"
      irDoc.state[title] = %[%{ "id": %1, "title": %"First Item" }]
      rootChildren.add(Node(
        id: "list_" & $idx,
        kind: nkList,
        source: title,
        item: Node(
          id: "item_text_" & $idx,
          kind: nkText,
          variant: tvBody,
          value: bindBindable("$item.title")
        )
      ))
    else:
      discard

  if rootChildren.len == 0:
    rootChildren.add(Node(
      id: "empty_text",
      kind: nkText,
      variant: tvBody,
      value: litBindable(%"Empty Notion Page")
    ))

  let mainScreen = Screen(
    id: "main",
    root: Node(
      id: "root_stack",
      kind: nkStack,
      direction: dirVertical,
      gap: "16px",
      align: "stretch",
      children: rootChildren
    )
  )
  irDoc.screens = @[mainScreen]
  return irDoc

proc syncNotionDatabase*(doc: var IR, databaseName: string, items: JsonNode) =
  ## Updates state collection `databaseName` with synced Notion items.
  if doc.state == nil: doc.state = newJObject()
  doc.state[databaseName] = items

# --- live sync with a swappable transport (design §5) ------------------------
#
# The transport is a *concept*, so the gate runs against an in-memory fake (no secrets, no
# network — the standing rule) while a real Notion API client is one impl behind the concept.
# `publishPatch` re-exports only the screens a patch touched, not the whole doc — the
# "brownfield edit re-publishes only what changed" capability.
#
# The concrete type + its procs are declared BEFORE the concept: Nim resolves a concept's
# body against symbols already in scope (single-pass), so `publish`/`readDatabase` must exist
# when the concept is defined.

type
  FakeNotionTransport* = ref object
    published*: seq[JsonNode]               ## every `publish` payload, in order — the test's readback
    databases*: OrderedTable[string, JsonNode] ## seeded collections for `readDatabase`

proc publish*(t: FakeNotionTransport, blocks: JsonNode) =
  t.published.add(blocks)

proc readDatabase*(t: FakeNotionTransport, name: string): JsonNode =
  if t.databases.hasKey(name): t.databases[name] else: newJArray()

proc newFakeNotionTransport*(): FakeNotionTransport =
  new(result)
  result.published = @[]
  result.databases = initOrderedTable[string, JsonNode]()

type
  NotionTransport* = concept x
    proc publish(x, blocks: JsonNode)          ## IR -> Notion page/blocks
    proc readDatabase(x, name: string): JsonNode ## Notion collection -> state rows

proc syncToNotion*(ir: IR, t: NotionTransport) =
  ## Push the whole IR to Notion as blocks.
  t.publish(exportToNotionBlocks(ir))

proc syncFromNotion*(doc: var IR, t: NotionTransport, databaseName: string) =
  ## Pull a Notion collection's rows into IR state under `databaseName`.
  syncNotionDatabase(doc, databaseName, t.readDatabase(databaseName))

proc touchedScreens*(ir: IR, patch: IRPatch): seq[int] =
  ## The distinct screen indices a patch's ops touch (paths rooted `screens.<i>.`). A patch that
  ## never descends into a screen returns an empty seq — callers treat that as "republish all".
  for op in patch:
    if op.path.len > 8 and op.path.startsWith("screens."):
      var i = 8
      while i < op.path.len and op.path[i] != '.': i.inc
      let idx = parseInt(op.path[8 ..< i])
      if idx notin result: result.add(idx)

proc publishPatch*(ir: IR, patch: IRPatch, t: NotionTransport) =
  ## Re-export only the subtrees the patch touched, instead of the whole doc. A patch touching
  ## screen `i` republishes only screen `i`'s blocks (plus the title/callout header); a patch that
  ## does not descend into any screen falls back to a full re-export.
  let indices = touchedScreens(ir, patch)
  if indices.len == 0:
    syncToNotion(ir, t)
    return
  var blocks = newJArray()
  blocks.add(%*{
    "object": "block", "type": "heading_1",
    "heading_1": { "rich_text": richTextNode(ir.metaName) }})
  blocks.add(%*{
    "object": "block", "type": "callout",
    "callout": {
      "rich_text": richTextNode("IR App ID: " & ir.metaId & " | Entry Screen: " & ir.entry),
      "icon": { "emoji": "⚡" }}})
  for idx in indices:
    if idx < 0 or idx >= ir.screens.len: continue
    let s = ir.screens[idx]
    blocks.add(%*{
      "object": "block", "type": "heading_2",
      "heading_2": { "rich_text": richTextNode("Screen: " & s.id) }})
    let screenBlock = nodeToNotionBlock(s.root)
    if screenBlock != nil and screenBlock.kind != JNull: blocks.add(screenBlock)
  t.publish(%*{"object": "list", "results": blocks})
