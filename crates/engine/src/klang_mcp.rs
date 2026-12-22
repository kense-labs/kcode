//! Built-in K language (`klang`) stdio MCP server (`kcode-engine klang-mcp`).
//!
//! Exposes the bundled K compiler, toolchain, package commands, and live `k lsp --stdio`
//! Language Server Protocol bridge over standard MCP JSON-RPC 2.0 stdio transport.

use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::{Duration, Instant};

use serde_json::{Value, json};

use crate::klang_toolchain::{self, KlangToolchain};

const PROTOCOL_VERSIONS: [&str; 3] = ["2025-06-18", "2025-03-26", "2024-11-05"];
const LATEST_PROTOCOL: &str = "2025-06-18";
const MAX_OUTPUT_BYTES: usize = 512 * 1024;
const DEFAULT_CMD_TIMEOUT_SECS: u64 = 60;
const MAX_CMD_TIMEOUT_SECS: u64 = 180;
const LSP_TIMEOUT: Duration = Duration::from_secs(12);

const SERVER_INSTRUCTIONS: &str = "\
Built-in K language (klang) compiler, toolchain, and Language Server (k lsp) MCP server. \
Use these tools to check, verify claims, test, run, build, format, document, manage k.kcl \
projects, and run LSP queries (diagnostics, hover, definition, references, symbols, completion) \
on K (.k) codebases. Never vendor K packages into vendor/; always use declarative k.kcl dependencies.";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Framing {
    Line,
    ContentLength,
}

/// Runs the built-in K language MCP server over stdin/stdout until EOF.
pub fn run_stdio() -> anyhow::Result<()> {
    let stdin = std::io::stdin();
    let stdout = std::io::stdout();
    let mut reader = BufReader::new(stdin.lock());
    let mut writer = stdout.lock();

    while let Some((msg, framing)) = read_jsonrpc_message(&mut reader)? {
        if let Some(reply) = handle_jsonrpc_message(msg) {
            write_jsonrpc_message(&mut writer, &reply, framing)?;
        }
    }
    Ok(())
}

fn read_jsonrpc_message(reader: &mut impl BufRead) -> anyhow::Result<Option<(Value, Framing)>> {
    let mut line = String::new();
    loop {
        line.clear();
        let n = reader.read_line(&mut line)?;
        if n == 0 {
            return Ok(None);
        }
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if trimmed.to_ascii_lowercase().starts_with("content-length:") {
            let mut content_len: usize = trimmed
                .split_once(':')
                .and_then(|(_, v)| v.trim().parse().ok())
                .ok_or_else(|| anyhow::anyhow!("invalid Content-Length header"))?;
            loop {
                line.clear();
                let hn = reader.read_line(&mut line)?;
                if hn == 0 || line == "\r\n" || line == "\n" {
                    break;
                }
                if let Some((k, v)) = line.split_once(':')
                    && k.trim().eq_ignore_ascii_case("content-length")
                    && let Ok(parsed) = v.trim().parse::<usize>()
                {
                    content_len = parsed;
                }
            }
            if content_len > 16 * 1024 * 1024 {
                anyhow::bail!("MCP JSON-RPC payload too large ({content_len} bytes)");
            }
            let mut body = vec![0u8; content_len];
            reader.read_exact(&mut body)?;
            let value: Value = serde_json::from_slice(&body)?;
            return Ok(Some((value, Framing::ContentLength)));
        }
        let value: Value = serde_json::from_str(trimmed)?;
        return Ok(Some((value, Framing::Line)));
    }
}

fn write_jsonrpc_message(
    writer: &mut impl Write,
    msg: &Value,
    framing: Framing,
) -> anyhow::Result<()> {
    let body = serde_json::to_vec(msg)?;
    match framing {
        Framing::Line => {
            writer.write_all(&body)?;
            writer.write_all(b"\n")?;
        }
        Framing::ContentLength => {
            write!(writer, "Content-Length: {}\r\n\r\n", body.len())?;
            writer.write_all(&body)?;
        }
    }
    writer.flush()?;
    Ok(())
}

