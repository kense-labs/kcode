"""Check both feasibility and counterexample absence for each SMT obligation."""
from pathlib import Path
import subprocess

for name in ("ui", "router", "invariants", "async", "projects", "build_system", "orchestration_klang"):
    path = Path(__file__).with_name(name + ".smt2")
    chunks = path.read_text().split("(check-sat)")
    expected = len(chunks) - 1
    if not expected:
        raise SystemExit(f"No properties in {path}")
    program = []
    for chunk in chunks[:-1]:
        # Each query ends with one assertion describing a violation.
        setup, separator, violation = chunk.rpartition("\n(assert ")
        if not separator:
            raise SystemExit(f"Missing violation assertion in {path}")
        program.extend((setup, "\n(check-sat)", separator, violation, "(check-sat)"))
    program.append(chunks[-1])
    result = subprocess.run(["z3", "-in", "-T:30"], input="".join(program),
                            text=True, stdout=subprocess.PIPE, timeout=35)
    lines = result.stdout.splitlines()
    if result.returncode or lines != ["sat", "unsat"] * expected:
        raise SystemExit(f"{name}: expected sat then unsat per property, got {lines}")
    print(f"{name}: {expected} feasible assumptions, {expected} unsat counterexample queries")
