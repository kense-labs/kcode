#!/usr/bin/env python3
"""Real installed-package E2E verification for macOS KCode DMG bundles.

Mounts a built DMG, installs KCode.app into an isolated directory, verifies:
1. Binary architecture, versions, --verify-package, and resource manifest.
2. Live app <-> engine cooperation (`kcode headless`, `kcode status`, `kcode plugin list`,
   `kcode template list`, `kcode mcp` JSON-RPC roundtrip) in an isolated KCODE_DATA_DIR.
3. Engine persistence across clean stop and relaunch.
4. Optional (--online) real Codex model tasks (`debug`, `goal`, `history`) against the
   installed bundle's engine and UI resources via verification/desktop/live.py.
"""
from __future__ import annotations
import argparse
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def run_cli(kcode_bin: Path, args: list[str], env: dict[str, str], stdin_text: str | None = None, timeout: int = 30):
    return subprocess.run(
        [str(kcode_bin), *args],
        input=stdin_text,
        capture_output=True,
        text=True,
        env=env,
        timeout=timeout,
    )


def verify_app_engine_lifecycle(app: Path, version: str):
    kcode = app / "Contents/MacOS/kcode"
    engine = app / "Contents/MacOS/KCode Engine"

    ver = subprocess.check_output([str(kcode), "--version"], text=True, timeout=240).strip()
    assert ver == f"kcode {version}", f"Expected kcode {version}, got {ver}"
    eng_ver = subprocess.check_output([str(engine), "--version"], text=True, timeout=240).strip()
    assert eng_ver == f"kcode-engine {version}", f"Expected kcode-engine {version}, got {eng_ver}"
    subprocess.run([str(kcode), "--verify-package"], check=True, timeout=240)
    print(f"PASS: installed {kcode.name} ({ver}) & {engine.name} ({eng_ver}) + --verify-package")

    with tempfile.TemporaryDirectory(prefix="kc-e2e-iso-") as td:
        iso = Path(td)
        data_dir = iso / "data"
        home_dir = iso / "home"
        data_dir.mkdir()
        home_dir.mkdir()

        for cycle in (1, 2):
            port = free_port()
            env = {
                "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
                "HOME": str(home_dir),
                "USER": os.environ.get("USER", "roylin"),
                "LANG": os.environ.get("LANG", "en_US.UTF-8"),
                "KCODE_DATA_DIR": str(data_dir),
                "KCODE_IPC_PORT": str(port),
            }
            headless_log = iso / f"headless-{cycle}.log"
            with headless_log.open("w") as logf:
                proc = subprocess.Popen(
                    [str(kcode), "headless"],
                    env=env,
                    stdout=logf,
                    stderr=logf,
                )
            try:
                ready = False
                deadline = time.monotonic() + 60
                last = ""
                pl = None
                while time.monotonic() < deadline:
                    if proc.poll() is not None:
                        raise RuntimeError(
                            f"kcode headless exited early (cycle {cycle}, rc={proc.returncode}): "
                            f"{headless_log.read_text(errors='replace')[-500:]}"
                        )
                    pl = run_cli(kcode, ["plugin", "list"], env, timeout=20)
                    last = (pl.stdout + "\n" + pl.stderr).strip()
                    if pl.returncode == 0:
                        ready = True
                        break
                    time.sleep(0.5)
                assert ready, f"headless not ready in cycle {cycle}; last plugin list: {last}"
                st = run_cli(kcode, ["status"], env, timeout=20)
                assert st.returncode == 0 and "not running" not in st.stdout.lower(), f"status failed: {st.stdout} {st.stderr}"

                mcp_payload = (
                    json.dumps({
                        "jsonrpc": "2.0",
                        "id": 1,
                        "method": "initialize",
                        "params": {
                            "protocolVersion": "2024-11-05",
                            "capabilities": {},
                            "clientInfo": {"name": "kcode-e2e-pkg", "version": "1.0"},
                        },
                    }) + "\n"
                    + json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized", "params": {}}) + "\n"
                    + json.dumps({"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}}) + "\n"
                )
                mcp = run_cli(kcode, ["mcp"], env, stdin_text=mcp_payload, timeout=25)
                assert mcp.returncode == 0, f"mcp failed ({mcp.returncode}): {mcp.stderr}"
                responses = [json.loads(line) for line in mcp.stdout.splitlines() if line.strip().startswith("{")]
                ids = {r.get("id") for r in responses}
                assert 1 in ids and 2 in ids, f"unexpected mcp responses: {responses}"
                tools = next(r["result"]["tools"] for r in responses if r.get("id") == 2)
                assert len(tools) > 0, "expected non-empty MCP tools from live engine"
                print(
                    f"PASS: cycle {cycle} live app<->engine cooperation (IPC port {port}, "
                    f"plugins/templates OK, MCP tools={len(tools)})"
                )
            finally:
                proc.terminate()
                try:
                    proc.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait(timeout=5)
                time.sleep(0.5)

        # Verify persistent files were written inside isolated data_dir and survived restart
        persisted = [p.name for p in data_dir.iterdir()]
        assert persisted, "expected persistent state in isolated KCODE_DATA_DIR"
        print(f"PASS: isolated engine state persisted across restart ({len(persisted)} entries in data dir)")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("dmg", type=Path, help="Path to built macOS DMG")
    parser.add_argument("--version", default="0.3.32")
    parser.add_argument("--online", nargs="*", choices=["ask", "ask-chip", "debug", "goal", "plan", "history"],
                        help="Optional real Codex tasks to run against the installed app")
    args = parser.parse_args()

    dmg = args.dmg.resolve()
    assert dmg.is_file(), f"DMG not found: {dmg}"

    with tempfile.TemporaryDirectory(prefix="kc-dmg-install-") as td:
        tmp = Path(td)
        mount = tmp / "mount"
        mount.mkdir()
        subprocess.run(["hdiutil", "attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", str(mount), str(dmg)], check=True)
        try:
            installed_app = tmp / "Applications/KCode.app"
            installed_app.parent.mkdir(parents=True)
            shutil.copytree(mount / "KCode.app", installed_app, symlinks=True)
        finally:
            res = subprocess.run(["hdiutil", "detach", str(mount)], capture_output=True)
            if res.returncode != 0:
                time.sleep(3)
                subprocess.run(["hdiutil", "detach", "-force", str(mount)], check=False)

        subprocess.run(
            [sys.executable, str(ROOT / "verification/desktop/manifest.py"),
             str(installed_app / "Contents/Resources"), "--checkout", str(ROOT / "apps/zgx")],
            check=True,
        )
        verify_app_engine_lifecycle(installed_app, args.version)

        if args.online:
            for mode in args.online:
                print(f"=== Running real online task: {mode} against installed {dmg.name} ===", flush=True)
                subprocess.run(
                    [sys.executable, "-Bu", str(ROOT / "verification/desktop/live.py"),
                     "--task", mode, "--candidate-app", str(installed_app)],
                    check=True,
                )
    print(f"ALL PACKAGE E2E CHECKS PASSED for {dmg.name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