pub fn handle_jsonrpc_message(msg: Value) -> Option<Value> {
    let id = msg.get("id").cloned();
    let method = msg.get("method").and_then(Value::as_str).unwrap_or("");
    let params = msg.get("params").cloned().unwrap_or(Value::Null);

    // Notifications carry no `id` and expect no reply.
    let id = id?;

    let reply = match method {
        "initialize" => {
            let requested = params
                .get("protocolVersion")
                .and_then(Value::as_str)
                .unwrap_or(LATEST_PROTOCOL);
            let version = if PROTOCOL_VERSIONS.contains(&requested) {
                requested
            } else {
                LATEST_PROTOCOL
            };
            json!({
                "jsonrpc": "2.0",
                "id": id,
                "result": {
                    "protocolVersion": version,
                    "capabilities": {
                        "tools": { "listChanged": false }
                    },
                    "serverInfo": {
                        "name": klang_toolchain::KLANG_MCP_SERVER_NAME,
                        "version": env!("CARGO_PKG_VERSION"),
                    },
                    "instructions": SERVER_INSTRUCTIONS,
                }
            })
        }
        "ping" => json!({ "jsonrpc": "2.0", "id": id, "result": {} }),
        "tools/list" => json!({
            "jsonrpc": "2.0",
            "id": id,
            "result": { "tools": tool_definitions() }
        }),
        "tools/call" => {
            let name = params.get("name").and_then(Value::as_str).unwrap_or("");
            let args = params
                .get("arguments")
                .cloned()
                .unwrap_or_else(|| json!({}));
            match call_tool(name, &args) {
                Ok(structured) => {
                    let is_err = structured
                        .get("ok")
                        .and_then(Value::as_bool)
                        .is_some_and(|ok| !ok);
                    let text = serde_json::to_string_pretty(&structured)
                        .unwrap_or_else(|_| structured.to_string());
                    json!({
                        "jsonrpc": "2.0",
                        "id": id,
                        "result": {
                            "content": [{ "type": "text", "text": text }],
                            "structuredContent": structured,
                            "isError": is_err,
                        }
                    })
                }
                Err(err) => json!({
                    "jsonrpc": "2.0",
                    "id": id,
                    "result": {
                        "content": [{ "type": "text", "text": err }],
                        "isError": true,
                    }
                }),
            }
        }
        _ => json!({
            "jsonrpc": "2.0",
            "id": id,
            "error": { "code": -32601, "message": format!("method not found: {method}") }
        }),
    };
    Some(reply)
}

pub fn tool_definitions() -> Vec<Value> {
    let offline_locked = json!({
        "type": "boolean",
        "description": "Require an exact k.lock and never fetch dependencies (--offline --locked)."
    });
    vec![
        json!({
            "name": "k_toolchain_info",
            "description": "Report KCode's built-in K compiler (`k`), stdlib, Language Server (`k lsp --probe`), and optional `k doctor` diagnostics.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "doctor": { "type": "boolean", "description": "Include full `k doctor` output." }
                }
            }
        }),
        json!({
            "name": "k_check",
            "description": "Parse, typecheck, lifetime-check, and bounds-check a K source file or project (`k check --diagnostics json`).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "offlineLocked": offline_locked,
                    "path": { "type": "string", "description": "Path to a .k file or project directory." },
                    "cwd": { "type": "string", "description": "Optional working directory." }
                },
                "required": ["path"]
            }
        }),
        json!({
            "name": "k_claims",
            "description": "Inspect K per-function verification certificates (`k claims --json`): checkfree/abortfree/total proofs, kept bounds checks with exact `why` reasons, effects, and FFI assumptions.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "offlineLocked": offline_locked,
                    "path": { "type": "string", "description": "Path to a .k file." },
                    "only": { "type": "string", "description": "Optional function name or prefix filter (`--only`)." },
                    "fail_on_assumed_ffi": { "type": "boolean", "description": "Fail if any reachable extern/FFI is assumed." },
                    "cwd": { "type": "string", "description": "Optional working directory." }
                },
                "required": ["path"]
            }
        }),
        json!({
            "name": "k_test",
            "description": "Discover and execute K tests (`k test`) in a project directory or specific .k file.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "offlineLocked": offline_locked,
                    "cwd": { "type": "string", "description": "Project working directory." },
                    "path": { "type": "string", "description": "Optional test file or directory path." },
                    "filter": { "type": "string", "description": "Optional test filter pattern." }
                },
                "required": ["cwd"]
            }
        }),
        json!({
            "name": "k_run",
            "description": "Compile and run a K program in-process via TinyCC JIT (`k run`).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "offlineLocked": offline_locked,
                    "timeoutSecs": {
                        "type": "integer", "minimum": 5, "maximum": MAX_CMD_TIMEOUT_SECS,
                        "default": DEFAULT_CMD_TIMEOUT_SECS,
                        "description": "Maximum time to run and capture the program in seconds."
                    },
                    "path": { "type": "string", "description": "Path to a .k entry file." },
                    "cwd": { "type": "string", "description": "Optional working directory." },
                    "args": {
                        "type": "array",
                        "items": { "type": "string" },
                        "description": "Optional program arguments passed after `--`."
                    }
                },
                "required": ["path"]
            }
        }),
        json!({
            "name": "k_build",
            "description": "Build a K executable or library natively (`k build`).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "offlineLocked": offline_locked,
                    "path": { "type": "string", "description": "Path to a .k file or project directory." },
                    "output": { "type": "string", "description": "Optional output binary path (`-o`)." },
                    "opt": { "type": "string", "enum": ["O0", "O1", "O2", "O3"], "description": "Optimization level." },
                    "debug": { "type": "boolean", "description": "Enable `--debug` runtime source-line checks." },
                    "cwd": { "type": "string", "description": "Optional working directory." }
                },
                "required": ["path"]
            }
        }),
        json!({
            "name": "k_format",
            "description": "Format K source files in the standard layout (`k format`).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "path": { "type": "string", "description": "Path to a .k file or directory." },
                    "check": { "type": "boolean", "description": "Check formatting without rewriting files (`--check`)." },
                    "cwd": { "type": "string", "description": "Optional working directory." }
                },
                "required": ["path"]
            }
        }),
        json!({
            "name": "k_doc",
            "description": "Show K documentation for a source file, stdlib module, or symbol (`k doc`).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "target": { "type": "string", "description": "K file, module, or symbol target." },
                    "cwd": { "type": "string", "description": "Optional working directory." }
                },
                "required": ["target"]
            }
        }),
        json!({
            "name": "k_project",
            "description": "Manage K (`k.kcl`) projects and declarative dependencies (`init`, `new`, `add`, `remove`, `lock`, `install`, `tree`, `verify`, `audit`, `fetch`). Refuses `vendor` to enforce declarative `k.kcl` discipline.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "action": {
                        "type": "string",
                        "enum": ["init", "new", "add", "remove", "lock", "install", "tree", "verify", "audit", "fetch"]
                    },
                    "cwd": { "type": "string", "description": "Working directory." },
                    "args": {
                        "type": "array",
                        "items": { "type": "string" },
                        "description": "Additional subcommand arguments (e.g. package spec `owner/repo` or project name)."
                    }
                },
                "required": ["action", "cwd"]
            }
        }),
        json!({
            "name": "k_lsp",
            "description": "Query the built-in K Language Server (`k lsp --stdio`, LSP 3.17) for real diagnostics, hover, go-to-definition, references, document symbols, workspace symbols, or completions.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "action": {
                        "type": "string",
                        "enum": ["diagnostics", "hover", "definition", "references", "document_symbols", "workspace_symbols", "completion"]
                    },
                    "file": { "type": "string", "description": "Absolute .k path or path relative to root (default: the current directory)." },
                    "root": { "type": "string", "description": "Optional workspace root directory (defaults to file's parent)." },
                    "line": { "type": "integer", "description": "0-based line number (for hover/definition/references/completion)." },
                    "character": { "type": "integer", "description": "0-based UTF-16 column (for hover/definition/references/completion)." },
                    "query": { "type": "string", "description": "Symbol search query (for workspace_symbols)." }
                },
                "required": ["action", "file"]
            }
        }),
    ]
}

