# KCode — Architecture

KCode is a fully local controller for coding agents (Claude Code, Codex, Cursor, OpenCode, Devin, Grok, Hermes, fx, Pi, Antigravity, Muse Code). Everything is written in **Rust**, with a **[zgx](https://zgx.kcode.sh)** desktop UI (native Rust host + hot-reloading Luau interface). There is no backend: no account, sign-in, cloud sync, hosted sandboxes, self-update feed or telemetry.

**Core pillars:**
- **Local only:** sessions and workspace metadata are Loro CRDT documents persisted in SQLite under the data directory (`~/.kcode`, `%LOCALAPPDATA%\KCode` on Windows, `~/.kcode-staging` for dev builds). The engine always starts in `WorkspaceScope::Local`, so the sync, relay and cloud transports that remain in the code are never opened.
- **ZGX desktop app (`apps/zgx`):** the desktop app for macOS (Apple silicon, macOS 13+), Linux, and Windows is built on `zgx` — a GPU-rendered Rust host running a hot-reloading Luau UI (`apps/zgx/ui/`) with first-class templates, signed plugins, and separated themes.
- **Headed or headless:** the desktop app talks to a detached background `kcode-engine` process over localhost IPC; machines without a display run the same engine headless (`kcode headless`).

## 1. Topology

```
zgx UI (Rust + Luau) ── localhost WebSocket IPC (127.0.0.1) ── kcode-engine ── agent CLIs / SDKs
                                                                     │
                                                         SQLite + Loro docs in ~/.kcode
```

- **Engine (`crates/engine`, binary `kcode-engine`):** pure Rust daemon that runs coding agents, owns terminals, repos/worktrees, checkout diffs, local previews, plugin verification/services, MCP tools, and Loro doc hosting. Fully functional headless.
- **Desktop UI (`apps/zgx`, packaged as `kcode`):** zgx viewport rendering engine state over local WebSocket IPC. Does not link the engine. Organized around **spaces** (folders, grouped by git repository identity in the sidebar) with multi-pane split chats (up to 6 side-by-side in the default **KCode v3** template, or single-page in **KCode v2**), a session companion panel (files, git changes, terminals, browser, previews), customizable templates, signed plugins, and data-only themes.

### Headed / headless
Packaged builds ship the ZGX app binary (`kcode`) alongside the engine helper (`kcode-engine`, built from `apps/kcode`):

- **CLI dispatch (`crates/cli`):** `kcode` handles `--version`, `daemon`, and help directly, and delegates engine subcommands (`headless`, `status`, `mcp`, `plugin`, `template`, etc.) to the bundled engine helper beside it (`kcode_cli::Engines::Helper`): `KCode Engine` inside `KCode.app/Contents/MacOS/` on macOS, `kcode-engine` beside `kcode` on Linux, and `beta/<version>/engine/kcode.exe` on Windows. The standalone `apps/kcode` `kcode` binary links the engine in-process (`Engines::InProcess`) for headless CLI usage and opens no window.
- **Windowed launch (`apps/zgx/src/engine/manager.rs`, `crates/launch`):** if an engine is already listening on the IPC port (`27654` / `~/.kcode` in release builds; `27871` / `~/.kcode-staging` in dev builds by default), `kcode` connects to it. Otherwise it spawns the background engine detached (own session/process group, no inherited pipes) so on macOS privacy permissions stay attributed to the app. Closing or quitting the app leaves the engine and all running sessions alive. The engine exits once idle if its app is moved to the Trash or uninstalled, and rotates its log to `.old` past 64 MB.
- **Desktop notifications** are the engine's (`desktop_notify.rs`): finished runs, questions, failures and agent updates keep arriving with the app closed. Clicking a banner opens the chat via `kcode://notification/…` (`apps/zgx/src/links.rs`).
- **`kcode headless`** — engine only, serving its local profile over localhost IPC. `kcode daemon start` installs it as a launchd (`com.kense.kcode`) or systemd (`kcode.service`) user service.

### Data layout

| Path | Contents |
| --- | --- |
| `{data_dir}/profiles/local/` | session snapshots, registry snapshot, run journals |
| `{data_dir}/profiles/local/uploads/` | attachment cache |
| `{data_dir}/local-profile.json` | stable local identity |
| `{data_dir}/worktrees/` | managed git worktrees |

Device-scoped resources (agent credentials/accounts, plugins/templates/themes, UI settings) live alongside under the same data directory.

## 2. Data model — all Loro

Two persistent doc kinds, persisted locally:

1. **Session doc** (per chat) — the transcript + durable command queue (`crates/doc`): `meta` map, `messages` list (parts as list-of-maps with **LoroText bodies**), `commands` list with ledger rules (append-only entries, host-only outcomes, dedupe/TTL/supersede evaluation). Continuation splitting at 256 KB, render-only tool parts (full inputs stay in the local run journal), tail/diff sidecars.

2. **Workspace registry doc** — stores spaces, the chats index (`id`, `title`, `archived`, `cwd`, `branch`, `checkoutId`, `spaceId`, `lastSeenAt`, `lastMessagePreview/At`, `config`), session-status rows, and checkout-diff summary pointers. Each space carries a repository identity (the trunk's root commit, falling back to the normalized origin remote, then a common-git-dir hash) that groups clones and worktrees of one repository in the sidebar.

3. **Mirror layer (`crates/doc`)** — typed Rust structs over Loro with incremental application of `doc.subscribe` diffs into cached state and per-entry change deltas streamed over `WatchDocMessages`.

### Command plane
Send/steer/interrupt/respondInput are durable command entries in the session doc (`QueueCommand`), executed by the engine (mark-processed BEFORE execute; steer with no live run dispatches as the next turn).

## 3. Repository & Cargo workspaces

KCode uses **two Cargo workspaces** so `apps/zgx` can carry zgx's `[patch.crates-io]` (`winit`, `wgpu-hal`, `accesskit_*`) without affecting the root workspace. Crates share the `kcode-*` prefix.

```
kcode/
  Cargo.toml                       # root workspace (engine, CLI, shared crates)
  assets/                          # shared fonts, icons, file icons, sounds
  apps/
    zgx/                           # DESKTOP APP (standalone Cargo workspace)
      Cargo.toml                   # kcode-zgx binary; links UI-free shared crates, no engine
      src/                         # Rust host: windows, IPC, engine manager, bridges, plugins/templates
      ui/                          # hot-reloading Luau UI: app.luau, gallery.luau, ds/, screens/, locales/
      plugins-builtin/             # built-in plugins: git, github, parallax-scenes
      plugins-dev/                 # example plugins
      docs/                        # composer, plugins, templates, themes, i18n specs
    kcode/                         # `kcode-engine` binary + headless CLI `kcode` binary (no window)
  crates/
    proto/          kcode-proto    # wire types, RPC envelopes, capabilities, pure shared view derivations
    doc/            kcode-doc      # session-doc + workspace-registry schemas, mirror layer, continuations, ledger
    sync/           kcode-sync     # Loro doc store (SQLite DocsStore)
    harness/        kcode-harness  # Harness trait + native/ACP drivers for 11 agents + mock
    engine/         kcode-engine   # sessions engine, doc host, repos/diffs, terminals, plugin host
    rpc/            kcode-rpc      # typed req/resp/stream over WS + in-memory sockets
    cli/            kcode-cli      # shared CLI parser & dispatch (`Engines::Helper` in zgx, `Engines::InProcess` in apps/kcode)
    launch/         kcode-launch   # detached engine spawning and bundle/helper resolution
    update/         kcode-update   # install layout helpers (self-update is disabled)
    notify/         kcode-notify   # desktop notification formatting & `kcode://` link payloads
    mcp/            kcode-mcp      # KCode's MCP server (chats, plugins, templates, themes, visuals, commands)
    plugin-guard/   kcode-plugin-guard  # shared plugin path, program, and network guardrails
    theme/          kcode-theme    # source-neutral theme catalog, VS Code compiler, contrast hardening
    preview/        kcode-preview  # local dev-server discovery and preview proxying
    preview-label/  kcode-preview-label # preview process labeling & command redaction
    term/           kcode-term     # renderer-free alacritty_terminal state machine + echo predictor
    syntax/         kcode-syntax   # tree-sitter syntax highlighting
    markdown/       kcode-markdown # markdown parsing/layout
    text/           kcode-text     # analytic text measurement and line layout (rustybuzz)
    zatex/          zatex          # OpenType MATH-table LaTeX layout engine
    visual/         kcode-visual   # sandboxed Luau runtime for agent `show_visual` scripts
    visual-gpu/     kcode-visual-gpu # offscreen wgpu renderer for agent visual shaders & 3D scenes
    voice/          kcode-voice    # desktop-local optional Parakeet v3 speech-to-text dictation
  dist/                            # platform icons, Info.plist, entitlements, Windows installer (.iss/.rc), .desktop
  scripts/                         # packaging, smoke rigs, profiling
  docs/                            # design docs, references, performance notes, research records
```

## 4. Desktop UI (`apps/zgx`)

Detailed developer guide: [`apps/zgx/README.md`](apps/zgx/README.md).

- **Host + Luau split:** the Rust host (`apps/zgx/src/`) creates windows, registers fonts, manages the engine (`src/engine/manager.rs`), speaks local WebSocket IPC (`src/engine/rpc.rs`), handles files/git/terminals/previews/visuals/dictation/appshots, and runs the plugin/template runtime. The UI (`apps/zgx/ui/`) is written in strict-mode Luau and hot-reloads in place on save while preserving state. Packaged builds ship `ui/` and `plugins-builtin/` alongside the binary (`Contents/Resources/` on macOS, beside `kcode` on Linux, `beta/<version>/` on Windows).
- **Design system & reactivity (`apps/zgx/ui/ds/`):** token-driven components built with `ui.variants` and enforced by `ui.theme.strict("warn")` (`ZGX_DESIGN_LINT=error`). Data updates in place through keyed `ui.each` and live functions/states rather than rebuilding subtrees. `cargo run --release -- gallery` runs the interactive component workbench.
- **Templates (`apps/zgx/docs/templates.md`):** whole-interface overrides stored in `<data>/templates/<id>/`. Ships with **KCode v3** (default: rounded inset cards and split chats up to 6 side by side) and **KCode v2** (classic single-page layout). Templates created or modified via agents run as restricted **previews** until explicitly kept; safe mode (holding Option at launch, or View → Use KCode v3) always restores KCode's own UI.
- **Plugins (`apps/zgx/docs/plugins.md`, `apps/zgx/plugins-dev/README.md`):** folders in `<data>/plugins/<id>/` with `kcode-plugin.json` and `init.luau` (plus optional headless `service.luau` run by the engine). The engine verifies Ed25519 signatures against this device's keys, tracks user consent, and publishes immutable snapshots (`WatchPlugins`). The app loads only those snapshots with explicit zgx capability grants, an isolated consent window, per-plugin SQLite, and agent MCP tools.
- **Themes (`apps/zgx/docs/themes.md`):** color palettes separated from templates, backed by `kcode-theme::catalog`, with imported VS Code color themes, independent light/dark choices, and automatic contrast checks.
- **Transcript & rich content:** virtualized transcript with block-level incremental markdown streaming, syntax highlighting, LaTeX math (`zatex`), Mermaid diagrams, sandboxed Luau agent visuals and 3D scenes, and image attachments with lightbox.
- **Composer (`apps/zgx/docs/composer.md`):** send/queue/steer/stop flow, per-chat drafts and image attachments, `@` mentions, question/approval panel, harness/model/effort/access pickers, optional on-device dictation, and macOS Appshots capture.
- **Terminals & embedded browser:** `ui.terminal` bridged to the engine's PTYs (Ghostty-rendered on macOS), and native webviews (WKWebView, WebView2, WebKitGTK) in the companion panel.
- **Localization (`apps/zgx/docs/i18n.md`):** ICU MessageFormat (`ui/locales/en.json`, `zh-Hans.json`).

## 5. Engine (`crates/engine`, `crates/harness`, `crates/mcp`)

Engine async runtime is **tokio** throughout:

- **Sessions engine:** per-session broadcast hub, on-disk run journal (resumable `seq` replay, crash recovery), persistent steerable sessions (steering mailbox at step/turn boundaries, background subagent/process tracking, stall/idle handling).
- **Doc host:** per-chat handle, streamed assistant writes at 120 ms commits, command draining with mark-before-execute idempotence in SQLite (`docs.sqlite`), diff sidecar publishing.
- **Harnesses (`crates/harness`):** one `Harness` trait over native and ACP drivers plus `MockHarness`:
  - **Native drivers:** Claude Code (`claude` stream-json), Codex (`codex app-server` JSON-RPC), Cursor (pinned `@cursor/sdk` shim), OpenCode (`opencode serve` HTTP/SSE), Pi (JSONL RPC), Muse Code (`muse serve` MSP JSON-RPC).
  - **Shared ACP driver (`AcpHarness`):** Devin, Grok, Hermes, fx, Antigravity.
  - Explicit user-triggered CLI installation (`crates/harness/README.md`).
- **Repos, worktrees & diffs:** `git` subprocess operations, managed worktrees under `~/.kcode/worktrees`, filesystem watchers + periodic repair, bounded checkout diffs, workspace search via `fff-search`.
- **Terminals (`crates/engine/src/terminals/`):** `portable-pty` sessions (1 MB replay buffer, detach ≠ close, Job Objects on Windows).
- **Plugin host & MCP server:** Ed25519 signature verification, snapshot staging, headless plugin services, guardrails (`kcode-plugin-guard`), and KCode's MCP server exposing chat, plugin, template, theme, visual, and command tools to agents.
- **Agent accounts:** multi-account credential-slot management for the agents' own providers, usage/rate-limit probes, OAuth flows.
- **Local previews (`crates/preview`):** automatic discovery and proxying of local dev servers.

## 6. Deliberate design decisions

- **No backend:** the edge Worker, mobile clients, hosted Cloud sandboxes, self-updater, hosted model list and crash reporting were removed. Code paths that would reach them stay compiled but are unreachable because the engine never leaves `WorkspaceScope::Local` and has no edge URL or sign-in client.
- **Two Cargo workspaces:** `apps/zgx` stays outside the root Cargo workspace so zgx's upstream crate patches stay isolated from the engine, while still depending on shared UI-free root crates by path.
- **One name throughout:** crates (`kcode-*`), the plugin SDK (`kcode.luau`, `kcode-plugin.json`, the Luau `kcode.*` API), built-in theme IDs (`kcode-light`, `kcode-dark`) and `KCODE_*` environment variables all carry the KCode name. Plugins and templates written for Zeron (`zeron-plugin.json`, `zeron.*`) need renaming to load.
