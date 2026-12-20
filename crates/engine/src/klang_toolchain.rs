//! Built-in K language (`klang`) compiler, toolchain, and LSP (`k lsp`) discovery,
//! shim installation (`<data_dir>/cli-shim/k` & `k-lsp`), and built-in MCP server wiring.

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::Command;

use serde::{Deserialize, Serialize};

pub const KLANG_HOME_ENV: &str = "KCODE_KLANG_HOME";
pub const KLANG_MCP_SERVER_NAME: &str = "klang";
pub const KLANG_MCP_SUBCOMMAND: &str = "klang-mcp";

const UNIX_K_SHIM_HEADER: &str = "#!/bin/sh\n# kcode-managed-klang-shim\n";
#[cfg(windows)]
const WINDOWS_K_SHIM_HEADER: &str = "@echo off\r\n@rem kcode-managed-klang-shim\r\n";

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct KlangToolchain {
    pub root: PathBuf,
    pub compiler: PathBuf,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub stdlib: Option<PathBuf>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tcclib: Option<PathBuf>,
    pub source: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub version: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub lsp_protocol: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct KlangToolchainStatus {
    pub available: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub toolchain: Option<KlangToolchain>,
    pub mcp_server_name: String,
    pub mcp_available: bool,
    pub default_stack_enabled: bool,
}

fn compiler_filename() -> &'static str {
    if cfg!(windows) { "k.exe" } else { "k" }
}

fn is_executable_file(path: &Path) -> bool {
    let Ok(meta) = std::fs::metadata(path) else {
        return false;
    };
    if !meta.is_file() {
        return false;
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        (meta.permissions().mode() & 0o111) != 0
    }
    #[cfg(not(unix))]
    {
        true
    }
}

fn probe_root(root: PathBuf, source: &str) -> Option<KlangToolchain> {
    let root = std::fs::canonicalize(&root).unwrap_or(root);
    let direct = root.join(compiler_filename());
    let in_bin = root.join("bin").join(compiler_filename());
    let compiler = if is_executable_file(&direct) {
        direct
    } else if is_executable_file(&in_bin) {
        in_bin
    } else {
        return None;
    };
    let stdlib = [root.join("stdlib"), root.parent().map(|p| p.join("stdlib")).unwrap_or_default()]
        .into_iter()
        .find(|p| !p.as_os_str().is_empty() && p.is_dir());
    let tcclib = [root.join("tcclib"), root.join("native-runtime")]
        .into_iter()
        .find(|p| p.is_dir());
    Some(KlangToolchain {
        root,
        compiler,
        stdlib,
        tcclib,
        source: source.to_owned(),
        version: None,
        lsp_protocol: None,
    })
}

fn bundled_roots(data_dir: Option<&Path>) -> Vec<(PathBuf, &'static str)> {
    let mut roots = Vec::new();
    if let Ok(exe) = std::env::current_exe() {
        let exe = std::fs::canonicalize(&exe).unwrap_or(exe);
        if let Some(dir) = exe.parent() {
            // macOS .app bundle: <App>/Contents/MacOS/<exe> -> <App>/Contents/Resources/klang
            if let Some(contents) = dir.parent() {
                roots.push((contents.join("Resources").join("klang"), "bundled"));
                roots.push((contents.join("share").join("kcode").join("klang"), "bundled"));
            }
            // Linux/Windows install dir: <dir>/klang or <dir>/resources/klang
            roots.push((dir.join("klang"), "bundled"));
            roots.push((dir.join("resources").join("klang"), "bundled"));
        }
    }
    if let Some(data_dir) = data_dir {
        roots.push((data_dir.join("builtin").join("klang"), "data-builtin"));
    }
    roots
}

fn user_home() -> Option<PathBuf> {
    std::env::var_os("HOME")
        .or_else(|| std::env::var_os("USERPROFILE"))
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
}

fn find_on_path() -> Option<KlangToolchain> {
    let path_var = std::env::var_os("PATH")?;
    let exe_name = compiler_filename();
    for dir in std::env::split_paths(&path_var) {
        // Avoid re-discovering our own managed cli-shim wrapper to prevent recursive loops.
        if dir.file_name().is_some_and(|name| name == "cli-shim") {
            continue;
        }
        let candidate = dir.join(exe_name);
        if is_executable_file(&candidate) {
            let resolved = std::fs::canonicalize(&candidate).unwrap_or(candidate);
            let root = resolved.parent().unwrap_or(&dir).to_path_buf();
            if let Some(tc) = probe_root(root, "path") {
                return Some(tc);
            }
        }
    }
    None
}

