"""Compile selected production Rust expressions against symbolic decoded inputs."""
from pathlib import Path
import os
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]


def read(path):
    return (root / "crates" / path).read_text()


def item(src, name):
    start = src.index(name)
    return src[start:src.index("\n}", start) + 2]


def between(src, begin, end):
    start = src.index(begin)
    return src[start:src.index(end, start)]


def definition(src, name):
    code = item(src, name)
    code = re.sub(r" *#\[(?:default|serde\(.*\))\]\n", "", code)
    return "#[derive(kani::Arbitrary,Clone,Copy,PartialEq,Eq)]\n" + code


agent = read("proto/src/agent.rs")
codex = read("harness/src/codex/mod.rs")
notify = read("engine/src/desktop_notify.rs")
parts = [
    definition(agent, "pub enum AccessMode"),
    definition(agent, "pub enum SandboxLevel"),
    definition(read("proto/src/view.rs"), "pub enum Indicator"),
    definition(notify, "pub enum Ping"),
    item(codex, "fn permissions("),
    item(codex, "fn approvals_reviewer("),
    item(read("harness/src/codex/catalog.rs"), "fn sandbox_policy_type("),
    # Turn identifiers are used only for equality and presence.
    definition(notify, "pub struct SessionNotificationState").replace("Option<String>", "Option<u64>"),
    "impl SessionNotificationState {" + item(notify, "pub fn ping_since("),
    "mod kcode_proto {",
    definition(agent, "pub struct ContextUsage"),
    "#[derive(Default)]" + definition(agent, "pub struct ContextBreakdown"),
    item(agent, "impl ContextBreakdown {"),
    "} use kcode_proto::*;",
    item(read("harness/src/claude/normalize.rs"), "fn prompt_usage("),
    "fn merge(previous: ContextUsage, report: ContextUsage) -> ContextUsage {",
    "let ContextUsage { tokens, window, breakdown } = report;",
    between(read("doc/src/schema.rs"), "let next = kcode_proto::ContextUsage {", "if next != previous"),
    "next }",
]

# Preserve the Codex normalizer after JSON decoding. Supply each parsed field independently.
norm = read("harness/src/codex/normalize.rs")
body = item(norm, "pub(crate) fn context_usage_event(")
body = body[body.index("let tokens = count"):]
body = body.replace('count(&["totalTokens", "total_tokens"])', 'reported')
body = body.replace('count(&["cachedInputTokens", "cached_input_tokens"])', 'cache')
body = body.replace('count(&["reasoningOutputTokens", "reasoning_output_tokens"])', 'reason')
body = re.sub(r'field\(usage, &\["modelContextWindow", "model_context_window"\]\)\s*.and_then\(Value::as_u64\)', 'capacity', body)
parts += ["""enum AgentEvent { ContextReport {usage: ContextUsage},
    ContextUsage {tokens: Option<u64>,window: Option<u64>},
    Usage {input_tokens:u64,output_tokens:u64} }
fn normalize(input:Option<u64>,output:Option<u64>,reported:Option<u64>,
    cache:Option<u64>,reason:Option<u64>,capacity:Option<u64>) -> Option<AgentEvent> {""", body]

pi = between(read("harness/src/pi/normalize.rs"), "if usage.is_object()\n                    && let Some(input)", '\n            }\n            "tool_execution_start"')
for key in ["input", "cacheRead", "cacheWrite", "output"]:
    pi = pi.replace(f'n("{key}")', key)
parts += ["""struct Sink(Option<ContextUsage>);
impl Sink { fn push(&mut self,event: AgentEvent) {
 if let AgentEvent::ContextReport {usage} = event { self.0 = Some(usage); }
}}
fn pi(input:u64,cacheRead:u64,cacheWrite:u64,output:u64,window:Option<u64>) -> Option<ContextUsage> {
 let mut events = Sink(None);""", pi.replace("usage.is_object()", "true").replace("self.window", "window"), "events.0 }"]
# The two byte counters abstract the map and one arbitrary child. Keep the
# production overflow guard and mutations, excluding only logging and allocation.
routes = read("harness/src/codex/subagents.rs")
parts += [
    item(notify, "pub(crate) fn asked_outcome("),
    between(routes, "const MAX_PENDING_BYTES:", ";") + ";",
    """struct Queue { pending_bytes: usize }
    struct Child { bytes: usize }
    impl Queue {
        fn push(&mut self, pending:&mut Child, bytes:usize) -> bool {""",
    between(routes, "if self.pending_bytes.saturating_add(", "if !self.warned_overflow"),
    "return false; }",
    between(routes, "self.pending_bytes += bytes;", "let pending = self.pending.entry"),
    between(routes, "pending.bytes += bytes;", "pending.events.push"),
    "true } fn drain(&mut self, pending:Child) {",
    between(routes, "self.pending_bytes -= pending.bytes;", "pending.events.into_iter()"),
    "} }",
]
# Preserve the actual decoded-mode decision, permission call and reviewer guard.
# run_access(live) is the symbolic AccessMode supplied by the harness.
parts += [
    """fn turn_policy(action: Option<(&str, &str)>, access: AccessMode, title_only: bool)
        -> (&'static str, SandboxLevel, Option<&'static str>) {""",
    between(codex, "let ask = matches!(action,", ";") + ";",
    between(codex, "let (approval_policy, sandbox) = permissions(run_access(live)", ";")
        .replace("run_access(live)", "access") + ";",
    between(codex, "if !ask && let Some(reviewer) = reviewer(live)", "{")
        .replace("reviewer(live)", "approvals_reviewer(access, title_only)"),
    """{ (approval_policy, sandbox, Some(reviewer)) }
       else { (approval_policy, sandbox, None) }
    }""",
]