fn require_toolchain() -> Result<KlangToolchain, String> {
    klang_toolchain::resolve(None).ok_or_else(|| {
        "Built-in K compiler (`k`) was not found. Set KCODE_KLANG_HOME or install klang under ~/.klang/current.".to_owned()
    })
}

fn arg_str<'a>(args: &'a Value, key: &str) -> Result<&'a str, String> {
    args.get(key)
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| format!("missing required string argument `{key}`"))
}

fn opt_str<'a>(args: &'a Value, key: &str) -> Option<&'a str> {
    args.get(key)
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
}

// Drain both pipes through EOF even after the retained prefix fills. A child may
// block writing either stream before it can exit, including during a failed build.
async fn capture_output(
    mut pipe: impl tokio::io::AsyncRead + Unpin,
) -> std::io::Result<(String, bool)> {
    use tokio::io::AsyncReadExt;

    let mut bytes = Vec::new();
    (&mut pipe)
        .take(MAX_OUTPUT_BYTES as u64)
        .read_to_end(&mut bytes)
        .await?;
    let discarded = tokio::io::copy(&mut pipe, &mut tokio::io::sink()).await?;
    let mut text = String::from_utf8_lossy(&bytes).into_owned();
    let truncated = discarded != 0 || text.len() > MAX_OUTPUT_BYTES;
    // Replacing invalid or split UTF-8 sequences can expand a byte prefix.
    text.truncate(text.floor_char_boundary(MAX_OUTPUT_BYTES));
    Ok((text, truncated))
}

struct CommandOutput {
    status: std::process::ExitStatus,
    stdout: (String, bool),
    stderr: (String, bool),
}

