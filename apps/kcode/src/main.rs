use kcode_cli::{Engines, Launch};

fn main() -> anyhow::Result<()> {
    #[cfg(target_os = "macos")]
    if std::env::args().nth(1).as_deref() == Some("--keychain-update-helper") {
        std::process::exit(kcode_engine::agent_accounts::run_keychain_update_helper());
    }
    if std::env::args().nth(1).as_deref() == Some("--builtin-plugins-digest") {
        println!("{}", kcode_engine::builtin_plugins_digest());
        return Ok(());
    }
    if std::env::args().nth(1).as_deref() == Some("mcp-proxy") {
        return kcode_mcp::proxy::run();
    }
    if std::env::args().nth(1).as_deref() == Some(kcode_engine::klang_toolchain::KLANG_MCP_SUBCOMMAND) {
        return kcode_engine::klang_mcp::run_stdio();
    }
    if let Some(result) = kcode_mcp::cli::try_fast_path() {
        return result;
    }
    match kcode_cli::run(kcode_update::current_version(), Engines::InProcess) {
        Launch::Done(result) => result,
        Launch::Engine(command) => kcode_app::run_engine_command(command),
        #[cfg(target_os = "linux")]
        Launch::Appshot => anyhow::bail!("Appshots are the desktop app's: open KCode and use its shortcut"),
        Launch::Window { .. } => anyhow::bail!(
            "this `kcode` has no window: open the KCode app, or run `kcode headless` for the engine alone"
        ),
    }
}