/// Resolves the best available K compiler & toolchain directory.
/// Priority: `KCODE_KLANG_HOME` -> bundled inside KCode -> `$K_HOME/current` / `~/.klang/current` -> `PATH`.
pub fn resolve(data_dir: Option<&Path>) -> Option<KlangToolchain> {
    if let Some(env_root) = std::env::var_os(KLANG_HOME_ENV).filter(|v| !v.is_empty()) {
        let p = PathBuf::from(env_root);
        if let Some(tc) = probe_root(p, "env") {
            return Some(tc);
        }
    }

    for (root, source) in bundled_roots(data_dir) {
        if let Some(tc) = probe_root(root, source) {
            return Some(tc);
        }
    }

    if let Some(k_home) = std::env::var_os("K_HOME").filter(|v| !v.is_empty()) {
        let p = PathBuf::from(k_home);
        if let Some(tc) = probe_root(p.join("current"), "k_home")
            .or_else(|| probe_root(p, "k_home"))
        {
            return Some(tc);
        }
    }

    if let Some(home) = user_home() {
        let klang_current = home.join(".klang").join("current");
        if let Some(tc) = probe_root(klang_current, "user-klang") {
            return Some(tc);
        }
    }

    find_on_path()
}

impl KlangToolchain {
    /// Applies environment variables (`K_STDLIB`) so the resolved `k` compiler always
    /// uses its matching standard library even when global `~/.klang` is absent.
    pub fn apply_env(&self, cmd: &mut Command) {
        if let Some(stdlib) = &self.stdlib {
            if std::env::var_os("K_STDLIB").is_none() {
                cmd.env("K_STDLIB", stdlib);
            }
        }
    }

    pub fn command(&self) -> Command {
        let mut cmd = Command::new(&self.compiler);
        self.apply_env(&mut cmd);
        cmd
    }

    pub fn probe_version(&self) -> Option<String> {
        let out = self.command().arg("--version").output().ok()?;
        if !out.status.success() {
            return None;
        }
        let text = String::from_utf8_lossy(&out.stdout).trim().to_owned();
        (!text.is_empty()).then_some(text)
    }

    pub fn probe_lsp(&self) -> Option<String> {
        let out = self.command().args(["lsp", "--probe"]).output().ok()?;
        if !out.status.success() {
            return None;
        }
        let text = String::from_utf8_lossy(&out.stdout).trim().to_owned();
        (!text.is_empty()).then_some(text)
    }

    pub fn with_probes(mut self) -> Self {
        self.version = self.probe_version();
        self.lsp_protocol = self.probe_lsp();
        self
    }
}

pub fn status(data_dir: &Path) -> KlangToolchainStatus {
    let toolchain = resolve(Some(data_dir)).map(KlangToolchain::with_probes);
    let mcp_available = builtin_mcp_server(data_dir).is_some();
    KlangToolchainStatus {
        available: toolchain.is_some(),
        toolchain,
        mcp_server_name: KLANG_MCP_SERVER_NAME.to_owned(),
        mcp_available,
        default_stack_enabled: true,
    }
}

/// Builds the stdio `McpServer` descriptor for KCode's built-in `klang` MCP server,
/// backed by `<kcode-engine> klang-mcp`.
pub fn builtin_mcp_server(data_dir: &Path) -> Option<kcode_proto::McpServer> {
    let exe = crate::managed::mcp_executable()?;
    let mut env = BTreeMap::new();
    if let Some(tc) = resolve(Some(data_dir)) {
        env.insert(KLANG_HOME_ENV.to_owned(), tc.root.display().to_string());
        if let Some(stdlib) = tc.stdlib {
            env.insert("K_STDLIB".to_owned(), stdlib.display().to_string());
        }
    }
    Some(kcode_proto::McpServer {
        name: KLANG_MCP_SERVER_NAME.to_owned(),
        command: exe.display().to_string(),
        args: vec![KLANG_MCP_SUBCOMMAND.to_owned()],
        env,
        http: None,
    })
}

/// Installs managed `k` and `k-lsp` shims inside `<data_dir>/cli-shim/` so every
/// spawned harness and integrated KCode terminal automatically has `k` and `k-lsp` on `PATH`.
pub fn install_shims(bin_dir: &Path, data_dir: &Path) -> bool {
    let Some(tc) = resolve(Some(data_dir)) else {
        tracing::info!("K toolchain not found during boot; skipping k/k-lsp CLI shims");
        return false;
    };
    let ok_k = install_single_shim(bin_dir, "k", &tc, &[]);
    let ok_lsp = install_single_shim(bin_dir, "k-lsp", &tc, &["lsp"]);
    ok_k && ok_lsp
}