async fn collect_output(
    cmd: std::process::Command,
    timeout: Duration,
) -> std::io::Result<CommandOutput> {
    let mut cmd = tokio::process::Command::from(cmd);
    #[cfg(unix)]
    cmd.process_group(0);
    let mut child = cmd.kill_on_drop(true).spawn()?;
    let stdout = child.stdout.take().expect("k stdout is piped");
    let stderr = child.stderr.take().expect("k stderr is piped");

    let result = tokio::time::timeout(timeout, async {
        let (stdout, stderr) = tokio::try_join!(capture_output(stdout), capture_output(stderr))?;
        // Reap only after EOF so a descendant holding the pipes cannot outlive
        // the deadline or let the process group leader's PID be reused.
        let status = child.wait().await?;
        Ok(CommandOutput {
            status,
            stdout,
            stderr,
        })
    })
    .await
    .unwrap_or_else(|_| Err(std::io::ErrorKind::TimedOut.into()));
    if result.is_err() {
        #[cfg(unix)]
        if let Some(pid) = child.id() {
            // SAFETY: process_group(0) created a private group for this unreaped child.
            unsafe { libc::kill(-(pid as libc::pid_t), libc::SIGKILL) };
        }
        let _ = child.start_kill();
        child.wait().await?;
    }
    result
}

