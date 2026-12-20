"""Run Kani on the actual dependency-free Rust struct and impl from kcode-proto."""
from pathlib import Path
import subprocess
import os
import tempfile

root = Path(__file__).resolve().parents[2]
src = (root / "crates/proto/src/agent.rs").read_text()
start = src.index("pub struct ContextBreakdown {")
end = src.index("\n}", src.index("impl ContextBreakdown {", start)) + 2
code = src[start:end]
proof = """
#[kani::proof]
#[kani::unwind(15)]
fn disjoint_and_bounded() {
    let b: ContextBreakdown = kani::any();
    let total: u64 = kani::any();
    let content = b.system_prompt as u128 + b.tool_definitions as u128
        + b.rules as u128 + b.skills as u128 + b.dynamic_tools as u128
        + b.subagents as u128 + b.summary as u128 + b.conversation as u128;
    let counters = b.cached_input as u128 + b.input as u128
        + b.reasoning as u128 + b.output as u128;
    let expected = ((content > 0) != (counters > 0))
        && content + counters <= total as u128;
    assert_eq!(b.fits(total), expected);
}
"""
with tempfile.TemporaryDirectory() as d:
    path = Path(d) / "context.rs"
    path.write_text("#[derive(kani::Arbitrary)]\n" + code + proof)
    subprocess.run(["kani", "--output-format", "terse", path], cwd=d, check=True, env=dict(os.environ, RUSTFLAGS="--edition=2024"))
