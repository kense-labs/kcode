"""Count added/modified lines with an LLVM execution count in the selected Rust files."""
import json
from pathlib import Path
import re
import subprocess
import sys

directory = Path(sys.argv[1])
llvm = Path(sys.argv[2])
baseline = sys.argv[3]
profile = sys.argv[4]
print("Profile", profile)
binaries = dict(row.split(maxsplit=1) for row in (directory / "bin").read_text().splitlines())
data = json.loads((directory / "coverage.json").read_text())["data"][0]
hits = count = 0
for entry in data["files"]:
    path = Path(entry["filename"]).resolve().relative_to(Path.cwd())
    diff = subprocess.check_output(["git", "diff", "--unified=0", baseline, "--", path], text=True)
    changed = set()
    for start, length in re.findall(r"^@@ .*? \+(\d+)(?:,(\d+))? @@", diff, re.M):
        changed.update(range(int(start), int(start) + int(length or 1)))
    output = subprocess.check_output([
        llvm / "llvm-cov", "show", binaries["codex"], "-object", binaries["kcode_harness"],
        "-instr-profile=" + str(directory / profile), "-use-color=0", path
    ], text=True)
    lines = {int(n): float(v) > 0 for n,v in re.findall(
        r"^ *(\d+)\| *([0-9.]+)[kMGT]? *\|", output, re.M) if int(n) in changed}
    missed = sorted(n for n in lines if not lines[n])
    print(path, f"{sum(lines.values())}/{len(lines)}", "missed", missed)
    hits += sum(lines.values())
    count += len(lines)
if not count:
    sys.exit("No measurable changed lines. Set BASE to the pre-feature commit.")
print(f"LLVM changed lines against {baseline}: {hits}/{count} ({hits/count:.2%})")
if profile == "merged" and hits != count:
    sys.exit(1)
