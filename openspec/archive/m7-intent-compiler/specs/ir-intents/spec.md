# ir-intents — named, parameterized entry points in the IR contract

## ADDED Requirements

### Requirement: Top-level `intents` capability surface

The IR SHALL accept an optional top-level `intents` map (a v0.1 additive
extension). Each intent SHALL be `{ title: string, params?: map, run: Action[] }`
where param types are closed to `string | int | bool`, intent ids and param names
match `^[a-z][a-zA-Z0-9]*$`, and `run` uses the existing closed action vocabulary.
The parser SHALL reject violations with JSON-path-qualified errors.

#### Scenario: Valid intents parse

- **WHEN** the meal-shamer fixture declares `markCooked` with an int param
  `mealIndex` whose `run` sets `meals[$params.mealIndex].cooked`
- **THEN** parsing succeeds on both the C and JS backends and the intent is
  addressable by id

#### Scenario: Violations are rejected with pathed errors

- **WHEN** a document declares an unknown param type, references an undeclared
  `$params.x`, uses `$params.` outside any intent, or uses an invalid identifier
- **THEN** parsing fails and the error message contains the offending JSON path

### Requirement: Runtime intent dispatch

The runtime SHALL execute intents via `runIntent(doc, store, id, args, fx)`:
unknown id, missing/extra/mistyped args are pathed errors; declared params enter
action scope as `$params.<name>` (resolvable by `$bind` and dynamic index); the
action list runs through the existing interpreter with injectable effects. The JS
build SHALL expose `window.__runIntent(id, argsJson)`.

#### Scenario: External dispatch drives the rendered UI

- **WHEN** the meal-shamer app is mounted and `__runIntent("markCooked",
  {"mealIndex": i})` is invoked with no button tap
- **THEN** `meals[i].cooked` becomes true, the gold star renders, and derived
  collections (grocery list) recompute — asserted by an automated e2e check

#### Scenario: Argument validation

- **WHEN** dispatch is called with an unknown id, a missing param, an extra arg,
  or a wrongly typed value
- **THEN** the runtime reports a pathed error and the store is not mutated
