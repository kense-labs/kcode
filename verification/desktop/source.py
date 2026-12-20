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
parts.append(Path(__file__).with_name("properties.rs").read_text())
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "desktop.rs"
    path.write_text("\n".join(parts))
    subprocess.run(["kani", "--output-format", "terse", path], cwd=tmp, check=True,
                   env=dict(os.environ, RUSTFLAGS="--edition=2024"))
