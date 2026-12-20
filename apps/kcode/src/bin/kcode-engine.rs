#![cfg_attr(windows, windows_subsystem = "windows")]

use kcode_cli::{Engines, Launch};

fn main() -> anyhow::Result<()> {
    #[cfg(target_os = "macos")]
    if std::env::args().nth(1).as_deref() == Some("--keychain-update-helper") {
        std::process::exit(kcode_engine::agent_accounts::run_keychain_update_helper());
    }
    if let Some(result) = kcode_mcp::cli::try_fast_path() {
        return result;
    }
    match std::env::args().nth(1).as_deref() {
        Some("--noop-browser") => Ok(()),
        Some("mcp-proxy") => kcode_mcp::proxy::run(),
        Some("klang-mcp") => kcode_engine::klang_mcp::run_stdio(),
        Some("--version" | "-V") => {
            println!("kcode-engine {}", kcode_update::current_version());
            Ok(())
        }
        Some("--build-id") => {
            println!("{}", kcode_engine::build_id());
            Ok(())
        }
        Some("--builtin-plugins-digest") => {
            println!("{}", kcode_engine::builtin_plugins_digest());
            Ok(())
        }
        None => kcode_app::background::run(),
        Some(_) => match kcode_cli::run(kcode_update::current_version(), Engines::InProcess) {
            Launch::Done(result) => result,
            Launch::Engine(command) => kcode_app::run_engine_command(command),
            Launch::Window { .. } => {
                anyhow::bail!("kcode-engine has no window: open the KCode app")
            }
            #[cfg(target_os = "linux")]
            Launch::Appshot => anyhow::bail!("kcode-engine has no window: open the KCode app"),
        },
    }
}