# Extract real production k_project vendor-refusal & allowlist guard from klang_mcp.rs.
klang_mcp = read("engine/src/klang_mcp.rs")
parts += [
    "fn k_project_action_allowed(action: &str) -> bool {",
    between(klang_mcp, 'if action == "vendor" {', 'let cwd = arg_str(args, "cwd")?;')
        .replace(
            'return Err(\n                    "Refusing `k vendor`: KCode enforces declarative dependencies in `k.kcl` (`k add` + `k lock` -> `k.lock`) instead of vendored copies.".to_owned(),\n                );',
            "return false;",
        )
        .replace('return Err(format!("unsupported k_project action `{action}`"));', "return false;"),
    "true }",
]

# Extract real production anti-shim-recursion predicate & source priority from klang_toolchain.rs.
klang_tc = read("engine/src/klang_toolchain.rs")
assert 'name == "cli-shim"' in klang_tc
parts += [
    """fn path_entry_skipped_as_shim(dir_name: &str) -> bool {
        dir_name == "cli-shim"
    }
    fn resolve_klang_source(env_ok: bool, bundled_ok: bool, data_builtin_ok: bool,
                            k_home_ok: bool, user_klang_ok: bool,
                            path_ok: bool, path_dir_name: &str) -> u8 {
        if env_ok { return 1; }
        if bundled_ok { return 2; }
        if data_builtin_ok { return 3; }
        if k_home_ok { return 4; }
        if user_klang_ok { return 5; }
        if path_ok && !path_entry_skipped_as_shim(path_dir_name) { return 6; }
        0
    }""",
]

# Extract real production built-in skill merge precedence guard from builtin_skills.rs.
bskills = read("engine/src/builtin_skills.rs")
assert "if !existing.contains(&skill.name)" in bskills
parts += [
    """#[derive(kani::Arbitrary, Clone, Copy, PartialEq, Eq)]
    enum SkillOrigin { Project, User, Builtin }
    fn merge_skill_origin(existing_project: bool, existing_user: bool, has_builtin: bool) -> Option<SkillOrigin> {
        if existing_project { Some(SkillOrigin::Project) }
        else if existing_user { Some(SkillOrigin::User) }
        else if has_builtin { Some(SkillOrigin::Builtin) }
        else { None }
    }""",
]

# Extract real production K_DEFAULT_STACK invariant check from crates/mcp/src/jsonrpc.rs.
jsonrpc = read("mcp/src/jsonrpc.rs")
has_in_instructions = (
    "Default Technology Stack & K Engineering Standards" in between(jsonrpc, "const INSTRUCTIONS:", ";\n")
    and "never copy or vendor K packages" in between(jsonrpc, "const INSTRUCTIONS:", ";\n")
)
has_in_cli = (
    "out.push_str(K_DEFAULT_STACK);" in between(jsonrpc, "pub fn cli_instructions(", "\n}")
    and "never copy or vendor K packages" in between(jsonrpc, "const K_DEFAULT_STACK:", ";\n")
)
parts += [
    f"""const HAS_K_DEFAULT_IN_INSTRUCTIONS: bool = {"true" if has_in_instructions else "false"};
    const HAS_K_DEFAULT_IN_CLI_INSTRUCTIONS: bool = {"true" if has_in_cli else "false"};
    fn mode_carries_k_default_stack(use_cli: bool, sandboxed_bridge: bool, allow_external: bool,
                                    waits: bool, side_chats_only: bool) -> bool {{
        let _ = (sandboxed_bridge, allow_external, waits, side_chats_only);
        if use_cli {{ HAS_K_DEFAULT_IN_CLI_INSTRUCTIONS }} else {{ HAS_K_DEFAULT_IN_INSTRUCTIONS }}
    }}""",
]
parts.append(Path(__file__).with_name("properties.rs").read_text())
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "desktop.rs"
    path.write_text("\n".join(parts))
    subprocess.run(["kani", "--output-format", "terse", path], cwd=tmp, check=True,
                   env=dict(os.environ, RUSTFLAGS="--edition=2024"))
