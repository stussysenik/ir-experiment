// A minimal HOST for the emitted App Intents — the thing M7 said did not exist.
//
// It is not a mock of the runtime: it links the *generated* `IRRuntimeSupport.swift`, whose
// `IRRuntime.dispatch` dlopens `libirruntime` and calls `ir_dispatch`. Running this binary
// therefore executes Swift → C ABI → the Nim core's `runIntent` → the shared store on disk.
// That is the whole M7 gap, closed and made runnable.
//
// A real `MealShamerMarkCookedIntent.perform()` does exactly two things:
//
//     let argsJSON = IRArgs.encode([("mealIndex", .int(mealIndex))])
//     guard IRRuntime.dispatch("markCooked", argsJSON) else { throw ... }
//
// so this harness does the same two things, through the same encoder, rather than hand-rolling
// a JSON string beside it. What is under test is the emitted code path, not a lookalike.
//
//   irdispatch <intentId> [name:int|string|bool=value ...]
//
// AppIntents itself is deliberately not imported: an `AppIntent` cannot be *performed* outside
// a registered app bundle, and pretending otherwise is what M9 exists to actually fix.

import Foundation

func usage() -> Never {
    FileHandle.standardError.write(Data(
        "usage: irdispatch <intentId> [name:int|string|bool=value ...]\n".utf8))
    exit(2)
}

let argv = CommandLine.arguments.dropFirst()
guard let intent = argv.first else { usage() }

var pairs: [(String, IRArgValue)] = []
for spec in argv.dropFirst() {
    let halves = spec.split(separator: "=", maxSplits: 1)
    guard halves.count == 2 else { usage() }
    let decl = halves[0].split(separator: ":")
    guard decl.count == 2 else { usage() }
    let name = String(decl[0])
    let raw = String(halves[1])
    switch decl[1] {
    case "int":
        guard let value = Int(raw) else { usage() }
        pairs.append((name, .int(value)))
    case "bool":
        pairs.append((name, .bool(raw == "true")))
    case "string":
        pairs.append((name, .string(raw)))
    default:
        usage()
    }
}

// On refusal `IRSharedStore` has already written the runtime's pathed error to stderr, and the
// store was never touched — a bad call leaves no trace, across the ABI exactly as in-process.
guard IRRuntime.dispatch(intent, IRArgs.encode(pairs)) else { exit(1) }
print("dispatched \(intent) → app '\(IRRuntime.appId)'")
