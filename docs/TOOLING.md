# Editor Tooling — Secure Setup

This document is the source of truth for how language tooling is installed and trusted
across every editor used in this project. It exists because the supply-chain risk is real
and the mitigations are not obvious: a compromised language server runs arbitrary code in
your project's context with your privileges.

---

## The trust model (applies to every editor)

Two distinct trust boundaries exist in every editor setup. They are governed differently.

1. **The extension/plugin** — editor glue, mostly UI. Thin. Distributed through a store.
2. **The language server binary** — actually parses, type-checks, and (for some languages)
   runs your code. **This is the real attack surface.**

If someone compromises your language server, they execute arbitrary code in your project
context. The extension is just the messenger. Stores protect boundary #1. **Only you can
protect boundary #2** — by building the language server from source so the binary is a
pure function of source you can audit, compiled by a toolchain you already trust.

### Sandboxing by editor (extension isolation)

The store is not the only thing that varies — how much damage a rogue extension can do
depends on the editor's extension runtime:

| Editor | Extension runtime | Isolation | Consequence |
|---|---|---|---|
| **Zed** | WebAssembly (WASM) | **Strong** — sandboxed by architecture | Smallest blast radius; extension can't touch disk/network without an explicit capability grant |
| **JetBrains** | JVM | Moderate — JVM sandbox | Plugin runs in a managed runtime with a security manager |
| **VS Code** | Node.js | **None** — full OS access, unsandboxed | Arbitrary `child_process`, network, filesystem. Highest risk. Verify + audit. |
| **Neovim** | Lua (same process) | None | But every plugin is a source-visible git repo — full transparency |
| **Emacs** | Elisp (same process) | None | But every package builds from source via MELPA — full transparency |

**The takeaway:** VS Code's model is the riskiest (unsandboxed Node.js), which is exactly
why verified publishers and source auditing matter most there. Zed's WASM model is the
safest by architecture. Neovim/Emacs trade isolation for transparency.

### What "verified" means per store

| Store | What the badge means | What it does NOT mean |
|---|---|---|
| Microsoft Marketplace (VS Code) | Publisher owns the domain (blue check) | Code audit, malware-free, safe behavior |
| JetBrains Marketplace | Reviewed by JetBrains team | Guaranteed vulnerability-free |
| Zed extensions | Reviewed before publish | Guaranteed safe |
| MELPA (Emacs) | Built from source commit | Build is reproducible, code is visible |

**No store audits the language server binary.** That's on you.

### The secure hierarchy (universal, in order)

1. **Build the language server from source** — you own the binary. This is the single
   highest-leverage step.
2. **Install extensions only from the editor's official store** — never sideload a
   `.vsix` / `.jar` / random archive through your browser (binary-decoded-as-text
   corruption is the least of the risks).
3. **Verified publishers only** — the language team or a known maintainer.
4. **Pin versions** — don't float to latest. Update deliberately after reviewing changes.
5. **Audit** — read the extension's activation entry; check for unexpected network or
   process calls. A language extension should only spawn its own server binary.

---

## Per-editor secure setup

### VS Code

**Risk:** Unsandboxed Node.js. Verify publishers, audit source, build LSP from source.

```sh
# The 'code' CLI must be the real one, not an 'open -a' alias.
# If `code --version` prints nothing, install the CLI:
#   Cmd+Shift+P → "Shell Command: Install 'code' command in PATH"
# Then install from the Marketplace (signed, verified):
code --install-extension nim-lang.nim        # publisher: nim-lang (verified)
code --install-extension leanprover.lean4    # publisher: leanprover (verified)
```

**Hardening (`settings.json`):**
```json
{
  "extensions.autoUpdate": false,
  "extensions.autoCheckUpdates": false,
  "extensions.verifyRecommendations": true
}
```
Disable auto-update. Update deliberately after you've reviewed what changed.

**The Nim LSP is not installed by the extension** — the extension is glue. You must build
the server yourself (see "The language servers" below).

### JetBrains (PyCharm / IntelliJ)

**Risk:** JVM sandbox (moderate). Use the official Marketplace, verified publishers.

- Preferences → Plugins → Marketplace → search → install.
- There is no Nim plugin for JetBrains that is actively maintained and verified. The
  supported path for Nim is VS Code / Neovim / Emacs with the language server. If you need
  JetBrains, use it for Python (the verified `Python` plugin by JetBrains) and drive Nim
  through `nim check` on the CLI.

### Zed

**Risk:** WASM sandbox (strongest isolation). Extensions are capability-gated by architecture.

- Zed → Extensions → search → install.
- Zed's extension model means a rogue extension cannot silently read your `~/.ssh` or
  phone home — it must be granted those capabilities, and the runtime enforces it.
- Language support: Zed uses LSP servers you provide. Point it at the source-built
  `nimlangserver` (see below).

### Neovim

**Risk:** No sandbox, but full transparency — every plugin is a git repo you can read.

- Plugin manager: `lazy.nvim` (pinned commits in `lazy-lock.json`).
- LSP: `nvim-lspconfig` + `mason.nvim`. **Mason downloads prebuilt binaries** — this is the
  trust boundary. Either:
  - (a) Build `nimlangserver` from source and point `lspconfig` at the binary directly, or
  - (b) Use Mason but verify the checksum against the upstream release you trust.
- Pin plugin commits in `lazy-lock.json`. Review updates before applying.

### Emacs

**Risk:** No sandbox, but MELPA builds every package from source — full transparency.

- `use-package` with `:pin` for reproducibility.
- LSP: `lsp-mode` or `eglot`, pointed at the source-built `nimlangserver`.
- Packages compile from the source commit you pin; nothing is a opaque binary blob.

---

## The language servers (this is the part that matters)

Everything above is glue. This is the trust boundary. **Build these from source — do not
take a maintainer's prebuilt upload.**

### Nim — `nimlangserver`

```sh
# 1. The compiler + package manager, via Homebrew (signed, auditable, version-pinned):
brew install nim        # provides `nim` and `nimble`

# 2. Build the language server from source (the binary every editor will run):
nimble install nimlangserver

# 3. It lands here; ensure it's on PATH:
~/.nimble/bin/nimlangserver --version
```

After this, point every editor's Nim extension at `~/.nimble/bin/nimlangserver`. The
extension is now a diagnostics client around a server you compiled from source you can
audit: <https://github.com/nim-lang/langserver>.

### Lean 4 — `lean`

Already installed via `elan` (the official toolchain manager):

```sh
~/.elan/bin/lean --version
```

`elan` pins a specific Lean version via `lean-toolchain` files — reproducible by design.
The VS Code `leanprover.lean4` extension and Neovim `lean.nvim` both talk to this binary.

---

## What to never do

- **Never sideload** an extension through your browser (`.vsix`, `.jar`, `.vsix` from a
  release page). This is how binaries arrive corrupted (binary-decoded-as-text) and how
  unsigned, tampered builds land. Install through the editor's store or its CLI.
- **Never float to latest** on language servers. Pin, pin, pin.
- **Never trust a "verified" badge as a code audit.** It only means domain ownership.
- **Never run a prebuilt LSP binary you didn't build or verify the checksum of.** The
  language server is the code that parses and runs your code.

---

## Verification

Run `scripts/audit_tooling.sh` to check the current state of every editor, extension, and
language server against this document's policy. It reports what's source-built vs.
prebuilt, what's pinned vs. floating, and flags deviations.
