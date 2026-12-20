# Packaging

Releases ship the **zgx** desktop app (`apps/zgx`, built with `--features beta`)
alongside `kcode-engine` built from the same commit. Each platform packages `ui/` and
`plugins-builtin/` beside the binary so templates inherit from KCode's scripts.
The engine must be built with `LUAU_CXXFLAGS=-DNDEBUG` (release scripts refuse
an engine compiled with Luau asserts).

## Local kact builds

Use the unified entry point `scripts/build-local.sh` (backed by `scripts/kact-macos.yml`, `scripts/kact-qemu.yml`, and `scripts/build-report.py`). Local runs never create Git tags, push commits, or publish GitHub releases.

```sh
scripts/build-local.sh doctor   # preflight host tools, signing identity, and local QEMU guests
scripts/build-local.sh macos    # build + verify macOS ARM64 & x86_64 candidates
scripts/build-local.sh linux    # build + verify Linux ARM64 (native) & x86_64 (cross + native verify)
scripts/build-local.sh windows  # cross-compile Windows x64 & ARM64 via cargo-xwin + Inno Setup & install test in Windows 11 QEMU
scripts/build-local.sh all      # full 6-platform pipeline + unified dist report
scripts/build-local.sh status   # inspect latest verified runs per platform
scripts/build-local.sh verify   # deep checksum, arch, and manifest check -> target/dist-<version>/{SHA256SUMS.txt,build-report.json}
```

- **macOS**: On Apple Silicon use `scripts/build-local.sh macos` for both CPUs or `darwin-arm64` / `darwin-x64`. Install the Intel Rust target and Rosetta for x64. Candidates stay under `target/macos-<version>/candidate.<run>/`. Verify with `scripts/build-local.sh macos verify candidate.<run>`. Official signing & Apple notarization requires a clean Git checkout, `Developer ID Application` certificate, and `NOTARY_PROFILE`: `NOTARY_PROFILE=<profile> scripts/build-local.sh macos signed`.
- **Linux**: Native ARM64 on `krun-arm64` and cross-compiled x86_64 (built on `krun-arm64` with `~/sysroot`, packaged and verified natively on `krun-amd64`).
- **Windows**: Cross-compiled on `krun-arm64` with `cargo-xwin` (`RUSTFLAGS="-C target-feature=+crt-static"`, zero external VC++ runtime DLL imports) to stage verified portable ZIPs (`KCODE_WIN_STAGE=1` stages ZIPs only), then transferred to local Windows 11 QEMU guests (`win-x64` / `win-arm64`) to verify PE headers, `--version`, `--builtin-plugins-digest`, `--verify-package`, compile the Inno Setup 6.7+ per-user installer (`-setup.exe`), run silent install, app ↔ engine IPC checks (`headless`, `status`, `plugin list`, `mcp`), registry/protocol/Start Menu checks, and clean uninstall.
- **Direct per-target & recovery**: `scripts/build-local.sh TARGET GUEST [CROSS_GUEST | collect RUN_NAME]` remains supported for single targets and recovering completed guest artifacts after a transfer interruption. See the [setup guide in Chinese](kact.md).

## Linux

```sh
LUAU_CXXFLAGS=-DNDEBUG cargo build --release --locked -p kcode --bin kcode-engine
ZGX_VERSION="$(grep -m1 '^version' Cargo.toml | sed 's/.*"\(.*\)".*/\1/')" \
ZGX_ENGINE="$PWD/target/release/kcode-engine" \
  scripts/package-linux.sh
```

Produces `target/package/kcode-<version>-linux-<arch>.tar.gz` containing:

- `kcode` — the ZGX desktop app and CLI dispatcher (`kcode headless` and other
  engine subcommands hand off to `kcode-engine` beside it)
- `kcode-engine` — the background engine binary
- `ui/` and `plugins-builtin/` — KCode's Luau interface and built-in plugins
- `kcode.desktop` — XDG desktop entry template (`Exec=kcode` for packagers;
  the installers rewrite `Exec`, `TryExec`, and `Icon` to absolute paths under
  `~/.kcode/app/current`, since `~/.local/bin` is often not on a desktop
  session's `PATH`)
- `kcode.png` — 1024×1024 KCode app icon (`scripts/make-app-icons.py`)
- `install.sh` — installs into `~/.kcode/app/<version>` behind a `current`
  symlink (the curl installer's layout, which the in-app updater manages),
  links `~/.local/bin/kcode` to it, and writes the desktop entry and icon under
  `$XDG_DATA_HOME` (default `~/.local/share`). The curl installer does the same
  from the extracted tarball; `scripts/test-linux-desktop-entry.sh` checks both

Without `ZGX_VERSION` / `ZGX_ENGINE`, `scripts/package-linux.sh` packages the
standalone `apps/kcode` CLI/engine binaries (`PROFILE=debug` for a fast CI
smoke package).

## macOS

Requires a macOS host (Apple silicon, macOS 13+ minimum) and **Zig 0.16**
(`brew install zig@0.16`, for Ghostty terminals in `apps/zgx`):

```sh
LUAU_CXXFLAGS=-DNDEBUG cargo build --release --locked -p kcode --bin kcode-engine
ZGX_VERSION="$(grep -m1 '^version' Cargo.toml | sed 's/.*"\(.*\)".*/\1/')" \
ZGX_ENGINE="$PWD/target/release/kcode-engine" \
  scripts/package-zgx-macos.sh
```

Produces, under `target/package-zgx/`:

- `KCode.app` — with `Contents/MacOS/kcode` (the ZGX app),
  `Contents/MacOS/KCode Engine` (the engine helper), and
  `Contents/Resources/{ui,plugins-builtin,kcode.icns,Assets.car,licenses}`
- `kcode-<version>-macos-<arch>.dmg` — distributable disk image
- `kcode-<version>-macos-<arch>-app.tar.gz` — auto-updater archive

The script runs `scripts/macos-app-icon.sh` (`Assets.car` from
`dist/macos/KCode.icon` on Xcode 26+, plus `kcode.icns` from
`dist/macos/icon-1024.png`), ad-hoc signs by default, and signs/notarizes when
`CODESIGN_IDENTITY` and `NOTARY_KEY_PATH` / `NOTARY_KEY_ID` / `NOTARY_ISSUER_ID`
are set.

## Windows

Requires Inno Setup 6 (`winget install JRSoftware.InnoSetup`):

```powershell
$env:LUAU_CXXFLAGS = '-DNDEBUG'
cargo build --release --locked -p kcode --bin kcode
$version = (Select-String -Path Cargo.toml -Pattern '^version = "([^"]+)"' | Select-Object -First 1).Matches.Groups[1].Value
./scripts/package-windows.ps1 `
  -ZgxVersion $version `
  -ZgxEngine "$PWD\target\release\kcode.exe"
```

Produces, under `target/package/`:

- `kcode-<version>-windows-<arch>-setup.exe` — the per-user installer built
  from `dist/windows/kcode.iss` with Inno Setup 6
- `kcode-<version>-windows-<arch>.zip` — the portable package containing
  `kcode.exe`, `kcode-update.json`, and `beta\<version>\{ui,plugins-builtin,engine\kcode.exe}`
- `kcode-<version>-windows-<arch>.exe` — the standalone executable for legacy
  in-place updaters (on first run it fetches the matching zip to populate its
  version folder; omitted on beta builds)

Omitting `-ZgxVersion` / `-ZgxEngine` packages the standalone `apps/kcode`
CLI/engine binary (exercised by Windows CI installer/CLI smoke tests via
`scripts/test-windows-installer.ps1`).