fn run_k_command(
    tc: &KlangToolchain,
    k_args: &[String],
    cwd: Option<&str>,
    timeout_secs: u64,
) -> Result<Value, String> {
    let mut cmd = tc.command();
    cmd.args(k_args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    if let Some(dir) = cwd {
        cmd.current_dir(dir);
    }
    let timeout = Duration::from_secs(timeout_secs.clamp(5, MAX_CMD_TIMEOUT_SECS));
    // The synchronous MCP entry point may run inside another Tokio runtime.
    // Keep all child I/O on a single, independently owned event loop.
    let output = std::thread::Builder::new()
        .name("klang-command".into())
        .spawn(move || {
            tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()?
                .block_on(collect_output(cmd, timeout))
        })
        .map_err(|e| format!("failed to start K command worker: {e}"))?
        .join()
        .map_err(|_| "K command worker panicked".to_owned())?
        .map_err(|e| {
            if e.kind() == std::io::ErrorKind::TimedOut {
                format!(
                    "`k {}` timed out after {}s",
                    k_args.join(" "),
                    timeout.as_secs()
                )
            } else {
                format!("failed to execute `{}`: {e}", tc.compiler.display())
            }
        })?;
    let CommandOutput {
        status,
        stdout: (stdout, stdout_truncated),
        stderr: (stderr, stderr_truncated),
    } = output;
    let exit_code = status.code().unwrap_or(-1);
    let parsed_json = if stdout_truncated {
        None
    } else {
        serde_json::from_str::<Value>(stdout.trim()).ok()
    };

    let mut out = json!({
        "ok": status.success(),
        "exitCode": exit_code,
        "command": format!("k {}", k_args.join(" ")),
        "stdout": stdout,
        "stderr": stderr,
    });
    if stdout_truncated || stderr_truncated {
        out["truncated"] = json!(true);
    }
    if let Some(parsed) = parsed_json {
        out["json"] = parsed;
    }
    Ok(out)
}

fn compiler_args(command: &str, args: &Value) -> Result<Vec<String>, String> {
    let mut flags = vec![command.to_owned()];
    match args.get("offlineLocked") {
        None | Some(Value::Bool(false)) => {}
        Some(Value::Bool(true)) => flags.extend(["--offline".to_owned(), "--locked".to_owned()]),
        Some(_) => return Err("offlineLocked must be a boolean".to_owned()),
    }
    Ok(flags)
}

pub fn call_tool(name: &str, args: &Value) -> Result<Value, String> {
    let tc = require_toolchain()?;
    match name {
        "k_toolchain_info" => {
            let probed = tc.clone().with_probes();
            let mut res = json!({
                "ok": true,
                "toolchain": probed,
                "mcpServer": klang_toolchain::KLANG_MCP_SERVER_NAME,
            });
            if args.get("doctor").and_then(Value::as_bool) == Some(true) {
                res["doctor"] = run_k_command(&tc, &["doctor".into()], None, 30)?;
            }
            Ok(res)
        }
        "k_check" => {
            let path = arg_str(args, "path")?;
            let mut k_args = compiler_args("check", args)?;
            k_args.extend(["--diagnostics".into(), "json".into(), path.into()]);
            run_k_command(&tc, &k_args, opt_str(args, "cwd"), DEFAULT_CMD_TIMEOUT_SECS)
        }
        "k_claims" => {
            let path = arg_str(args, "path")?;
            let cwd = opt_str(args, "cwd");
            let mut k_args = compiler_args("claims", args)?;
            k_args.push("--json".into());
            if let Some(only) = opt_str(args, "only") {
                k_args.push("--only".into());
                k_args.push(only.into());
            }
            if args.get("fail_on_assumed_ffi").and_then(Value::as_bool) == Some(true) {
                k_args.push("--fail-on-assumed-ffi".into());
            }
            k_args.push(path.into());
            let mut res = run_k_command(&tc, &k_args, cwd, DEFAULT_CMD_TIMEOUT_SECS)?;
            if res.get("ok").and_then(Value::as_bool) == Some(false)
                && res
                    .get("stderr")
                    .and_then(Value::as_str)
                    .is_some_and(|s| s.contains("unknown command claims"))
            {
                if args.get("fail_on_assumed_ffi").and_then(Value::as_bool) == Some(true) {
                    return Err("Installed K compiler cannot check --fail-on-assumed-ffi".into());
                }
                // Older released `k` binaries (e.g. v0.8.5) do not yet ship the `claims` subcommand;
                // fall back to `k check --bce-lines --stats` so callers still get real BCE & verification output.
                let mut fallback_args = compiler_args("check", args)?;
                fallback_args.extend(["--bce-lines".into(), "--stats".into(), path.into()]);
                res = run_k_command(&tc, &fallback_args, cwd, DEFAULT_CMD_TIMEOUT_SECS)?;
                res["fallbackFromClaims"] = json!(true);
            }
            Ok(res)
        }
        "k_test" => {
            let cwd = arg_str(args, "cwd")?;
            let mut k_args = compiler_args("test", args)?;
            k_args.push("--require-tests".into());
            if let Some(path) = opt_str(args, "path") {
                k_args.push(path.into());
            }
            if let Some(filter) = opt_str(args, "filter") {
                k_args.push("--filter".into());
                k_args.push(filter.into());
            }
            run_k_command(&tc, &k_args, Some(cwd), 120)
        }
        "k_run" => {
            let path = arg_str(args, "path")?;
            let mut k_args = compiler_args("run", args)?;
            k_args.push(path.into());
            let timeout_secs = match args.get("timeoutSecs") {
                None => DEFAULT_CMD_TIMEOUT_SECS,
                Some(value) => value
                    .as_u64()
                    .filter(|n| (5..=MAX_CMD_TIMEOUT_SECS).contains(n))
                    .ok_or_else(|| {
                        format!("timeoutSecs must be an integer in 5..={MAX_CMD_TIMEOUT_SECS}")
                    })?,
            };
            if let Some(extra) = args.get("args").and_then(Value::as_array)
                && !extra.is_empty()
            {
                k_args.push("--".into());
                for item in extra {
                    if let Some(s) = item.as_str() {
                        k_args.push(s.to_owned());
                    }
                }
            }
            run_k_command(&tc, &k_args, opt_str(args, "cwd"), timeout_secs)
        }
        "k_build" => {
            let path = arg_str(args, "path")?;
            let mut k_args = compiler_args("build", args)?;
            if let Some(opt) = opt_str(args, "opt")
                && matches!(opt, "O0" | "O1" | "O2" | "O3")
            {
                k_args.push(format!("-{opt}"));
            }
            if args.get("debug").and_then(Value::as_bool) == Some(true) {
                k_args.push("--debug".into());
            }
            k_args.push(path.into());
            if let Some(output) = opt_str(args, "output") {
                k_args.push("-o".into());
                k_args.push(output.into());
            }
            run_k_command(&tc, &k_args, opt_str(args, "cwd"), 120)
        }
        "k_format" => {
            let path = arg_str(args, "path")?;
            let mut k_args = vec!["format".into()];
            if args.get("check").and_then(Value::as_bool) == Some(true) {
                k_args.push("--check".into());
            }
            k_args.push(path.into());
            run_k_command(&tc, &k_args, opt_str(args, "cwd"), DEFAULT_CMD_TIMEOUT_SECS)
        }
        "k_doc" => {
            let target = arg_str(args, "target")?;
            run_k_command(
                &tc,
                &["doc".into(), target.into()],
                opt_str(args, "cwd"),
                DEFAULT_CMD_TIMEOUT_SECS,
            )
        }
        "k_project" => {
            let action = arg_str(args, "action")?;
            if action == "vendor" {
                return Err(
                    "Refusing `k vendor`: KCode enforces declarative dependencies in `k.kcl` (`k add` + `k lock` -> `k.lock`) instead of vendored copies.".to_owned(),
                );
            }
            if !matches!(
                action,
                "init"
                    | "new"
                    | "add"
                    | "remove"
                    | "lock"
                    | "install"
                    | "tree"
                    | "verify"
                    | "audit"
                    | "fetch"
            ) {
                return Err(format!("unsupported k_project action `{action}`"));
            }
            let cwd = arg_str(args, "cwd")?;
            let mut k_args = vec![action.into()];
            if let Some(extra) = args.get("args").and_then(Value::as_array) {
                for item in extra {
                    if let Some(s) = item.as_str() {
                        k_args.push(s.to_owned());
                    }
                }
            }
            run_k_command(&tc, &k_args, Some(cwd), 120)
        }
        "k_lsp" => run_lsp_query(&tc, args),
        _ => Err(format!("unknown klang MCP tool `{name}`")),
    }
}

fn path_to_file_uri(path: &Path) -> String {
    let canonical = std::fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf());
    let raw = canonical.to_string_lossy().replace('\\', "/");
    let encoded: String = raw
        .bytes()
        .map(|b| {
            if b.is_ascii_alphanumeric() || b"/-._~:".contains(&b) {
                (b as char).to_string()
            } else {
                format!("%{b:02X}")
            }
        })
        .collect();
    if encoded.starts_with('/') {
        format!("file://{encoded}")
    } else {
        format!("file:///{encoded}")
    }
}

