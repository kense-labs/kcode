# KCode

**完全运行于本机的多智能体指挥工作台 —— 内置可视化军事指挥编排、13 项开箱即用的工程作战技能，以及原生 K 语言编译器、LSP 与 MCP 工具链。**

*[English](README.md) | 简体中文*

[![最新发布](https://img.shields.io/github/v/release/kense-labs/kcode?display_name=tag)](https://github.com/kense-labs/kcode/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

![KCode 桌面工作区](docs/media/readme/workspace-k-coding.png)

## 为什么选择 KCode？

现代 AI 编程工作流往往散落在多个 CLI、编辑器插件、临时提示词与云端代理之间。**KCode** 基于原生 Rust 与支持热重载的 Luau 界面框架（`zgx`），在一个 **100% 本地运行** 的桌面应用中统一调度 **Claude Code、Codex、Cursor、OpenCode、Devin、Grok、Hermes、Pi、Oh My Pi、Antigravity、Muse Code 与 fx**：

- **完全本地、零遥测、零云端锁定**：无需账号登录、不做云端同步，对话记录、项目配置与凭据全部安全保存在 `~/.kcode`（Windows 上为 `%LOCALAPPDATA%\KCode`）。
- **可视化 7 席位特种部队指挥编排**：将复杂的多智能体协作沉淀为清晰的四层军事指挥流（`O` 行动指挥官 → `B` 突击队长 / `R` 翼侧侦察兵 → `M` 战术集结官 / `S` 作战参谋长，外加 `I` 情报技术专家与 `D` 战地记录官）。每个席位支持独立自定义 **Harness 与模型**；保持「自动」时始终自动选取当前已就绪的可用智能体兜底。
- **内置 13 项工程技能，开箱即用**：完整内化 **12 项 Kburn 作战技能**（`$k-init`、`$k-goal`、`$k-plan`、`$k-task`、`$k-go`、`$k-loop`、`$k-yolo`、`$k-status`、`$k-progress`、`$k-review`、`$k-wiki`、`$k-clean`）与 **`$klang`** 技能，全中英文双语描述、跨所有 Harness 统一可用，支持输入框 `/` 与 `$` 补全及设置页一键唤起。
- **默认 K 语言技术栈 + 内置 K 编译器、LSP 与 MCP**：当用户未指定编程语言且处于新建或 K 项目时，默认引导智能体采用 **K 语言（`klang`）** 与 Kense 工程规范（禁止 `vendor/` 复制、坚持 `k.kcl` 声明式依赖与真实端到端验证）。原生内置 K 编译器（`k`）、LSP 3.17 语言服务器（`k lsp`）与 10 工具 `klang` MCP 服务（`k_toolchain_info`、`k_check`、`k_claims`、`k_test`、`k_run`、`k_build`、`k_format`、`k_doc`、`k_project`、`k_lsp`），自动挂载到全部智能体会话。
- **面向真实工程交付的桌面体验**：带显式 Token 预算的 Goal 模式、实时上下文用量拆解、输入框历史回溯、多项目与 Worktree 管理、内置 Ghostty 终端、Git/GitHub 内置插件、系统完成通知与完整中英文切换。

---

## 核心产品亮点

### 1. 可视化 7 席位军事指挥编排

在 **设置 → 编排** 中直观管理多智能体指挥链路。7 个席位配备独立 3D 特种部队角色头像、明确的写入权限边界（仅编排 / 可写代码 / 仅集成 / 仅文档）以及动态流动的连接线，清晰展现定界派单、汇合验收、升级支援与史政旁路。点击任意节点即可单独绑定 Harness 与模型，并支持单节点或一键全部恢复自动。

![KCode 可视化军事指挥编排](docs/media/readme/orchestration-workflow.png)

### 2. 内置 Kburn 全套作战技能库

12 项 Kburn 工程技能按 **建制与规划**、**执行与持续推进**、**态势、验收与归档** 三大阶段清晰呈现。在设置页点击「使用」即可一键写入对话输入框，也可在任意对话中输入 `/` 或 `$k-` 直接补全调用（中英文界面自动匹配双语标题与说明）；项目级或用户级同名技能优先级高于内置技能。

![KCode 内置 Kburn 作战技能库](docs/media/readme/builtin-skills-arsenal.png)

### 3. 原生 K 语言默认栈、LSP 3.17 与 `klang` MCP

KCode 内置并自动托管原生 **K** 编译器（`k`）、标准库、运行时、`k lsp` 语言服务器以及标准输入输出 `klang` MCP 服务（`kcode-engine klang-mcp`）。智能体可直接调用静态检查、越界/契约证明（`k_claims`）、单元测试、LSP 符号与诊断查询及 `k.kcl` 项目管理，并从工具层直接拦截 `vendor` 复制操作。

---

## 下载与安装

全平台预编译安装包与统一 `SHA256SUMS.txt` 校验清单均发布在 [**GitHub Releases**](https://github.com/kense-labs/kcode/releases/latest)：

| 平台 | 目标架构 | 安装包产物 |
|---|---|---|
| **macOS** (13+) | Apple Silicon (`arm64`) | `kcode-<ver>-macos-arm64.dmg` / `-app.tar.gz` |
| **macOS** (13+) | Intel (`x86_64`) | `kcode-<ver>-macos-x86_64.dmg` / `-app.tar.gz` |
| **Linux** | ARM64 (`aarch64`) | `kcode-<ver>-linux-aarch64.tar.gz`（含 `install.sh`） |
| **Linux** | x86_64 (`x86_64`) | `kcode-<ver>-linux-x86_64.tar.gz`（含 `install.sh`） |
| **Windows** (11) | x86_64 (`x86_64`) | `kcode-<ver>-windows-x86_64-setup.exe` / `.zip` |
| **Windows** (11) | ARM64 (`aarch64`) | `kcode-<ver>-windows-aarch64-setup.exe` / `.zip` |

---

## 从源码构建

先构建引擎，再启动 `zgx` 原生桌面应用：

```bash
cargo build -p kcode --bin kcode-engine
cd apps/zgx && cargo run --release
```

### 本机六平台一键打包与验证（`kact` + QEMU）

不依赖云端 CI，直接在本机完成 macOS / Linux / Windows 双架构编译、打包、安装与校验：

```bash
scripts/build-local.sh doctor   # 宿主机工具链、签名证书与本机 QEMU 客户机预检
scripts/build-local.sh all      # 六平台全量构建、实机校验与统一报告生成
scripts/build-local.sh macos    # macOS ARM64 & x86_64（.dmg + -app.tar.gz）
scripts/build-local.sh linux    # Linux ARM64 & x86_64（.tar.gz）
scripts/build-local.sh windows  # Windows x86_64 & ARM64（便携 .zip + Inno Setup -setup.exe）
scripts/build-local.sh verify   # 深度校验架构、资源清单与 SHA-256 -> target/dist-<ver>/
```

签名、Apple 公证、QEMU 虚拟机配置与断点恢复详见 [dist/kact.md](dist/kact.md) 与 [dist/README.md](dist/README.md)。

### 形式化验证与自动化质量门禁

```bash
bash verification/desktop/prove.sh   # 10 项 Kani/CBMC 证明 + 42 项 Z3 SMT 证明 + 有界桌面/多语言检查
bash verification/desktop/kact.sh    # 14 项构建参数拒绝测试 + 7 项故障注入属性测试 + 42 项 Z3 SMT 证明
```

完整验证模型、覆盖范围、局限与需求追踪矩阵见 [verification/desktop/README.md](verification/desktop/README.md)。

## 无界面模式（CLI）

适用于服务器、SSH 或无显示器的机器：

```bash
cargo build --release -p kcode --bin kcode --bin kcode-engine
target/release/kcode headless          # 不带界面运行引擎
target/release/kcode status            # 查看数据目录与引擎状态
target/release/kcode daemon start|stop|restart|status
target/release/kcode-engine klang-mcp  # 启动内置 K 语言 stdio MCP 服务
```

---

想了解架构与实现细节？请阅读 [ARCHITECTURE.md](ARCHITECTURE.md) 与 [apps/zgx/README.md](apps/zgx/README.md)。

基于 [MIT 许可证](LICENSE) 发布。
