#!/usr/bin/env bash
# The single definition of done. `scripts/verify.sh mN` runs milestone N's acceptance
# checks plus all earlier ones. Exit 0 = that milestone is green.
set -euo pipefail

export PATH="$HOME/.local/bin:$HOME/.nimble/bin:$PATH"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

step() { printf '\n\033[1m▶ %s\033[0m\n' "$*"; }
ok()   { printf '\033[32m✓ %s\033[0m\n' "$*"; }

# ---------------------------------------------------------------------------
m1() {
  step "M1.1  schema validity of the reference fixture"
  node scripts/validate.mjs
  ok "reference fixture matches schema/ir.schema.json"

  step "M1.2  core test suite on the C backend (nim c -r)"
  nim c -r --hints:off tests/test_core.nim
  ok "C backend core tests pass"

  step "M1.3  core test suite on the JS backend (nim js + node)"
  nim js --hints:off -d:nodejs -o:tests/test_core.js tests/test_core.nim
  node tests/test_core.js
  ok "JS backend core tests pass"
}

# ---------------------------------------------------------------------------
m2() {
  step "M2.1  build the web app (nim js -> web/app.js)"
  nim js --hints:off -o:web/app.js src/app.nim
  ok "app.js built"

  step "M2.2  Playwright suite (renderer flow)"
  npx playwright test e2e/meal-shamer.spec.ts
  ok "renderer e2e pass"
}

# ---------------------------------------------------------------------------
m3() {
  step "M3.1  Playwright theme-swap suite (styles + voice change, zero structural diff)"
  npx playwright test e2e/theme-swap.spec.ts
  ok "theme-swap e2e pass"
}

# ---------------------------------------------------------------------------
m4() {
  step "M4  native shell build + generation-loop scorecard"
  bash scripts/m4.sh
  ok "M4 checks pass"
}

# ---------------------------------------------------------------------------
m5() {
  step "M5.c  state-preserving morph e2e (cook a meal → __remountIR → cooked survives)"
  npx playwright test e2e/morph.spec.ts
  ok "morph e2e pass"

  step "M5  provider layer + Cerebras scorecard + native shell build"
  bash scripts/m5.sh
  ok "M5 checks pass"
}

# ---------------------------------------------------------------------------
m6() {
  step "M6.d  devtools panels e2e (activity log, edit-graph timeline, inspector)"
  npx playwright test e2e/panels.spec.ts
  ok "panels e2e pass"

  step "M6  threaded shell + edit graph + persistence + event stream"
  bash scripts/m6.sh
  ok "M6 checks pass"
}

# ---------------------------------------------------------------------------
m7() {
  step "M7.b  intent dispatch e2e (__runIntent drives the rendered app — no button tapped)"
  npx playwright test e2e/intents.spec.ts
  ok "intents e2e pass"

  step "M7  capability surface: contract, dispatch, and the Swift compiler"
  bash scripts/m7.sh
  ok "M7 checks pass"
}

# ---------------------------------------------------------------------------
m8() {
  step "M8.d  the renderer is a projection of the shared store (external write → redraw)"
  npx playwright test e2e/live-store.spec.ts
  ok "live-store e2e pass"

  step "M8  the shared store: cross-process dispatch, and Swift actually running it"
  bash scripts/m8.sh
  ok "M8 checks pass"
}

# ---------------------------------------------------------------------------
m9() {
  step "M9  the bundle: a signed .app whose intents LaunchServices has indexed"
  bash scripts/m9.sh
  ok "M9 checks pass"
}

# ---------------------------------------------------------------------------
m10() {
  step "M10  cold invocation: the OS moves the app out-of-process from cold"
  bash scripts/m10.sh
  ok "M10 checks pass"
}

# ---------------------------------------------------------------------------
m11() {
  # 11.a/11.b — diff/patch core + structural diff (T1/T2): C + JS
  step "11.a  diff/patch core (C)"
  nim c -r --hints:off tests/test_diff.nim
  ok "test_diff C"
  step "11.a  diff/patch core (JS)"
  nim js --hints:off -d:nodejs -o:tests/test_diff.js tests/test_diff.nim
  node tests/test_diff.js
  ok "test_diff JS"

  # 11.b — graph emPatch (T3): C + JS
  step "11.b  graph emPatch (C)"
  nim c -r --hints:off tests/test_graph.nim
  ok "test_graph C"
  step "11.b  graph emPatch (JS)"
  nim js --hints:off -d:nodejs -o:tests/test_graph.js tests/test_graph.nim
  node tests/test_graph.js
  ok "test_graph JS"

  # 11.c — single emitter consolidation (T4): C + JS
  step "11.c  single emitter (C)"
  nim c -r --hints:off tests/test_v0_export.nim
  ok "test_v0_export C"
  step "11.c  single emitter (JS)"
  nim js --hints:off -d:nodejs -o:tests/test_v0_export.js tests/test_v0_export.nim
  node tests/test_v0_export.js
  ok "test_v0_export JS"

  # 11.d — patch-aware loop (T5): C only (monotimes/getJsTicks undefined under node, pre-existing)
  step "11.d  patch-aware loop (C)"
  nim c -r --hints:off tests/test_genloop.nim
  ok "test_genloop C"

  # 11.e — Notion live sync (T6): C backend, offline (FakeNotionTransport — no secrets/network)
  step "11.e  Notion sync (C)"
  nim c -r --hints:off tests/test_notion.nim
  ok "test_notion C"
}

MILESTONE="${1:-}"
case "$MILESTONE" in
  m1) m1 ;;
  m2) m1; m2 ;;
  m3) m1; m2; m3 ;;
  m4) m1; m2; m3; m4 ;;
  m5) m1; m2; m3; m4; m5 ;;
  m6) m1; m2; m3; m4; m5; m6 ;;
  m7) m1; m2; m3; m4; m5; m6; m7 ;;
  m8) m1; m2; m3; m4; m5; m6; m7; m8 ;;
  m9) m1; m2; m3; m4; m5; m6; m7; m8; m9 ;;
  m10) m1; m2; m3; m4; m5; m6; m7; m8; m9; m10 ;;
  m11) m1; m2; m3; m4; m5; m6; m7; m8; m9; m10; m11 ;;
  *) echo "usage: scripts/verify.sh m1|m2|m3|m4|m5|m6|m7|m8|m9|m10|m11" >&2; exit 2 ;;
esac

printf '\n\033[1;32m=== %s GREEN ===\033[0m\n' "$MILESTONE"
