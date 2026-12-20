#[cfg(target_os = "macos")]
pub mod allocator;
pub mod auth_cli;
pub mod background;
pub mod engine_commands;
pub mod mcp_cli;
pub mod plugin_cli;

pub use engine_commands::run_engine_command;
pub use kcode_cli::{init_logging, long_running_setup, open_log_file, paths};

#[cfg(target_os = "macos")]
#[global_allocator]
static ALLOC: allocator::Allocator = allocator::Allocator;

pub fn engine_config_from_env() -> kcode_engine::EngineConfig {
    #[cfg(target_os = "macos")]
    kcode_engine::heap::set_trim(allocator::trim);
    kcode_engine::EngineConfig {
        data_dir: paths::data_dir(),
        edge_url: String::new(),
        ipc_port: kcode_cli::ipc_port_from_env(),
        default_harness: harness_from_env(),
        org_id: None,
        workos_client_id: None,
        edge_token: None,
    }
}

pub fn harness_from_env() -> kcode_engine::HarnessId {
    match std::env::var("KCODE_HARNESS").as_deref().map(str::trim) {
        Ok("mock") => kcode_engine::HarnessId::Mock,
        Ok("codex") => kcode_engine::HarnessId::Codex,
        Ok("cursor") => kcode_engine::HarnessId::Cursor,
        Ok("devin") => kcode_engine::HarnessId::Devin,
        Ok("grok") => kcode_engine::HarnessId::Grok,
        Ok("hermes") => kcode_engine::HarnessId::Hermes,
        Ok("pi") => kcode_engine::HarnessId::Pi,
        Ok("omp") => kcode_engine::HarnessId::Omp,
        Ok("antigravity") => kcode_engine::HarnessId::Antigravity,
        Ok("muse") => kcode_engine::HarnessId::Muse,
        _ => kcode_engine::HarnessId::ClaudeCode,
    }
}

pub fn run_mcp() -> anyhow::Result<()> {
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()?;
    let mut config = kcode_mcp::McpConfig::from_env();
    config.data_dir.get_or_insert_with(paths::data_dir);
    runtime.block_on(kcode_mcp::run(config))
}
