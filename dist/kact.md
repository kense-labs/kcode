# 用 kact 在本机构建全平台 KCode

在仓库根目录运行 `scripts/build-local.sh`。本机工作流仅通过 `kact` 的 `self-hosted` 模式手动触发，不创建 Git 标签、不推送代码、不上传到 GitHub Release，也不启动云端 runner。版本统一取自根目录 `Cargo.toml`，两个 Rust 工作区（根目录引擎与 `apps/zgx` 桌面应用）均使用 `--locked`。

## 统一入口命令

```sh
scripts/build-local.sh doctor    # 环境预检（宿主机工具链、签名身份、本机 QEMU SSH 连通性）
scripts/build-local.sh all       # 依次构建并验证 6 个平台架构，生成统一清单与 JSON 报告
scripts/build-local.sh macos     # 构建并验证 macOS ARM64 与 x86_64 候选包
scripts/build-local.sh linux     # 构建并验证 Linux ARM64 与 x86_64
scripts/build-local.sh windows   # 交叉编译 Windows x64 与 ARM64 并在 Windows 11 QEMU 内打包验证
scripts/build-local.sh status    # 查看 6 个平台最新产物状态、签名状态与耗时
scripts/build-local.sh verify    # 全平台完整性复验，产出 target/dist-<version>/SHA256SUMS.txt 与 build-report.json
```

所有单平台与恢复命令保持向后兼容：

```sh
scripts/build-local.sh darwin-arm64 [candidate|signed|verify] [run-name]
scripts/build-local.sh darwin-x64 [candidate|signed|verify] [run-name]
scripts/build-local.sh linux-arm64 krun-arm64
scripts/build-local.sh linux-x64 krun-amd64 krun-arm64
scripts/build-local.sh win32-x64 win-x64 krun-arm64
scripts/build-local.sh win32-arm64 win-arm64 krun-arm64
scripts/build-local.sh linux-arm64 krun-arm64 collect linux-arm64.ABCDEFGH
```

## macOS（ARM64 + x86_64）

准备 Apple Silicon Mac、Xcode、Rosetta、Rust stable（`aarch64-apple-darwin` 与 `x86_64-apple-darwin`）、Zig 0.16、Python 3、`dmgbuild` 与 `kact`。Intel 版通过 `scripts/zig-macos-x64.sh` 指定目标 CPU 并隔离 Ghostty 缓存目录。

```sh
scripts/build-local.sh macos
scripts/build-local.sh macos verify candidate.EXAMPLE
```

每次构建输出到独立的 `target/macos-<version>/candidate.<随机串>/` 目录，包含临时签名（ad-hoc）的 `.dmg`、`-app.tar.gz`、`build.txt` 与按架构区分的 `SHA256SUMS-darwin-*.txt`，并自动校验：

- 两个可执行文件（`kcode` 与 `KCode Engine`）的 `lipo -archs` 架构与 `--version`
- `kcode --verify-package` 及全部 1,579 个资源文件与 3 个内置插件（`verification/desktop/manifest.py`）
- `hdiutil verify`、只读挂载及 DMG 内 `KCode.app` 与应用归档逐文件一致（`diff -qr`）

正式签名与 Apple 公证要求**干净的 Git 工作区**、`Developer ID Application` 证书及已配置的 `notarytool` 钥匙串配置名（仅传入配置名，脚本与日志不输出凭据）：

```sh
NOTARY_PROFILE=my-keychain-profile scripts/build-local.sh macos signed
scripts/build-local.sh macos verify
```

正式签名会为嵌套的 `KCode Engine` 与 `KCode.app` 开启 Hardened Runtime（`--options runtime --timestamp`）及 `dist/macos/KCode.entitlements`，检查包内所有 Mach-O 二进制架构与 runtime 标志，执行 `codesign --verify --deep --strict`，提交 `xcrun notarytool` 公证并 `xcrun stapler staple` + `validate`，最后通过 `verification/desktop/package-macos.sh` 验证 Gatekeeper（`spctl --assess`）。只有双架构全部通过后才原子切换 `signed` 软链接，构建失败不会覆盖上一次成功产物。

## Linux（ARM64 + x86_64）

本机 QEMU 虚拟机 SSH 别名必须解析到 `127.0.0.1` 并提前写入可信主机密钥（如 `/Volumes/GXF-Q-8T/kact-vms/ssh_config` 中的 `krun-arm64`、`krun-amd64`）。