#[cfg(unix)]
fn install_single_shim(bin_dir: &Path, name: &str, tc: &KlangToolchain, fixed_args: &[&str]) -> bool {
    use std::io::Write;
    use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};

    let Some(compiler_str) = tc.compiler.to_str() else {
        return false;
    };
    if compiler_str.contains('\0') {
        return false;
    }
    let esc = |s: &str| s.replace('\'', "'\\''");
    let mut script = String::from(UNIX_K_SHIM_HEADER);
    if let Some(stdlib) = tc.stdlib.as_ref().and_then(|p| p.to_str()) {
        if !stdlib.contains('\0') {
            script.push_str(&format!(
                "if [ -z \"${{K_STDLIB:-}}\" ]; then export K_STDLIB='{}'; fi\n",
                esc(stdlib)
            ));
        }
    }
    script.push_str(&format!("exec '{}'", esc(compiler_str)));
    for arg in fixed_args {
        script.push_str(&format!(" '{}'", esc(arg)));
    }
    script.push_str(" \"$@\"\n");

    let shim_path = bin_dir.join(name);
    if let Ok(meta) = std::fs::symlink_metadata(&shim_path) {
        if !meta.file_type().is_file() {
            return false;
        }
        let Ok(existing) = std::fs::read_to_string(&shim_path) else {
            return false;
        };
        if !existing.starts_with(UNIX_K_SHIM_HEADER) {
            return false;
        }
        if existing == script {
            let _ = std::fs::set_permissions(&shim_path, std::fs::Permissions::from_mode(0o700));
            return true;
        }
    }

    let tmp = bin_dir.join(format!(".{name}-shim-{}-{}.tmp", std::process::id(), uuid::Uuid::new_v4().simple()));
    let mut file = match std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o700)
        .open(&tmp)
    {
        Ok(f) => f,
        Err(_) => return false,
    };
    if file.write_all(script.as_bytes()).and_then(|()| file.sync_all()).is_err() {
        drop(file);
        let _ = std::fs::remove_file(&tmp);
        return false;
    }
    drop(file);
    if std::fs::rename(&tmp, &shim_path).is_err() {
        let _ = std::fs::remove_file(&tmp);
        return false;
    }
    true
}

#[cfg(windows)]
fn install_single_shim(bin_dir: &Path, name: &str, tc: &KlangToolchain, fixed_args: &[&str]) -> bool {
    let Some(compiler_str) = tc.compiler.to_str() else {
        return false;
    };
    let mut script = String::from(WINDOWS_K_SHIM_HEADER);
    if let Some(stdlib) = tc.stdlib.as_ref().and_then(|p| p.to_str()) {
        script.push_str(&format!("if \"%K_STDLIB%\"==\"\" set \"K_STDLIB={stdlib}\"\r\n"));
    }
    script.push_str(&format!("\"{compiler_str}\""));
    for arg in fixed_args {
        script.push_str(&format!(" {arg}"));
    }
    script.push_str(" %*\r\n");

    let shim_path = bin_dir.join(format!("{name}.cmd"));
    if let Ok(existing) = std::fs::read_to_string(&shim_path) {
        if !existing.starts_with(WINDOWS_K_SHIM_HEADER) {
            return false;
        }
        if existing == script {
            return true;
        }
    }
    std::fs::write(&shim_path, script).is_ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resolves_from_data_builtin_and_installs_shims() {
        let tmp = tempfile::tempdir().unwrap();
        let klang_dir = tmp.path().join("builtin").join("klang");
        let stdlib = klang_dir.join("stdlib");
        std::fs::create_dir_all(&stdlib).unwrap();
        let fake_k = klang_dir.join(compiler_filename());
        std::fs::write(&fake_k, "#!/bin/sh\necho 'k v0.8.5-test'\n").unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&fake_k, std::fs::Permissions::from_mode(0o755)).unwrap();
        }

        let tc = probe_root(klang_dir.clone(), "data-builtin").expect("probe_root finds fake k");
        assert_eq!(tc.stdlib.as_deref(), Some(std::fs::canonicalize(&stdlib).unwrap().as_path()));

        let bin_dir = tmp.path().join("cli-shim");
        std::fs::create_dir_all(&bin_dir).unwrap();
        assert!(install_single_shim(&bin_dir, "k", &tc, &[]));
        assert!(install_single_shim(&bin_dir, "k-lsp", &tc, &["lsp"]));

        #[cfg(unix)]
        {
            let k_shim = std::fs::read_to_string(bin_dir.join("k")).unwrap();
            assert!(k_shim.contains("K_STDLIB"));
            let lsp_shim = std::fs::read_to_string(bin_dir.join("k-lsp")).unwrap();
            assert!(lsp_shim.contains("'lsp'"));
        }
    }
}
