## Session persistence (§M6.c). Native: the only module in the generation stack that touches
## a disk. The graph itself stays pure; this is its storage.
##
## Append-only, one file per version, plus a git-style HEAD:
##
##     gen/history/v1.json   gen/history/v2.json   …   gen/history/HEAD
##
## There is no index to keep in sync — the forest *is* the set of files, since every node
## carries its own parent. That is what makes it crash-safe: a version file is written once
## and never revisited, so an interrupted write can only ever leave one unparseable file,
## which `fromNodes` skips. Write order on accept is version → HEAD → mount, so the worst a
## crash can leave behind is a HEAD naming a version that really is on disk.

when defined(js):
  {.error: "gen/history is the native (storage) target".}

import std/[json, os, strutils]
import ./graph
export graph

const defaultHistoryDir* = "gen/history"

proc historyDir*(): string =
  getEnv("IR_GEN_HISTORY", defaultHistoryDir)

proc versionPath*(dir, id: string): string = dir / (id & ".json")
proc headPath*(dir: string): string = dir / "HEAD"

proc writeHead*(dir, id: string) =
  createDir(dir)
  writeFile(headPath(dir), id & "\n")

proc saveVersion*(dir: string, v: Version) =
  ## Persist one accepted generation, then point HEAD at it.
  createDir(dir)
  writeFile(versionPath(dir, v.id), $v.toJson)
  writeHead(dir, v.id)

proc loadGraph*(dir: string): Graph =
  ## Rebuild the session from disk. An unreadable version file is skipped with a warning
  ## rather than taking the session down; a HEAD naming a version that isn't there falls
  ## back to the last one that is.
  if not dirExists(dir): return newGraph()
  var records: seq[JsonNode]
  for path in walkFiles(dir / "v*.json"):
    try:
      records.add parseJson(readFile(path))
    except CatchableError:
      stderr.writeLine "history: skipping unreadable version file " & path
  result = fromNodes(records)
  let hp = headPath(dir)
  if fileExists(hp):
    let id = readFile(hp).strip()
    if id in result: result.checkout(id)
