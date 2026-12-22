#!/usr/bin/env python3
"""Check the K MCP command lifecycle and the Rust output budget."""
from hashlib import sha256
import os
from pathlib import Path
import re
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
RUST = HERE.parents[1] / "crates/engine/src/klang_mcp.rs"
SOURCE_SHA = "a9683dc5267ead0bd03f679847184744fee047162d5da499b90c824fc6af8a57"
TLC_SHA = "b6cd3c359d6b9f5ee8af6699fb8e0e87606cbbff644954fbe79fd8f4b68da6f7"
FAULTS = {
    "unbounded": "PrefixBound",
    "early_reply": "DrainedBeforeReply",
    "parse_prefix": "CompleteJsonOnly",
    "leak": "Reaped",
    "wait_first": "Terminates",
}


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def replace_once(text, before, after):
    require(text.count(before) == 1, f"Expected one source site for {before}")
    return text.replace(before, after)


def smt(source, mutant):
    # Translate the Rust retention, truncation, and JSON admission decisions.
    cap = re.search(r"const MAX_OUTPUT_BYTES: usize = (\d+) \* (\d+);", source)
    limit = int(cap[1]) * int(cap[2])
    take = {"MAX_OUTPUT_BYTES as u64": limit, "MAX_OUTPUT_BYTES as u64 + 1": limit + 1}
    read_limit = take[re.search(r"\.take\((MAX_OUTPUT_BYTES[^)]+)\)", source)[1]]
    flag = re.search(r"let truncated = discarded != 0 (\|\||&&) text.len\(\) > MAX_OUTPUT_BYTES;", source)
    combine = {"||": "or", "&&": "and"}[flag[1]]
    parse = re.search(r"let parsed_json = if (stdout_truncated|false) \{", source)
    guard = {"stdout_truncated": "truncated", "false": "false"}[parse[1]]
    require("text.truncate(text.floor_char_boundary(MAX_OUTPUT_BYTES));" in source, "UTF-8 cap changed")
    # UTF-8 replacement expands an input byte to at most three bytes. The
    # preceding character boundary can move a cut back by at most three bytes.
    program = f"""
(set-logic QF_LIA)
(declare-const total Int)
(declare-const decoded Int)
(declare-const kept Int)
(define-fun raw () Int (ite (< total {read_limit}) total {read_limit}))
(define-fun discarded () Int (- total raw))
(define-fun truncated () Bool ({combine} (> discarded 0) (> decoded {limit})))
(define-fun may_parse () Bool (not {guard}))
(assert (and (>= total 0) (<= total 18446744073709551615)))
(assert (and (>= decoded raw) (<= decoded (* 3 raw))))
(assert (ite (<= decoded {limit}) (= kept decoded)
    (and (>= kept {limit - 3}) (<= kept {limit}))))
(check-sat)
(assert (or (> raw 524288) (> kept 524288)
    (not (= truncated (or (> total 524288) (> decoded 524288))))
    (and may_parse (or (< raw total) (< kept decoded)))))
(check-sat)
"""
    if mutant:
        # Also require a realizable counterexample on a purely ASCII stream.
        program += f"""
(assert (= decoded raw))
(assert (= kept (ite (> decoded {limit}) {limit} decoded)))
(check-sat)
(get-value (total raw decoded kept truncated may_parse))
"""
    result = subprocess.run(["z3", "-in", "-T:10"], input=program, text=True, capture_output=True, timeout=15)
    lines = result.stdout.splitlines()
    expected = ["sat", "sat" if mutant else "unsat"]
    require(result.returncode == 0 and not result.stderr and lines[:2] == expected,
            f"Unexpected solver result for {mutant}: {result}")
    if mutant:
        require(lines[2:3] == ["sat"], f"Missing ASCII counterexample for {mutant}")
        witness = " ".join(lines[3:])
        require(re.fullmatch(r"\(\(total \d+\)\s+\(raw \d+\)\s+\(decoded \d+\)\s+\(kept \d+\)"
                             r"\s+\(truncated (true|false)\)\s+\(may_parse (true|false)\)\)", witness),
                f"Missing counterexample for {mutant}: {witness}")
        print(f"Z3 {mutant}: sat {witness}", flush=True)
    else:
        require(lines == expected, result)
        print("Z3 capture: sat premises, unsat violation", flush=True)


def tlc(jar, fault, property_name):
    config = (HERE / "KlangCapture.cfg").read_text()
    config_names = config.split("INVARIANTS", 1)[1].replace("PROPERTY", "").split()
    require(set(config_names) == set(FAULTS.values()), "Each property needs a separate mutant")
    if fault:
        config = replace_once(config, 'FAULT = "none"', f'FAULT = "{fault}"')
    with tempfile.TemporaryDirectory(prefix="kcode-tlc-") as directory:
        model = Path(directory) / "KlangCapture.tla"
        model.write_bytes((HERE / model.name).read_bytes())
        model.with_suffix(".cfg").write_text(config)
        command = [
            "java", "-Xmx256m", "-XX:ActiveProcessorCount=1", "-XX:+UseParallelGC",
            "-XX:ParallelGCThreads=1", "-cp", str(jar), "tlc2.TLC",
            "-workers", "1", "-lncheck", "final", "-cleanup",
        ]
        if fault and property_name != "Terminates":
            command.append("-continue")
        result = subprocess.run(command + [model.name], cwd=directory, timeout=120,
                                text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    output = result.stdout
    counts = re.findall(r"^([\d,]+) states generated, ([\d,]+) distinct states found, "
                        r"0 states left on queue\.$", output, re.MULTILINE)
    errors = set(re.findall(r"^Error: .+$", output, re.MULTILINE))
    if not fault:
        expected = set()
        passed = result.returncode == 0 and "Model checking completed. No error has been found." in output
    elif property_name == "Terminates":
        expected = {f"Error: Temporal property {property_name} was violated.", "Error: The following behavior constitutes a counter-example:"}
        passed = result.returncode == 13
    else:
        expected = {f"Error: Invariant {property_name} is violated.", "Error: The behavior up to this point is:"}
        passed = result.returncode == 0
    require(len(counts) == 1 and passed and errors == expected,
            f"TLC {fault} failed rc={result.returncode}, errors={errors}, counts={counts}\n{output[-1100:]}")
    generated, distinct = counts[0]
    if not fault:
        require(distinct.replace(",", "") == "4268", "Review the reachable state-space change")
    print(f"TLC {fault or 'normal'}: {generated} generated, {distinct} distinct, "
          f"0 states left on queue, {property_name or 'all properties hold'}", flush=True)


def main():
    data = RUST.read_bytes()
    require(sha256(data).hexdigest() == SOURCE_SHA, "K MCP Rust source changed. Review the model and mutants.")
    source = data.decode()
    smt(source, None)
    for name, before, after in (
        ("extra_byte", ".take(MAX_OUTPUT_BYTES as u64)", ".take(MAX_OUTPUT_BYTES as u64 + 1)"),
        ("both_required", "discarded != 0 ||", "discarded != 0 &&"),
        ("parse_prefix", "if stdout_truncated {", "if false {"),
    ):
        smt(replace_once(source, before, after), name)
    default = Path.home() / ".cache/model-check-design/tla2tools-1.8.0.jar"
    jar = Path(os.environ.get("TLA2TOOLS_JAR", default)).resolve(strict=True)
    require(sha256(jar.read_bytes()).hexdigest() == TLC_SHA, "Expected the TLC 1.8.0 release jar")
    tlc(jar, None, None)
    for fault, name in FAULTS.items():
        tlc(jar, fault, name)


if __name__ == "__main__":
    main()
