#!/usr/bin/env python3
"""Preflight doctor, status dashboard, verification, and unified dist report for KCode local builds."""
from __future__ import annotations
import argparse
import hashlib
import json
import os
import platform
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ALL_TARGETS = (
    "darwin-arm64",
    "darwin-x64",
    "linux-arm64",
    "linux-x64",
    "win32-arm64",
    "win32-x64",
)
SSH_OPTS = [
    "-o", "BatchMode=yes",
    "-o", "StrictHostKeyChecking=yes",
    "-o", "ConnectTimeout=15",
    "-o", "ProxyCommand=none",
    "-o", "ProxyJump=none",
    "-o", "ClearAllForwardings=yes",
]


def workspace_version() -> str:
    text = (ROOT / "Cargo.toml").read_text(encoding="utf-8")
    m = re.search(r'^version\s*=\s*"([0-9]+\.[0-9]+\.[0-9]+)"', text, re.M)
    if not m:
        raise SystemExit("Cannot determine workspace version from Cargo.toml")
    return m.group(1)


def git_info() -> dict:
    commit = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    branch = subprocess.check_output(["git", "rev-parse", "--abbrev-ref", "HEAD"], cwd=ROOT, text=True).strip()
    porcelain = subprocess.check_output(["git", "status", "--porcelain"], cwd=ROOT, text=True)
    lines = [ln for ln in porcelain.splitlines() if ln.strip()]
    return {
        "commit": commit,
        "branch": branch,
        "dirty": bool(lines),
        "changed_files": len(lines),
    }


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def parse_kv(path: Path) -> dict:
    data = {}
    if not path.is_file():
        return data
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            data[k.strip()] = v.strip()
    return data


def expected_files(target: str, version: str, win_stage: bool = False) -> list[str]:
    if target == "darwin-arm64":
        return [f"kcode-{version}-macos-arm64.dmg", f"kcode-{version}-macos-arm64-app.tar.gz"]
    if target == "darwin-x64":
        return [f"kcode-{version}-macos-x86_64.dmg", f"kcode-{version}-macos-x86_64-app.tar.gz"]
    if target == "linux-arm64":
        return [f"kcode-{version}-linux-aarch64.tar.gz"]
    if target == "linux-x64":
        return [f"kcode-{version}-linux-x86_64.tar.gz"]
    if target == "win32-arm64":
        return [f"kcode-{version}-windows-aarch64.zip"] if win_stage else [
            f"kcode-{version}-windows-aarch64.zip",
            f"kcode-{version}-windows-aarch64-setup.exe",
        ]
    if target == "win32-x64":
        return [f"kcode-{version}-windows-x86_64.zip"] if win_stage else [
            f"kcode-{version}-windows-x86_64.zip",
            f"kcode-{version}-windows-x86_64-setup.exe",
        ]
    raise ValueError(f"Unsupported target: {target}")


def expected_arch(target: str) -> str:
    return {
        "darwin-arm64": "arm64",
        "darwin-x64": "x86_64",
        "linux-arm64": "aarch64",
        "linux-x64": "x86_64",
        "win32-arm64": "aarch64",
        "win32-x64": "x86_64",
    }[target]


def find_latest_run(target: str, version: str) -> Path | None:
    if target.startswith("darwin-"):
        root = ROOT / f"target/macos-{version}"
        if not root.is_dir():
            return None
        sums_name = f"SHA256SUMS-{target}.txt"
        signed = root / "signed"
        if signed.is_dir() and (signed / sums_name).is_file():
            return signed.resolve()
        candidates = [
            p for p in root.iterdir()
            if p.is_dir() and not p.is_symlink() and (p / sums_name).is_file()
        ]
        if not candidates:
            return None
        return max(candidates, key=lambda p: (p / sums_name).stat().st_mtime)
    root = ROOT / f"target/qemu-{version}"
    if not root.is_dir():
        return None
    sums_name = f"SHA256SUMS-{target}.txt"
    candidates = [
        p for p in root.iterdir()
        if p.is_dir() and p.name.startswith(f"{target}.") and (p / sums_name).is_file()
    ]
    if not candidates:
        return None
    # Prefer full verified builds (with installer for windows) over stage-only runs
    def rank(p: Path):
        has_full = all((p / f).is_file() for f in expected_files(target, version, win_stage=False))
        return (1 if has_full else 0, (p / sums_name).stat().st_mtime)
    return max(candidates, key=rank)


def check_pe_machine(data: bytes) -> int | None:
    if len(data) < 0x40 or data[:2] != b"MZ":
        return None
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    if pe + 6 > len(data) or data[pe:pe + 4] != b"PE\0\0":
        return None
    return struct.unpack_from("<H", data, pe + 4)[0]