- `linux-arm64`：在 `krun-arm64` 原生编译并打包 `kcode-<version>-linux-aarch64.tar.gz`。
- `linux-x64`：在 `krun-arm64` 借助 `~/sysroot` 与 `x64cc`/`x64cxx` 交叉编译，再将二进制传入 `krun-amd64` 原生打包并执行 `--version` 与 `--verify-package`。
- 编译缓存按目标隔离在客户机 `~/.cache/kcode-build/<target>`，支持增量复用。

## Windows（x86_64 + ARM64）

对齐 KStudio 的两阶段方案，兼顾编译速度与原生真实验证：

1. **阶段 A（交叉编译与便携 ZIP 暂存，`scripts/qemu-win-stage.sh`）**：在 `krun-arm64` 上使用 `cargo-xwin` + `llvm-20`（`clang-cl`、`lld-link`、`llvm-rc`、`llvm-readobj`）+ `ninja` + `7z` 为 `x86_64-pc-windows-msvc` 与 `aarch64-pc-windows-msvc` 交叉编译引擎（`kcode.exe`）和桌面界面（`kcode-zgx.exe`），启用 `RUSTFLAGS="-C target-feature=+crt-static"` 与 `LUAU_CXXFLAGS=-DNDEBUG`。自动检查：
   - PE 头 `IMAGE_FILE_HEADER.Machine`（`0x8664` / `0xaa64`）
   - `llvm-readobj --coff-imports` 确认无外部 `vcruntime*` / `msvcp*` 动态库依赖
   - 无 staging 标记、无 Luau 断言
   - 完整暂存 `beta/<version>/{engine/kcode.exe,ui,plugins-builtin,package-manifest.json}` 并以 `7z` 打包 `kcode-<version>-windows-<arch>.zip`，解压复验全部 1,579 个资源文件与 3 个内置插件。
   - 若 Windows 虚拟机离线，可先单独暂存便携包：`KCODE_WIN_STAGE=1 scripts/build-local.sh win32-x64 krun-arm64`（或 `win32-arm64`）。
2. **阶段 B（Windows 11 QEMU 原生打包与实机验证，`scripts/qemu-windows-guest.ps1` + `scripts/test-windows-installer.ps1`）**：将校验通过的便携 ZIP 与 `dist/windows/kcode.iss` 传至本机 Windows 11 QEMU 客户机（`win-x64` / `win-arm64`，SSH 别名指向 `127.0.0.1:22964` / `22564`），在真实 Windows 环境中依次完成：
   - 校验宿主机操作系统架构、ZIP SHA-256、PE 架构
   - 原生执行便携包 `kcode.exe --version`、`beta\<version>\engine\kcode.exe --version`、`--builtin-plugins-digest`（与 `package-manifest.json` 比对）及 `kcode.exe --verify-package`
   - 调用 Inno Setup 6.7+（`ISCC.exe`，支持 `RedirectionGuard=no`）编译个人用户安装程序 `kcode-<version>-windows-<arch>-setup.exe`
   - 静默安装到临时目录，校验已安装文件、`kcode-update.json`、`--verify-package`、`--version`
   - 在隔离 `KCODE_DATA_DIR` / `KCODE_IPC_PORT` 启动 `kcode.exe headless`，实测应用与引擎 IPC 协同（`status`、`plugin list`、`mcp` JSON-RPC 往返）
   - 校验卸载注册表项、`kcode://` 协议处理器、开始菜单快捷方式 `KCode.lnk`
   - 静默卸载并验证安装目录、更新残留、注册表与快捷方式完全清除。
   - 如已有通过校验的阶段 A 产物目录，可用 `KCODE_WIN_FROM_STAGE=win32-x64.<run> scripts/build-local.sh win32-x64 win-x64` 直接执行阶段 B 无需重编。

## 产物目录、日志与验证

- 独立运行目录：`target/macos-<version>/<mode>.<run>/` 与 `target/qemu-<version>/<target>.<run>/`，每次运行记录 `build.txt`（提交哈希、工作区脏状态、起止时间、耗时、签名/公证状态与源码快照 SHA-256）。
- 统一产物与机器可读报告：`scripts/build-local.sh verify` 将全平台已验证产物汇总至 `target/dist-<version>/`，并生成 `SHA256SUMS.txt` 与 `build-report.json`。
- 构建日志：建议重定向至 `target/kact-logs/`。
- 回归测试与形式化验证：

```sh
bash verification/desktop/kact.sh      # 14 项参数拒绝测试 + 7 项构建属性/故障注入测试 + 42 项 Z3 SMT 证明
bash verification/desktop/prove.sh     # Kani/CBMC + Z3 SMT + 有界桌面/i18n 验证
python3 verification/desktop/e2e_package.py target/macos-0.3.33/<run>/kcode-0.3.33-macos-arm64.dmg --online debug goal history
```
