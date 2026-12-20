# KCode

**The local-first command center for all your coding agents — with visual military-grade multi-agent orchestration, 13 built-in engineering skills, and a native K toolchain out of the box.**

*English | [简体中文](README.zh-CN.md)*

[![Latest Release](https://img.shields.io/github/v/release/kense-labs/kcode?display_name=tag)](https://github.com/kense-labs/kcode/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

![KCode Desktop Workspace](docs/media/readme/workspace-k-coding.png)

## Why KCode?

Modern AI coding workflows are fragmented across CLIs, editors, ad-hoc prompts, and cloud wrappers. **KCode** unifies **Claude Code, Codex, Cursor, OpenCode, Devin, Grok, Hermes, Pi, Oh My Pi, Antigravity, Muse Code, and fx** inside a single native Rust + hot-reloading Luau (`zgx`) desktop workstation that runs **100% locally** on your machine:

- **Zero cloud lock-in, zero telemetry**: No account, no sign-in, no cloud sync. Chats, projects, settings, and credentials stay strictly inside `~/.kcode` (`%LOCALAPPDATA%\KCode` on Windows).
- **Visual 7-Billet Command Orchestration**: Turn multi-agent engineering into a clear, deterministic command hierarchy (`O` Commander → `B` Assault & `R` Recon → `M` Integrator & `S` Chief of Staff, plus `I` Intel Specialist & `D` Archivist). Bind any billet to a specific **Harness + Model**, or leave it on **Auto** to automatically pick a working, signed-in fallback.
- **13 Built-in Tactical Skills (Zero Setup)**: Ships with all **12 Kburn campaign skills** (`$k-init`, `$k-goal`, `$k-plan`, `$k-task`, `$k-go`, `$k-loop`, `$k-yolo`, `$k-status`, `$k-progress`, `$k-review`, `$k-wiki`, `$k-clean`) plus **`$klang`** — materialized atomically, localized in English and Simplified Chinese, available across every harness via `/` and `$` composer completion or one-click launch from Settings.
- **K-First Engineering & Built-in K Toolchain + LSP + MCP**: Unless you specify another language or open an existing foreign-language repository, KCode defaults agents to the **K language** (`klang`) and Kense engineering discipline (zero `vendor/` copying, declarative `k.kcl` dependencies, real verification). Ships with a managed K compiler (`k`), Language Server (`k lsp`, LSP 3.17), and built-in `klang` MCP server (10 tools: `k_toolchain_info`, `k_check`, `k_claims`, `k_test`, `k_run`, `k_build`, `k_format`, `k_doc`, `k_project`, `k_lsp`) auto-attached to every agent session.
- **Built for Real Engineering Workflows**: Goal mode with explicit token budgets, real-time context breakdown, composer prompt history, multi-project workspace management, native Ghostty terminals, built-in Git & GitHub plugins, system notifications, and full English / Simplified Chinese localization.

---

## Product Highlights

### 1. Visual Special Forces Command Orchestration

Configure how your agents collaborate in **Settings → Orchestration**. Each of the 7 command billets has a clear write boundary (orchestrate-only, code-write, integration-only, docs-only) and animated command-flow connectors showing dispatch, convergence, escalation, and chronicle paths. Customize any node's Harness and Model independently, or let Auto mode guarantee a working default.

![KCode Command Orchestration Workflow](docs/media/readme/orchestration-workflow.png)

### 2. Built-in Kburn Tactical Skills Arsenal

All 12 Kburn workflow skills are organized into three operational phases (**Setup & Planning**, **Execution & Continuous Loops**, **Sitrep, Review & Knowledge**) and can be inserted directly into the chat composer with one click — or invoked from any harness via `/k-` or `$k-` with full bilingual descriptions. Project-level and user-level skills cleanly override built-ins whenever needed.

![KCode Built-in Kburn Skills Arsenal](docs/media/readme/builtin-skills-arsenal.png)

### 3. Native K Language Stack, LSP 3.17 & `klang` MCP

KCode bundles and resolves the native **K** compiler (`k`), standard library, runtime, `k lsp` Language Server, and the native stdio `klang` MCP server (`kcode-engine klang-mcp`). Agents can type-check, verify bounds/claims, run tests, inspect LSP symbols/diagnostics, and manage `k.kcl` dependencies directly — while automatically refusing `vendor/` copies.

---

## Download & Install

Prebuilt cross-platform installers and archives are published on [**GitHub Releases**](https://github.com/kense-labs/kcode/releases/latest) with a unified `SHA256SUMS.txt` manifest:

| Platform | Architecture | Artifact |
|---|---|---|
| **macOS** (13+) | Apple Silicon (`arm64`) | `kcode-<ver>-macos-arm64.dmg` / `-app.tar.gz` |
| **macOS** (13+) | Intel (`x86_64`) | `kcode-<ver>-macos-x86_64.dmg` / `-app.tar.gz` |
| **Linux** | ARM64 (`aarch64`) | `kcode-<ver>-linux-aarch64.tar.gz` (includes `install.sh`) |
| **Linux** | x86_64 (`x86_64`) | `kcode-<ver>-linux-x86_64.tar.gz` (includes `install.sh`) |
| **Windows** (11) | x86_64 (`x86_64`) | `kcode-<ver>-windows-x86_64-setup.exe` / `.zip` |
| **Windows** (11) | ARM64 (`aarch64`) | `kcode-<ver>-windows-aarch64-setup.exe` / `.zip` |

---

## Build from Source

Build the engine, then launch the native `zgx` desktop application:

```bash
cargo build -p kcode --bin kcode-engine
cd apps/zgx && cargo run --release
```

### Local 6-Platform Packaging (`kact` + QEMU)

KCode builds and verifies all 6 platform targets locally without relying on cloud CI:

```bash
scripts/build-local.sh doctor   # preflight host tools, signing identity & local QEMU guests
scripts/build-local.sh all      # build + verify macOS, Linux, and Windows (ARM64 + x86_64)
scripts/build-local.sh macos    # macOS ARM64 & x86_64 (.dmg + -app.tar.gz)
scripts/build-local.sh linux    # Linux ARM64 & x86_64 (.tar.gz)
scripts/build-local.sh windows  # Windows x86_64 & ARM64 (.zip + Inno Setup -setup.exe)
scripts/build-local.sh verify   # deep checksum, arch & manifest verification -> target/dist-<ver>/
```

See [dist/README.md](dist/README.md) and [dist/kact.md](dist/kact.md) for signing, Apple notarization, QEMU guest setup, and recovery instructions.

### Formal Verification & Automated Quality Gates

```bash
bash verification/desktop/prove.sh   # 10 Kani/CBMC harnesses + 42 Z3 SMT proofs + bounded desktop/i18n checks
bash verification/desktop/kact.sh    # 14 CLI rejection tests + 7 build fault-injection tests + 42 Z3 SMT proofs
```

See [verification/desktop/README.md](verification/desktop/README.md) for the full verification methodology and requirement traceability matrix.

## Headless (CLI)

For servers, SSH sessions, or machines without a display:

```bash
cargo build --release -p kcode --bin kcode --bin kcode-engine
target/release/kcode headless          # run the engine without a UI
target/release/kcode status            # data folder and engine status
target/release/kcode daemon start|stop|restart|status
target/release/kcode-engine klang-mcp  # run the built-in K language MCP server over stdio
```

---

Want to dive deeper? Read [ARCHITECTURE.md](ARCHITECTURE.md) and [apps/zgx/README.md](apps/zgx/README.md).

Licensed under the [MIT License](LICENSE).