def inspect_target(target: str, version: str, deep: bool = False) -> dict:
    run = find_latest_run(target, version)
    entry = {
        "target": target,
        "arch": expected_arch(target),
        "version": version,
        "present": False,
        "verified": False,
        "complete": False,
        "run_dir": str(run) if run else None,
        "signing": "none",
        "notarization": "n/a",
        "artifacts": {},
        "errors": [],
    }
    if not run:
        entry["errors"].append("no verified run directory found")
        return entry

    entry["present"] = True
    meta = parse_kv(run / "build.txt")
    entry["commit"] = meta.get("commit") or ((run / "commit").read_text().strip() if (run / "commit").is_file() else None)
    entry["dirty"] = meta.get("dirty") == "1" if "dirty" in meta else None
    entry["duration_seconds"] = int(meta["duration_seconds"]) if meta.get("duration_seconds", "").isdigit() else None
    entry["started_at"] = meta.get("started_at")
    entry["finished_at"] = meta.get("finished_at")
    if target.startswith("darwin-"):
        is_signed = run.name.startswith("signed.")
        entry["signing"] = meta.get("signing", "developer_id" if is_signed else "adhoc")
        entry["notarization"] = meta.get("notarization", "notarized_stapled" if is_signed else "not_notarized")
    else:
        entry["signing"] = "unsigned"
        entry["notarization"] = "n/a"

    sums_path = run / f"SHA256SUMS-{target}.txt"
    sums_lines = [ln.strip() for ln in sums_path.read_text(encoding="utf-8").splitlines() if ln.strip()]
    recorded = {}
    for ln in sums_lines:
        parts = ln.split(None, 1)
        if len(parts) == 2:
            recorded[parts[1].strip()] = parts[0].strip().lower()

    win_stage = target.startswith("win32-") and meta.get("win_stage") == "1"
    full_files = expected_files(target, version, win_stage=False)
    want_files = expected_files(target, version, win_stage=win_stage)
    entry["complete"] = all((run / f).is_file() for f in full_files)
    if win_stage and not entry["complete"]:
        entry["errors"].append("portable ZIP staged only; native Windows installer (-setup.exe) pending")

    if set(recorded.keys()) != set(want_files):
        entry["errors"].append(f"SHA256SUMS mismatch: expected {want_files}, got {sorted(recorded.keys())}")

    for fname in want_files:
        fpath = run / fname
        if not fpath.is_file() or fpath.stat().st_size == 0:
            entry["errors"].append(f"missing or empty artifact: {fname}")
            continue
        actual = sha256_file(fpath)
        if recorded.get(fname) != actual:
            entry["errors"].append(f"SHA-256 mismatch for {fname}")
        entry["artifacts"][fname] = {
            "path": str(fpath),
            "size_bytes": fpath.stat().st_size,
            "sha256": actual,
        }

    if deep and not entry["errors"]:
        if target.startswith("win32-"):
            zip_file = run / f"kcode-{version}-windows-{expected_arch(target)}.zip"
            want_machine = 0xAA64 if target == "win32-arm64" else 0x8664
            with zipfile.ZipFile(zip_file) as zf:
                for bin_rel in ("kcode.exe", f"beta/{version}/engine/kcode.exe"):
                    try:
                        hdr = zf.read(bin_rel)[:0x400]
                    except KeyError:
                        entry["errors"].append(f"ZIP missing {bin_rel}")
                        continue
                    mach = check_pe_machine(hdr)
                    if mach != want_machine:
                        entry["errors"].append(f"{bin_rel} PE machine mismatch: {mach}")
                with tempfile.TemporaryDirectory() as td:
                    zf.extractall(td)
                    res = subprocess.run(
                        [sys.executable, str(ROOT / "verification/desktop/manifest.py"),
                         str(Path(td) / "beta" / version), "--checkout", str(ROOT / "apps/zgx")],
                        capture_output=True, text=True
                    )
                    if res.returncode != 0:
                        entry["errors"].append(f"manifest.py failed: {res.stderr.strip() or res.stdout.strip()}")
                    else:
                        entry["resource_check"] = res.stdout.strip()
        elif target.startswith("linux-"):
            tar_file = run / f"kcode-{version}-linux-{expected_arch(target)}.tar.gz"
            with tempfile.TemporaryDirectory() as td:
                subprocess.run(["tar", "-xzf", str(tar_file), "-C", td], check=True)
                extracted = Path(td) / f"kcode-{version}-linux-{expected_arch(target)}"
                res = subprocess.run(
                    [sys.executable, str(ROOT / "verification/desktop/manifest.py"),
                     str(extracted), "--checkout", str(ROOT / "apps/zgx")],
                    capture_output=True, text=True
                )
                if res.returncode != 0:
                    entry["errors"].append(f"manifest.py failed: {res.stderr.strip() or res.stdout.strip()}")
                else:
                    entry["resource_check"] = res.stdout.strip()
        elif target.startswith("darwin-"):
            tar_file = run / f"kcode-{version}-macos-{expected_arch(target)}-app.tar.gz"
            with tempfile.TemporaryDirectory() as td:
                subprocess.run(["tar", "-xzf", str(tar_file), "-C", td], check=True)
                app = Path(td) / "KCode.app"
                res = subprocess.run(
                    [sys.executable, str(ROOT / "verification/desktop/manifest.py"),
                     str(app / "Contents/Resources"), "--checkout", str(ROOT / "apps/zgx")],
                    capture_output=True, text=True
                )
                if res.returncode != 0:
                    entry["errors"].append(f"manifest.py failed: {res.stderr.strip() or res.stdout.strip()}")
                else:
                    entry["resource_check"] = res.stdout.strip()

    entry["verified"] = len(entry["errors"]) == 0 and entry["complete"]
    return entry


