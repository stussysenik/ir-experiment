# Session Worksheet — what moved the needle

Quick proven-moves log (Steve-Jobs-disciple mode: only things that actually
ship product, re-read between sessions so we never re-derive a settled answer).

| date | move | verdict | evidence |
|------|------|---------|----------|
| 2026-08-12 | M10 cold-invocation gate (`scripts/m10.sh`) — store rev advances out-of-process | ✅ PROVEN | `scripts/m10.sh` exits 0; rev 0→1→2 |
| 2026-08-12 | Theme must stay on `:root` (app palette); dark chrome uses parallel `--chrome-*` tokens | 🔐 LOCKED | `e2e/theme-swap.spec.ts` reads `--bg` from `document.documentElement`, expects `#f3e4cf`→`#ffffff`. Moving the app palette off `:root` breaks it. |
| 2026-08-12 | Workbench = layout restructure, NOT a panels rewrite. Keep every `#dt-*` ID. | 🔐 LOCKED | `e2e/panels.spec.ts` pins `#dt-prompt #dt-mode #dt-generate #dt-cancel #dt-status #dt-activity #dt-timeline #dt-inspect #dt-tab-ir`. Relayout CSS + reparent, don't rebuild. |

| 2026-08-13 | Surface desktop preview switcher — Desktop/Tablet/Mobile segmented control reflows the tiling layout inside a centered `.surface-frame` bezel | ✅ PROEN | `e2e/surface.spec.ts` 6/6; `solve()` runs against a centered sub-rect from `screenRect()`, so panes land in the bezel with no per-pane offset. `web/surface.html` boots it via `bootDesktopDefault` (separate from the IR app, which owns `#root` in `index.html`). |
| 2026-08-13 | `app.nim boot()` install mode MUST stay `"boot"` | 🔐 LOCKED | `e2e/live-store.spec.ts:50` asserts `install.mode == "boot"`. Extracting a `mountIRApp()` helper and flipping the string to `"mount"` regresses it — caught by the suite, reverted. Don't change the mode string when refactoring boot. |

## Active law (don't violate without updating this file)
- App palette (`--bg --surface --primary --accent --text --muted`) lives on
  `:root` = `document.documentElement`. Set there by `dom.nim applyTheme`.
- Dark workbench chrome reads a SEPARATE `--chrome-*` token set, also defined
  on `:root` as static defaults in `app.css`. No token name collision.
- `data-bind`, `data-screen`, `#root`, `#dt*` IDs are load-bearing for e2e.
- Surface desktop is a SEPARATE surface from the IR app: it boots from
  `web/surface.html` → `web/surface.js` → `bootDesktopDefault`. The IR app
  (`index.html` → `app.js`) owns `#root` in the main build. Don't conflate them.
- Nim JS-backend gotcha: a closure cannot capture `result` (memory-safety
  error) — bind to a `let` local first. `cstring` does not concat with `&` —
  wrap with `$`.