fn write_lsp_frame(writer: &mut impl Write, payload: &Value) -> std::io::Result<()> {
    let bytes = serde_json::to_vec(payload)?;
    write!(writer, "Content-Length: {}\r\n\r\n", bytes.len())?;
    writer.write_all(&bytes)?;
    writer.flush()
}

fn read_lsp_frame(reader: &mut impl BufRead) -> std::io::Result<Option<Value>> {
    let mut header = String::new();
    let mut content_len: Option<usize> = None;
    loop {
        header.clear();
        let n = reader.read_line(&mut header)?;
        if n == 0 {
            return Ok(None);
        }
        if header == "\r\n" || header == "\n" {
            break;
        }
        if let Some((k, v)) = header.split_once(':')
            && k.trim().eq_ignore_ascii_case("content-length")
            && let Ok(parsed) = v.trim().parse::<usize>()
        {
            content_len = Some(parsed);
        }
    }
    let Some(len) = content_len else {
        return Ok(None);
    };
    let mut buf = vec![0u8; len];
    reader.read_exact(&mut buf)?;
    serde_json::from_slice(&buf)
        .map(Some)
        .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidData, e))
}

fn run_lsp_query(tc: &KlangToolchain, args: &Value) -> Result<Value, String> {
    let action = arg_str(args, "action")?;
    let file_arg = arg_str(args, "file")?;
    // Resolve the file once. Its inferred parent is the LSP working directory,
    // not another prefix to apply to an already cwd-relative file.
    let explicit_root = opt_str(args, "root").map(PathBuf::from);
    let file_path = match &explicit_root {
        Some(root) => root.join(file_arg),
        None => PathBuf::from(file_arg),
    };
    let file_path = std::path::absolute(file_path)
        .map_err(|e| format!("failed to resolve `{file_arg}`: {e}"))?;
    let root_path =
        explicit_root.unwrap_or_else(|| file_path.parent().unwrap_or(Path::new(".")).to_path_buf());
    let source = std::fs::read_to_string(&file_path)
        .map_err(|e| format!("failed to read `{}`: {e}", file_path.display()))?;
    let file_uri = path_to_file_uri(&file_path);
    let root_uri = path_to_file_uri(&root_path);

    let mut cmd = tc.command();
    cmd.args(["lsp", "--stdio"])
        .current_dir(&root_path)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    if let Some(stdlib) = &tc.stdlib {
        cmd.arg("--stdlib").arg(stdlib);
    }

    let mut child = cmd
        .spawn()
        .map_err(|e| format!("failed to spawn `k lsp --stdio`: {e}"))?;
    let mut stdin = child
        .stdin
        .take()
        .ok_or_else(|| "failed to open k lsp stdin".to_owned())?;
    let stdout = child
        .stdout
        .take()
        .ok_or_else(|| "failed to open k lsp stdout".to_owned())?;

    let (tx, rx) = std::sync::mpsc::channel::<Value>();
    let reader_thread = std::thread::spawn(move || {
        let mut reader = BufReader::new(stdout);
        while let Ok(Some(msg)) = read_lsp_frame(&mut reader) {
            if tx.send(msg).is_err() {
                break;
            }
        }
    });

    let mut init_options = json!({
        "entryFiles": [file_path.to_string_lossy()],
    });
    if let Some(stdlib) = &tc.stdlib {
        init_options["stdlib"] = json!(stdlib.to_string_lossy());
    }

    let result = (|| -> Result<Value, String> {
        let deadline = Instant::now() + LSP_TIMEOUT;
        write_lsp_frame(
            &mut stdin,
            &json!({
                "jsonrpc": "2.0",
                "id": 1,
                "method": "initialize",
                "params": {
                    "processId": std::process::id(),
                    "rootUri": root_uri,
                    "capabilities": {},
                    "initializationOptions": init_options,
                }
            }),
        )
        .map_err(|e| format!("k lsp initialize write failed: {e}"))?;

        let mut diagnostics: Vec<Value> = Vec::new();
        let mut initialized = false;
        while !initialized {
            let left = deadline
                .checked_duration_since(Instant::now())
                .ok_or_else(|| "k lsp initialize timed out".to_owned())?;
            let msg = rx
                .recv_timeout(left)
                .map_err(|_| "k lsp initialize timed out".to_owned())?;
            if msg.get("method").and_then(Value::as_str) == Some("textDocument/publishDiagnostics")
            {
                if let Some(p) = msg.get("params") {
                    diagnostics.push(p.clone());
                }
            } else if msg.get("id") == Some(&json!(1)) {
                initialized = true;
            }
        }

        write_lsp_frame(
            &mut stdin,
            &json!({ "jsonrpc": "2.0", "method": "initialized", "params": {} }),
        )
        .map_err(|e| format!("k lsp initialized notification failed: {e}"))?;

        write_lsp_frame(
            &mut stdin,
            &json!({
                "jsonrpc": "2.0",
                "method": "textDocument/didOpen",
                "params": {
                    "textDocument": {
                        "uri": file_uri,
                        "languageId": "k",
                        "version": 1,
                        "text": source,
                    }
                }
            }),
        )
        .map_err(|e| format!("k lsp didOpen failed: {e}"))?;

        let line = args.get("line").and_then(Value::as_u64).unwrap_or(0);
        let character = args.get("character").and_then(Value::as_u64).unwrap_or(0);

        let query_req: Option<(&str, Value)> = match action {
            "diagnostics" => None,
            "hover" => Some((
                "textDocument/hover",
                json!({
                    "textDocument": { "uri": file_uri },
                    "position": { "line": line, "character": character }
                }),
            )),
            "definition" => Some((
                "textDocument/definition",
                json!({
                    "textDocument": { "uri": file_uri },
                    "position": { "line": line, "character": character }
                }),
            )),
            "references" => Some((
                "textDocument/references",
                json!({
                    "textDocument": { "uri": file_uri },
                    "position": { "line": line, "character": character },
                    "context": { "includeDeclaration": true }
                }),
            )),
            "document_symbols" => Some((
                "textDocument/documentSymbol",
                json!({ "textDocument": { "uri": file_uri } }),
            )),
            "workspace_symbols" => Some((
                "workspace/symbol",
                json!({ "query": opt_str(args, "query").unwrap_or("") }),
            )),
            "completion" => Some((
                "textDocument/completion",
                json!({
                    "textDocument": { "uri": file_uri },
                    "position": { "line": line, "character": character }
                }),
            )),
            other => return Err(format!("unsupported k_lsp action `{other}`")),
        };

        let mut lsp_response = Value::Null;
        if let Some((method, params)) = query_req {
            write_lsp_frame(
                &mut stdin,
                &json!({
                    "jsonrpc": "2.0",
                    "id": 2,
                    "method": method,
                    "params": params,
                }),
            )
            .map_err(|e| format!("k lsp `{method}` write failed: {e}"))?;

            loop {
                let left = deadline
                    .checked_duration_since(Instant::now())
                    .ok_or_else(|| format!("k lsp `{method}` timed out"))?;
                let msg = rx
                    .recv_timeout(left)
                    .map_err(|_| format!("k lsp `{method}` timed out"))?;
                if msg.get("method").and_then(Value::as_str)
                    == Some("textDocument/publishDiagnostics")
                {
                    if let Some(p) = msg.get("params") {
                        diagnostics.push(p.clone());
                    }
                    continue;
                }
                if msg.get("id") == Some(&json!(2)) {
                    if let Some(err) = msg.get("error") {
                        return Err(format!("k lsp `{method}` error: {err}"));
                    }
                    lsp_response = msg.get("result").cloned().unwrap_or(Value::Null);
                    break;
                }
            }
        } else {
            // Drain diagnostics published on didOpen; use a lightweight documentSymbol barrier so
            // we don't rely on arbitrary sleep durations.
            write_lsp_frame(
                &mut stdin,
                &json!({
                    "jsonrpc": "2.0",
                    "id": 2,
                    "method": "textDocument/documentSymbol",
                    "params": { "textDocument": { "uri": file_uri } }
                }),
            )
            .map_err(|e| format!("k lsp diagnostics sync write failed: {e}"))?;
            loop {
                let left = deadline
                    .checked_duration_since(Instant::now())
                    .ok_or_else(|| "k lsp diagnostics timed out".to_owned())?;
                let msg = rx
                    .recv_timeout(left)
                    .map_err(|_| "k lsp diagnostics timed out".to_owned())?;
                if msg.get("method").and_then(Value::as_str)
                    == Some("textDocument/publishDiagnostics")
                {
                    if let Some(p) = msg.get("params") {
                        diagnostics.push(p.clone());
                    }
                    continue;
                }
                if msg.get("id") == Some(&json!(2)) {
                    break;
                }
            }
        }

        let _ = write_lsp_frame(
            &mut stdin,
            &json!({ "jsonrpc": "2.0", "id": 3, "method": "shutdown", "params": null }),
        );
        let _ = write_lsp_frame(
            &mut stdin,
            &json!({ "jsonrpc": "2.0", "method": "exit", "params": null }),
        );

        Ok(json!({
            "ok": true,
            "action": action,
            "file": file_path.display().to_string(),
            "result": lsp_response,
            "diagnostics": diagnostics,
        }))
    })();

    drop(stdin);
    let _ = child.kill();
    let _ = child.wait();
    let _ = reader_thread.join();
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn capture_enforces_the_byte_limit_after_utf8_conversion() {
        let exact = vec![b'a'; MAX_OUTPUT_BYTES];
        let (text, truncated) = capture_output(exact.as_slice()).await.unwrap();
        assert!(!truncated);
        assert_eq!(text.as_bytes(), exact);

        let mut split = vec![b'a'; MAX_OUTPUT_BYTES - 1];
        split.extend_from_slice("界".as_bytes());
        let (text, truncated) = capture_output(split.as_slice()).await.unwrap();
        assert!(truncated);
        assert_eq!(text.as_bytes(), &split[..MAX_OUTPUT_BYTES - 1]);

        let invalid = vec![0xff; MAX_OUTPUT_BYTES];
        let (text, truncated) = capture_output(invalid.as_slice()).await.unwrap();
        assert!(truncated);
        assert!(text.len() <= MAX_OUTPUT_BYTES);
        assert!(text.len() > MAX_OUTPUT_BYTES - 3);
        assert!(text.chars().all(|c| c == char::REPLACEMENT_CHARACTER));
    }

    #[test]
    fn mcp_initialize_and_tools_list_expose_all_10_klang_tools() {
        let init = handle_jsonrpc_message(json!({
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": { "protocolVersion": "2025-03-26" }
        }))
        .unwrap();
        assert_eq!(init["result"]["serverInfo"]["name"], "klang");
        assert_eq!(init["result"]["protocolVersion"], "2025-03-26");

        let list = handle_jsonrpc_message(json!({
            "jsonrpc": "2.0",
            "id": 2,
            "method": "tools/list",
            "params": {}
        }))
        .unwrap();
        let names: Vec<&str> = list["result"]["tools"]
            .as_array()
            .unwrap()
            .iter()
            .filter_map(|t| t["name"].as_str())
            .collect();
        assert_eq!(
            names,
            vec![
                "k_toolchain_info",
                "k_check",
                "k_claims",
                "k_test",
                "k_run",
                "k_build",
                "k_format",
                "k_doc",
                "k_project",
                "k_lsp",
            ]
        );
    }

    #[test]
    fn k_project_refuses_vendor_discipline_violation() {
        if klang_toolchain::resolve(None).is_none() {
            return;
        }
        let err = call_tool("k_project", &json!({ "action": "vendor", "cwd": "." })).unwrap_err();
        assert!(err.contains("k.kcl"));
    }

    #[test]
    fn live_klang_compiler_and_lsp_end_to_end_when_installed() {
        if klang_toolchain::resolve(None).is_none() {
            return;
        }
        let tmp = tempfile::tempdir().unwrap();
        let file = tmp.path().join("hello.k");
        std::fs::write(
            &file,
            "import std;\n\ncheckfree fn add(a: i64, b: i64) -> i64 {\n    return a + b;\n}\n\nfn main() {\n    print(add(20, 22), \"\\n\");\n}\n",
        )
        .unwrap();

        let info = call_tool("k_toolchain_info", &json!({})).unwrap();
        assert_eq!(info["ok"], true);
        assert!(
            info["toolchain"]["lspProtocol"]
                .as_str()
                .is_some_and(|s| s.contains("3.17")),
            "expected k lsp 3.17 probe: {info}"
        );

        let check = call_tool("k_check", &json!({ "path": file.to_string_lossy() })).unwrap();
        assert_eq!(check["ok"], true, "k_check failed: {check}");

        let claims = call_tool(
            "k_claims",
            &json!({ "path": file.to_string_lossy(), "only": "add" }),
        )
        .unwrap();
        assert_eq!(claims["ok"], true, "k_claims failed: {claims}");

        let run = call_tool("k_run", &json!({ "path": file.to_string_lossy() })).unwrap();
        assert_eq!(run["ok"], true, "k_run failed: {run}");
        assert!(
            run["stdout"].as_str().unwrap_or("").contains("42"),
            "unexpected stdout: {run}"
        );

        let syms = call_tool(
            "k_lsp",
            &json!({
                "action": "document_symbols",
                "file": file.to_string_lossy(),
                "root": tmp.path().to_string_lossy(),
            }),
        )
        .unwrap();
        assert_eq!(syms["ok"], true, "k_lsp document_symbols failed: {syms}");
        let syms_str = syms["result"].to_string();
        assert!(
            syms_str.contains("add") && syms_str.contains("main"),
            "expected add/main symbols: {syms}"
        );

        let hover = call_tool(
            "k_lsp",
            &json!({
                "action": "hover",
                "file": file.to_string_lossy(),
                "root": tmp.path().to_string_lossy(),
                "line": 7,
                "character": 11,
            }),
        )
        .unwrap();
        assert_eq!(hover["ok"], true, "k_lsp hover failed: {hover}");
    }
}