def check_cmd(cmd: list[str], timeout: int = 10) -> tuple[bool, str]:
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        out = (r.stdout.strip() or r.stderr.strip()).splitlines()
        return r.returncode == 0, (out[0] if out else "")
    except Exception as exc:
        return False, str(exc)


def cmd_doctor(args) -> int:
    env_path = f"{Path.home()}/.cargo/bin:/opt/homebrew/opt/rustup/bin:/opt/homebrew/bin:{os.environ.get('PATH', '')}"
    os.environ["PATH"] = env_path
    version = workspace_version()
    git = git_info()
    checks = []

    def add(name: str, ok: bool, detail: str, required: bool = True):
        checks.append({"name": name, "ok": ok, "detail": detail, "required": required})
        tag = "OK" if ok else ("FAIL" if required else "WARN")
        print(f"[{tag:4}] {name:28} {detail}")

    add("workspace_version", True, f"v{version} ({git['branch']} @ {git['commit'][:12]}, dirty={git['dirty']})")
    add("host_os", platform.system() == "Darwin" and platform.machine() == "arm64", f"{platform.system()} {platform.machine()}")

    for tool, cmd in [
        ("kact", ["kact", "--version"]),
        ("rustc", ["rustc", "--version"]),
        ("cargo", ["cargo", "--version"]),
        ("zig", ["zig", "version"]),
        ("python3", ["python3", "--version"]),
        ("dmgbuild", ["python3", "-c", "import dmgbuild; print(dmgbuild.__file__)"]),
        ("rosetta_x86_64", ["arch", "-x86_64", "/usr/bin/true"]),
        ("z3", ["z3", "--version"]),
    ]:
        ok, out = check_cmd(cmd)
        add(tool, ok, out or "ready", required=(tool != "z3"))

    ok, targets = check_cmd(["rustup", "target", "list", "--installed"])
    all_t = subprocess.run(["rustup", "target", "list", "--installed"], capture_output=True, text=True).stdout.split() if ok else []
    add("rust_target_x86_64_darwin", "x86_64-apple-darwin" in all_t, ", ".join(all_t))

    ok, ids = check_cmd(["security", "find-identity", "-v", "-p", "codesigning"])
    dev_id_out = subprocess.run(["security", "find-identity", "-v", "-p", "codesigning"], capture_output=True, text=True).stdout
    has_dev_id = "Developer ID Application:" in dev_id_out
    add("macos_developer_id", has_dev_id, "Developer ID Application identity present" if has_dev_id else "missing", required=False)
    add("macos_notary_profile_env", bool(os.environ.get("NOTARY_PROFILE")),
        "NOTARY_PROFILE set (value redacted)" if os.environ.get("NOTARY_PROFILE") else "NOTARY_PROFILE not set (candidate builds only)", required=False)

    # Check local QEMU SSH aliases
    guests = [
        ("krun-arm64", "Linux ARM64 + cross-build (x64 Linux + cargo-xwin)", "uname -sm && command -v cargo-xwin llvm-rc 7z >/dev/null && echo tools=ok"),
        ("krun-amd64", "Linux x86_64 native stage/verify", "uname -sm"),
        ("win-x64", "Windows 11 x64 native installer/test", "cmd /c echo %PROCESSOR_ARCHITECTURE%"),
        ("win-arm64", "Windows 11 ARM64 native installer/test", "cmd /c echo %PROCESSOR_ARCHITECTURE%"),
    ]
    for alias, desc, probe in guests:
        g_ok, g_host = check_cmd(["ssh", "-G", alias])
        host_line = ""
        if g_ok:
            for ln in subprocess.run(["ssh", "-G", alias], capture_output=True, text=True).stdout.splitlines():
                if ln.startswith("hostname "):
                    host_line = ln.split()[1]
                    break
        if host_line != "127.0.0.1":
            add(f"guest:{alias}", False, f"SSH alias not mapped to 127.0.0.1 ({desc})", required=False)
            continue
        ok, out = check_cmd(["ssh", "-n", *SSH_OPTS, alias, probe], timeout=12)
        add(f"guest:{alias}", ok, f"{out} ({desc})" if ok else f"offline/unreachable ({desc})", required=False)

    if args.json:
        print(json.dumps({"version": version, "git": git, "checks": checks}, indent=2))
    failed_req = [c for c in checks if c["required"] and not c["ok"]]
    return 1 if failed_req else 0


