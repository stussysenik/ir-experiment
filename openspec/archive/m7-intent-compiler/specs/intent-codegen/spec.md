# intent-codegen — deterministic IR → Swift App Intents emitter

## ADDED Requirements

### Requirement: Pure, deterministic Swift emission

`src/gen/intents.nim` SHALL expose `generateSwift(doc): seq[(filename, contents)]`
— pure (no I/O, clock, or randomness), compiling on both backends — emitting one
`AppIntent` struct per intent (typed `@Parameter`s from the declared param types,
never inferred from values; `perform()` calling `IRRuntime.dispatch`), one
`AppShortcutsProvider`, and a static `IRRuntimeSupport.swift` bridge stub so the
output set typechecks standalone.

#### Scenario: Byte-identical golden output

- **WHEN** `generateSwift` runs twice on the meal-shamer fixture, on either backend
- **THEN** the output is byte-identical to `fixtures/golden/intents/` (asserted by
  equality, not pattern matching), with titles string-escaped

### Requirement: Toolchain verification gate

`scripts/verify.sh m7` SHALL run milestones m1–m6 first, then emit from the
fixture, diff against golden files, and — when a Swift toolchain is present —
`swiftc -typecheck` the emitted set against the AppIntents framework (macOS 13+
target). Without a toolchain it SHALL print a clear skip message and exit 0.

#### Scenario: Green gate with toolchain

- **WHEN** `scripts/verify.sh m7` runs on a host with `swiftc` and the macOS 13+ SDK
- **THEN** the emitted Swift typechecks and the script exits 0

#### Scenario: Graceful skip without toolchain

- **WHEN** `scripts/verify.sh m7` runs on a host without `swiftc`
- **THEN** golden-file checks still run, the typecheck step prints a skip message,
  and the script exits 0
