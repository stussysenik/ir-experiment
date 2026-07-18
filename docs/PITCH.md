# What we're building

**Apps are documents, not code.** An app is one JSON document (the IR) that an LLM
materializes in about a second, that a tiny runtime renders live, and that compiles to
the operating system's capability surface — so Siri can act on an app that was spoken
into existence a minute ago, even while it isn't running.

Everything below is implemented and gated by `scripts/verify.sh m9` (M1–M9 green),
except where marked. This document is positioning; `SPEC.md` is the contract.

## The one diagram

```mermaid
flowchart LR
    subgraph create ["1 · Create & evolve (seconds, not sprints)"]
        P["Say what you want"] --> LLM["LLM emits the app<br/>as one JSON document"]
        LLM --> V{"Validated against<br/>a strict contract"}
        V -- "pathed error → repair" --> LLM
        V -- valid --> IR[("The app<br/>screens · state · actions · intents")]
        IR --> GRAPH["Every edit is a version<br/>branch · time-travel · morph<br/>your data survives the morph"]
    end

    subgraph run ["2 · Run"]
        IR --> UI["Tiny native runtime<br/>renders the live app"]
    end

    subgraph os ["3 · The OS can act on it (the moat)"]
        IR --> SWIFT["Compiles to real App Intents<br/>signed .app the OS indexes"]
        SWIFT --> SIRI["Siri · Shortcuts · widgets<br/>· background automations"]
        SIRI --> STORE[("Shared store on disk<br/>locked · versioned · survives<br/>the app not running")]
        UI <--> STORE
    end
```

Read left to right, that is the pitch: **generate → morph without losing data →
the OS itself can drive the result.** Competitors that generate UI stop at box 2,
and what they hand you is code you now own. We hand you a document with laws.

## Why this is different from "gen UI"

| | Code generators (v0, Lovable, Bolt) | This runtime |
|---|---|---|
| Output | A codebase you must now maintain | One validated JSON document |
| Second prompt | Regenerates / patches code, state is gone | **Morphs the document; your data survives** |
| History | Git, if you set it up | Every accepted app is an immutable version in an edit graph — branching is free |
| Correctness | "Looks right" | Strict parser + ≤2-attempt repair loop; invalid apps cannot mount |
| The OS | Sees nothing | **The document declares intents; they compile to signed App Intents Siri can invoke — cold, with the app not running** |

The load-bearing sentence: **the IR describes system capabilities, not rendered
output.** An intent invoked by Siri and a button tapped by a finger run through the
same interpreter into the same store; the renderer is a projection of that store and
never learns intents exist. That is proven by automated gates
(`e2e/intents.spec.ts`, 8 real OS processes racing the store lock, `lsregister`'s
own answer), not by a slide.

## The demo (the generation machine)

One sitting, `build/mealshamer` (or the signed `build/MealShamer.app`):

1. **"a water intake tracker with a daily goal"** → spinner → a working app in ~1 s
   (Cerebras, ~1400 tok/s). If attempt 1 fails validation, you *watch* attempt 2
   repair it in the activity panel.
2. **"add a screen showing this week's totals"** → the app reshapes; the water you
   already logged is still there. That is the morph.
3. Click v1 in the timeline → time travel. Prompt again → you have branched.
   Nothing implements branching; it falls out of the graph.
4. Quit. From a terminal: `build/irstore dispatch <app> <intent> '{…}'`. Reopen —
   the change is there. Then the spoken version: **"Hey Siri, mark a meal cooked"**
   (hand-verified in Shortcuts.app; everything up to the microphone is CI-green).

## What it is not

- **Not a language play.** The core is pure Nim compiled to both JS and native C —
  one codebase, two backends, every core test green on both. That property is
  already bought and paid for; migrating to Haxe (or anything) would be a rewrite
  with zero user-visible delta.
- **Not a pixel generator.** No React, no framework, no arbitrary code execution in
  apps. The action vocabulary is closed on purpose: closed is what makes validation,
  morphing, and compilation to the OS possible.
- **Not (yet) games, marketplaces, or multi-user.** Personal software with the least
  possible resistance is the wedge; the capability surface is the moat.