def cmd_status(args) -> int:
    version = workspace_version()
    git = git_info()
    results = [inspect_target(t, version, deep=False) for t in ALL_TARGETS]
    print(f"KCode v{version} | commit {git['commit'][:12]} | dirty={git['dirty']}")
    print(f"{'TARGET':14} {'ARCH':8} {'STATE':12} {'SIGNING':14} {'NOTARY':16} {'DURATION':8} RUN")
    for r in results:
        state = "VERIFIED" if r["verified"] else ("STAGED" if r["present"] and not r["complete"] else ("INVALID" if r["present"] else "MISSING"))
        dur = f"{r.get('duration_seconds')}s" if r.get("duration_seconds") is not None else "-"
        run_name = Path(r["run_dir"]).name if r["run_dir"] else "-"
        print(f"{r['target']:14} {r['arch']:8} {state:12} {r['signing']:14} {r['notarization']:16} {dur:8} {run_name}")
        for err in r["errors"]:
            print(f"  ! {err}")
    if args.json:
        print(json.dumps({"version": version, "git": git, "platforms": results}, indent=2))
    return 0


def cmd_verify(args) -> int:
    version = workspace_version()
    git = git_info()
    targets = args.targets if args.targets else list(ALL_TARGETS)
    results = [inspect_target(t, version, deep=True) for t in targets]
    all_ok = all(r["verified"] for r in results)

    dist_dir = ROOT / f"target/dist-{version}"
    dist_dir.mkdir(parents=True, exist_ok=True)
    sums_lines = []
    for r in results:
        for fname, info in sorted(r["artifacts"].items()):
            sums_lines.append(f"{info['sha256']}  {fname}")
            dst = dist_dir / fname
            if not dst.exists() or sha256_file(dst) != info["sha256"]:
                shutil.copy2(info["path"], dst)
    (dist_dir / "SHA256SUMS.txt").write_text("\n".join(sums_lines) + ("\n" if sums_lines else ""), encoding="utf-8")

    report = {
        "schema": "kcode-local-build-report-v1",
        "generated_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "version": version,
        "git": git,
        "all_platforms_verified": all_ok,
        "ready_for_official_release": (
            all_ok
            and not git["dirty"]
            and all(
                r["signing"] == "developer_id" and r["notarization"] == "notarized_stapled"
                for r in results if r["target"].startswith("darwin-")
            )
        ),
        "platforms": results,
    }
    report_path = dist_dir / "build-report.json"
    report_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    for r in results:
        status = "PASS" if r["verified"] else "FAIL"
        rc = f" ({r['resource_check']})" if r.get("resource_check") else ""
        print(f"[{status}] {r['target']:14} {r['signing']:12} {len(r['artifacts'])} files{rc}")
        for err in r["errors"]:
            print(f"       error: {err}")
    print(f"Report: {report_path}")
    print(f"Manifest: {dist_dir / 'SHA256SUMS.txt'}")
    if not all_ok and not args.allow_partial:
        return 1
    return 0


def main() -> int:
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="cmd", required=True)
    p_doc = sub.add_parser("doctor")
    p_doc.add_argument("--json", action="store_true")
    p_st = sub.add_parser("status")
    p_st.add_argument("--json", action="store_true")
    p_ver = sub.add_parser("verify")
    p_ver.add_argument("targets", nargs="*")
    p_ver.add_argument("--allow-partial", action="store_true")
    args = parser.parse_args()
    if args.cmd == "doctor":
        return cmd_doctor(args)
    if args.cmd == "status":
        return cmd_status(args)
    if args.cmd == "verify":
        return cmd_verify(args)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
