# KCode

Control your coding agents (Claude Code, Codex, Cursor, OpenCode, Devin, Grok, Hermes, Pi, Oh My Pi, Antigravity, Muse Code, fx) from one app that runs entirely on your machine.

*English | [简体中文](README.zh-CN.md)*

![KCode desktop app](docs/media/readme/app-screenshot.jpg)

KCode is fully local: there is no account, no sign-in, no cloud sync and no telemetry. Chats, settings and credentials stay in `~/.kcode` (`%LOCALAPPDATA%\KCode` on Windows). The only network traffic is what your agents and the providers you configure make themselves.

## Desktop app

Build the engine, then run the desktop app (built on [zgx](https://zgx.kcode.sh): native Rust with a hot-reloading Luau UI supporting plugins, templates, and themes):

```bash
cargo build -p kcode --bin kcode-engine
cd apps/zgx && cargo run --release
```

To produce installable packages (`KCode.app` / `.dmg`, the Windows installer, the Linux tarball), see [dist/README.md](dist/README.md).

## Headless (CLI)

For machines without a display:

```bash
cargo build --release -p kcode --bin kcode --bin kcode-engine
target/release/kcode headless          # run the engine without a UI
target/release/kcode status            # data folder and engine status
target/release/kcode daemon start|stop|restart|status
```

---

Curious how it works? Read [ARCHITECTURE.md](ARCHITECTURE.md) and [apps/zgx/README.md](apps/zgx/README.md).

Licensed under the [MIT License](LICENSE).
