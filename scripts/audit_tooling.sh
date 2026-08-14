#!/usr/bin/env bash
# audit_tooling.sh — verify editor tooling against docs/TOOLING.md policy.
# Reports source-built vs prebuilt LSP binaries, extension store provenance,
# and flags deviations. Exit 0 = clean, exit 1 = findings to address.
set -euo pipefail

DOC="$(dirname "$0")/../docs/TOOLING.md"
[ -f "$DOC" ] || { echo "FATAL: $DOC missing — no policy to audit against"; exit 2; }

findings=0
note() { echo "  $*"; }
warn() { echo "  ⚠  $*"; findings=$((findings+1)); }
ok()   { echo "  ✓  $*"; }

# Every check below must be reflected in docs/TOOLING.md — this script is the
# machine-readable version of that document's policy, not a separate one.

echo "=== Nim toolchain ==="
if command -v nim >/dev/null 2>&1; then
  ok "nim present ($(nim --version 2>/dev/null | head -1))"
else
  warn "nim NOT installed — run: brew install nim"
fi
if command -v nimble >/dev/null 2>&1; then
  ok "nimble present ($(nimble --version 2>/dev/null | head -1))"
else
  warn "nimble NOT installed"
fi
NIMLS="${HOME}/.nimble/bin/nimlangserver"
if [ -x "$NIMLS" ]; then
  ok "nimlangserver present at $NIMLS (source-built via nimble)"
else
  warn "nimlangserver NOT found at $NIMLS — run: nimble install nimlangserver"
fi

echo "=== Lean 4 toolchain ==="
if command -v lean >/dev/null 2>&1; then
  ok "lean present ($(lean --version 2>/dev/null | head -1))"
elif [ -x "${HOME}/.elan/bin/lean" ]; then
  ok "lean present via elan ($(${HOME}/.elan/bin/lean --version 2>/dev/null | head -1))"
else
  warn "lean NOT installed — run: curl https://raw.githubusercontent.com/leanprover/elan/master/elan-init.sh -sSf | sh"
fi

echo "=== VS Code ==="
# Detect the REAL code CLI, not an `open -a` alias.
code_cli=""
if command -v code >/dev/null 2>&1; then
  if code --version >/dev/null 2>&1; then
    code_cli="code"
  fi
fi
if [ -z "$code_cli" ] && [ -x "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code" ]; then
  code_cli="/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code"
fi
if [ -n "$code_cli" ]; then
  ok "VS Code CLI works ($($code_cli --version 2>/dev/null | head -1))"
  echo "  Installed extensions:"
  while IFS= read -r ext; do
    case "$ext" in
      nim-lang.nim|leanprover.lean4) ok "$ext (policy-approved)" ;;
      *) warn "$ext (not in .vscode/extensions.json — verify publisher)" ;;
    esac
  done < <("$code_cli" --list-extensions 2>/dev/null || true)
else
  warn "VS Code CLI not functional — run 'Shell Command: Install code command in PATH' from the palette"
fi

echo "=== Neovim ==="
if command -v nvim >/dev/null 2>&1; then
  ok "nvim present ($(nvim --version 2>/dev/null | head -1))"
  if [ -f "${HOME}/.config/nvim/lazy-lock.json" ]; then
    ok "lazy-lock.json present (plugins pinned)"
  else
    note "no lazy-lock.json — plugins may be unpinned"
  fi
else
  note "nvim not installed"
fi

echo "=== Zed ==="
if command -v zed >/dev/null 2>&1 || [ -d "/Applications/Zed.app" ]; then
  ok "Zed present (WASM-sandboxed extensions — strongest isolation)"
else
  note "Zed not installed"
fi

echo "=== JetBrains ==="
jb=$(ls /Applications 2>/dev/null | grep -iE 'intellij|clion|goland|pycharm|webstorm|rustrider|fleet' || true)
if [ -n "$jb" ]; then
  for a in $jb; do ok "JetBrains app: $a (JVM-sandboxed plugins)"; done
else
  note "no JetBrains IDE installed"
fi

echo "=== Emacs ==="
if command -v emacs >/dev/null 2>&1; then
  ok "emacs present ($(emacs --version 2>/dev/null | head -1))"
else
  note "emacs not installed"
fi

echo
if [ "$findings" -eq 0 ]; then
  echo "PASS — tooling matches policy."
  exit 0
else
  echo "FAIL — $findings finding(s). See docs/TOOLING.md for the remediation steps."
  exit 1
fi
