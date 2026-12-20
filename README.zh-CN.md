# KCode

在一个完全运行于本机的应用里统一管理你的编码智能体（Claude Code、Codex、Cursor、OpenCode、Devin、Grok、Hermes、Pi、Oh My Pi、Antigravity、Muse Code、fx）。

*[English](README.md) | 简体中文*

![KCode 桌面应用](docs/media/readme/app-screenshot.jpg)

KCode 完全本地化：没有账号、无需登录、没有云同步，也没有遥测上报。对话、设置与凭据都保存在 `~/.kcode`（Windows 上为 `%LOCALAPPDATA%\KCode`）。唯一的网络流量来自智能体本身以及你配置的模型提供方。

## 桌面应用

先构建引擎，再运行桌面应用（基于 [zgx](https://zgx.kcode.sh)：原生 Rust，加上支持热重载、插件、模板与主题的 Luau 界面）：

```bash
cargo build -p kcode --bin kcode-engine
cd apps/zgx && cargo run --release
```

如需生成安装包（`KCode.app` / `.dmg`、Windows 安装程序、Linux 压缩包），请参阅 [dist/README.md](dist/README.md)。

## 无界面模式（CLI）

适用于没有显示器的机器：

```bash
cargo build --release -p kcode --bin kcode --bin kcode-engine
target/release/kcode headless          # 不带界面运行引擎
target/release/kcode status            # 数据目录与引擎状态
target/release/kcode daemon start|stop|restart|status
```

---

想了解实现原理？请阅读 [ARCHITECTURE.md](ARCHITECTURE.md) 与 [apps/zgx/README.md](apps/zgx/README.md)。

基于 [MIT 许可证](LICENSE) 发布。
