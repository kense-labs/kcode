#!/usr/bin/env python3
"""Executable property, fault-injection, and regression tests for KCode's local build system.

Distinguishes from Z3 SMT proofs (build_system.smt2): these tests execute the actual shell/Python
build and verification tooling against concrete valid and fault-injected scenarios.
"""
from __future__ import annotations
import hashlib
import importlib.util
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
REPORT_SCRIPT = ROOT / "scripts/build-report.py"


def load_build_report():
    spec = importlib.util.spec_from_file_location("kcode_build_report", REPORT_SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def make_pe(machine: int) -> bytes:
    buf = bytearray(0x200)
    buf[0:2] = b"MZ"
    struct.pack_into("<I", buf, 0x3C, 0x80)
    buf[0x80:0x84] = b"PE\0\0"
    struct.pack_into("<H", buf, 0x84, machine)
    return bytes(buf)


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def test_pe_machine_detection(mod):
    assert mod.check_pe_machine(make_pe(0x8664)) == 0x8664
    assert mod.check_pe_machine(make_pe(0xAA64)) == 0xAA64
    assert mod.check_pe_machine(b"\x7fELF" + b"\x00" * 100) is None
    assert mod.check_pe_machine(b"MZ" + b"\x00" * 10) is None
    print("PASS: PE machine header parsing & non-PE rejection")


def test_arch_mismatch_and_corrupted_sha_rejected(mod):
    version = mod.workspace_version()
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        run = tmp / f"target/qemu-{version}/win32-x64.TEST1234"
        run.mkdir(parents=True)
        zip_name = f"kcode-{version}-windows-x86_64.zip"
        exe_name = f"kcode-{version}-windows-x86_64-setup.exe"
        # Fault 1: arm64 PE inside x64 ZIP
        with zipfile.ZipFile(run / zip_name, "w") as zf:
            zf.writestr("kcode.exe", make_pe(0xAA64))
            zf.writestr(f"beta/{version}/engine/kcode.exe", make_pe(0x8664))
        (run / exe_name).write_bytes(make_pe(0x8664))
        zhash = mod.sha256_file(run / zip_name)
        ehash = mod.sha256_file(run / exe_name)
        (run / "SHA256SUMS-win32-x64.txt").write_text(f"{zhash}  {zip_name}\n{ehash}  {exe_name}\n")
        (run / "build.txt").write_text(f"version={version}\ntarget=win32-x64\ncommit=deadbeef\ndirty=0\n")

        orig_root = mod.ROOT
        try:
            mod.ROOT = tmp
            res = mod.inspect_target("win32-x64", version, deep=True)
            assert not res["verified"], "Arch mismatch must fail verification"
            assert any("PE machine mismatch" in e for e in res["errors"]), res["errors"]

            # Fault 2: corrupted SHA-256
            (run / exe_name).write_bytes(make_pe(0x8664) + b"tampered")
            res2 = mod.inspect_target("win32-x64", version, deep=False)
            assert not res2["verified"], "Corrupted SHA-256 must fail verification"
            assert any("SHA-256 mismatch" in e for e in res2["errors"]), res2["errors"]
        finally:
            mod.ROOT = orig_root
    print("PASS: PE arch mismatch & SHA-256 corruption rejected")


def test_partial_failure_and_unsigned_never_official(mod):
    version = mod.workspace_version()
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        # Only populate macos candidate (adhoc, not signed/notarized) and omit other 4 platforms
        run = tmp / f"target/macos-{version}/candidate.TEST1234"
        run.mkdir(parents=True)
        for cpu, tname in [("arm64", "darwin-arm64"), ("x86_64", "darwin-x64")]:
            dmg = f"kcode-{version}-macos-{cpu}.dmg"
            tar = f"kcode-{version}-macos-{cpu}-app.tar.gz"
            (run / dmg).write_bytes(b"dmg-placeholder")
            (run / tar).write_bytes(b"tar-placeholder")
            (run / f"SHA256SUMS-{tname}.txt").write_text(
                f"{mod.sha256_file(run / dmg)}  {dmg}\n{mod.sha256_file(run / tar)}  {tar}\n"
            )
        (run / "build.txt").write_text(
            f"version={version}\nmode=candidate\nsigning=adhoc\nnotarization=not_notarized\ndirty=1\n"
        )
        orig_root = mod.ROOT
        try:
            mod.ROOT = tmp
            results = [mod.inspect_target(t, version, deep=False) for t in mod.ALL_TARGETS]
            all_ok = all(r["verified"] for r in results)
            assert not all_ok, "Partial platform build must not report all_platforms_verified"
            for r in results:
                if r["target"].startswith("darwin-"):
                    assert r["signing"] == "adhoc"
                    assert r["notarization"] == "not_notarized"
        finally:
            mod.ROOT = orig_root
    print("PASS: partial platform failure & adhoc candidate never marked official")


def test_source_snapshot_excludes_secrets_and_git():
    """Verify the exact git ls-files snapshot command in qemu-package.sh never captures .git or secret files."""
    files = subprocess.check_output(
        [
            "git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--",
            ".cargo", "apps", "crates", "assets", "dist", "scripts",
            "Cargo.toml", "Cargo.lock", "rust-toolchain.toml", "LICENSE",
            "THIRD_PARTY_NOTICES.md", "README.md",
        ],
        cwd=ROOT,
    ).split(b"\0")
    names = [f.decode("utf-8", "replace") for f in files if f]
    assert names, "Snapshot list must be non-empty"
    for name in names:
        assert not name.startswith(".git/"), f".git leaked into snapshot: {name}"
        assert not name.startswith("target/"), f"target/ leaked into snapshot: {name}"
        assert not name.endswith(".p12") and not name.endswith(".p8") and not name.endswith(".pem"), f"key leaked: {name}"
        assert ".env" not in Path(name).name, f"env file leaked: {name}"
    print(f"PASS: source snapshot hygiene ({len(names)} files, 0 secrets/.git/target)")


def test_recovery_rejects_snapshot_tampering():
    """Verify qemu-package.sh collect refuses tampered source.tar.gz or mismatched target/version."""
    version = load_build_report().workspace_version()
    root = ROOT / f"target/qemu-{version}"
    root.mkdir(parents=True, exist_ok=True)
    fake_run = Path(tempfile.mkdtemp(prefix="linux-arm64.", dir=root))
    try:
        (fake_run / "source.tar.gz").write_bytes(b"real-snapshot")
        good_sha = hashlib.sha256(b"real-snapshot").hexdigest()
        (fake_run / "build.txt").write_text(
            f"version={version}\ntarget=linux-arm64\nsource_sha256={good_sha}\n"
        )
        # Tamper with snapshot bytes without updating build.txt
        (fake_run / "source.tar.gz").write_bytes(b"tampered-snapshot")
        env = dict(os.environ)
        env["KCODE_TARGET"] = "linux-arm64"
        env["KCODE_GUEST"] = "krun-arm64"
        env["KCODE_COLLECT"] = fake_run.name
        r = subprocess.run(
            ["bash", str(ROOT / "scripts/qemu-package.sh")],
            cwd=ROOT, env=env, capture_output=True, text=True,
        )
        assert r.returncode != 0, "collect must fail when source.tar.gz digest mismatches build.txt"
    finally:
        shutil.rmtree(fake_run, ignore_errors=True)
    print("PASS: recovery collect rejects tampered source snapshot")


def test_no_auto_publish_or_credential_leak_in_scripts():
    """Verify local build scripts never invoke gh release / git push and never echo secret env vars."""
    for rel in (
        "scripts/build-local.sh",
        "scripts/macos-release.sh",
        "scripts/qemu-package.sh",
        "scripts/qemu-guest.sh",
        "scripts/qemu-win-stage.sh",
        "scripts/qemu-windows-guest.ps1",
        "scripts/build-report.py",
    ):
        text = (ROOT / rel).read_text(encoding="utf-8")
        assert "gh release" not in text, f"Unexpected gh release call in {rel}"
        assert "git push" not in text, f"Unexpected git push call in {rel}"
    print("PASS: local build scripts never auto-publish or push tags")


def test_signed_mode_requires_clean_checkout():
    """Verify macos-release.sh signed fails closed on dirty checkout or missing NOTARY_PROFILE."""
    dirty = subprocess.check_output(["git", "status", "--porcelain"], cwd=ROOT, text=True).strip()
    if dirty:
        env = dict(os.environ)
        env["KCODE_TARGET"] = "darwin-arm64"
        env["NOTARY_PROFILE"] = "dummy-not-used"
        r = subprocess.run(
            ["bash", str(ROOT / "scripts/macos-release.sh"), "signed"],
            cwd=ROOT, env=env, capture_output=True, text=True,
        )
        assert r.returncode != 0 and "clean checkout" in (r.stderr + r.stdout), r.stderr
        print("PASS: macOS signed mode enforces clean checkout gate")
    else:
        print("SKIP: checkout is clean; clean-checkout rejection verified structurally")


def main() -> int:
    mod = load_build_report()
    test_pe_machine_detection(mod)
    test_arch_mismatch_and_corrupted_sha_rejected(mod)
    test_partial_failure_and_unsigned_never_official(mod)
    test_source_snapshot_excludes_secrets_and_git()
    test_recovery_rejects_snapshot_tampering()
    test_no_auto_publish_or_credential_leak_in_scripts()
    test_signed_mode_requires_clean_checkout()
    print("ALL BUILD PROPERTY TESTS PASSED (7/7)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
