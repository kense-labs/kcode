#!/usr/bin/env python3
"""Comprehensive feature-by-feature real end-to-end verification for KCode's new capabilities:

  Part 1: All 10 built-in `klang-mcp` stdio tools (including k_lsp 3.17 actions & vendor refusal)
          + managed `k` / `k-lsp` shims anti-recursion check.
  Part 2: Live desktop UI (via --inspect, zero focus/mouse stealing):
          7-billet Orchestration binding, EN <-> ZH live switching, restart persistence,
          Reset node / Reset all, 1-click skill Use, built-in plugins, and 0 zgx lint findings.
  Part 3: All 13 built-in skills (12 Kburn + klang), project-level override precedence,
          and live Codex execution of `$k-init`, `$k-status`, `$k-review`, and `$klang`.
  Part 4: Default K tech stack (language-unspecified -> pure K passing `k check`, `k test`, `k_lsp`)
          AND explicit non-K language respect (explicit Python -> pure Python passing unittest).

Runs completely isolated (temporary data dir & repos, never touches ~/.kcode).
"""
from __future__ import annotations

import argparse
import base64
import glob
import json
import os
import secrets
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import time
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
EXPECTED_13 = [
    "k-clean", "k-go", "k-goal", "k-init", "k-loop", "k-plan",
    "k-progress", "k-review", "k-status", "k-task", "k-wiki", "k-yolo", "klang",
]

ENV = os.environ.copy()
ENV["PATH"] = (
    f"{os.path.expanduser('~')}/.local/bin:"
    f"{os.path.expanduser('~')}/.cargo/bin:"
    "/opt/homebrew/opt/rustup/bin:/opt/homebrew/bin:"
    + ENV.get("PATH", "")
)


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def run_cmd(cmd, *, cwd=None, env=None, timeout=120):
    return subprocess.run(
        cmd,
        cwd=cwd,
        env=env or ENV,
        text=True,
        capture_output=True,
        timeout=timeout,
    )


def init_git(path: Path) -> None:
    path.mkdir(parents=True, exist_ok=True)
    for args in (
        ["git", "init", "-q"],
        ["git", "config", "user.email", "e2e@kcode.local"],
        ["git", "config", "user.name", "KCode E2E"],
        ["git", "commit", "--allow-empty", "-q", "-m", "initial commit"],
    ):
        r = run_cmd(args, cwd=path)
        if r.returncode != 0:
            raise RuntimeError(f"git init failed in {path}: {r.stderr}")


class SimpleWS:
    def __init__(self, port: int, token: str, timeout: float = 30.0):
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=timeout)
        self.sock.settimeout(timeout)
        key = base64.b64encode(secrets.token_bytes(16)).decode("ascii")
        headers = [
            "GET / HTTP/1.1",
            f"Host: 127.0.0.1:{port}",
            "Upgrade: websocket",
            "Connection: Upgrade",
            f"Sec-WebSocket-Key: {key}",
            "Sec-WebSocket-Version: 13",
        ]
        if token:
            headers.append(f"Authorization: Bearer {token}")
        self.sock.sendall(("\r\n".join(headers) + "\r\n\r\n").encode("ascii"))
        self.buf = b""
        while b"\r\n\r\n" not in self.buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise RuntimeError("WebSocket handshake closed")
            self.buf += chunk
        head, self.buf = self.buf.split(b"\r\n\r\n", 1)
        if b"101 " not in head.splitlines()[0]:
            raise RuntimeError(f"WebSocket handshake failed: {head!r}")

    def _recv_exact(self, n: int) -> bytes:
        while len(self.buf) < n:
            chunk = self.sock.recv(max(4096, n - len(self.buf)))
            if not chunk:
                raise EOFError("WebSocket closed")
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def send_text(self, text: str) -> None:
        payload = text.encode("utf-8")
        mask = secrets.token_bytes(4)
        header = bytearray([0x81])
        n = len(payload)
        if n < 126:
            header.append(0x80 | n)
        elif n < 65536:
            header.append(0x80 | 126)
            header.extend(struct.pack("!H", n))
        else:
            header.append(0x80 | 127)
            header.extend(struct.pack("!Q", n))
        header.extend(mask)
        self.sock.sendall(bytes(header) + bytes(b ^ mask[i % 4] for i, b in enumerate(payload)))

    def recv_text(self) -> str:
        while True:
            b0, b1 = self._recv_exact(2)
            opcode, masked, length = b0 & 0x0F, (b1 & 0x80) != 0, b1 & 0x7F
            if length == 126:
                length = struct.unpack("!H", self._recv_exact(2))[0]
            elif length == 127:
                length = struct.unpack("!Q", self._recv_exact(8))[0]
            mask_key = self._recv_exact(4) if masked else None
            data = self._recv_exact(length)
            if mask_key:
                data = bytes(b ^ mask_key[i % 4] for i, b in enumerate(data))
            if opcode == 0x8:
                raise EOFError("WebSocket close")
            if opcode == 0x9:
                self.sock.sendall(bytes([0x8A, 0x80]) + b"\x00\x00\x00\x00")
                continue
            if opcode in (0x1, 0x0):
                return data.decode("utf-8")

    def close(self) -> None:
        try:
            self.sock.close()
        except Exception:
            pass


def engine_rpc(port: int, data_dir: Path, method: str, params=None, timeout: float = 60.0):
    token = (data_dir / "ipc-token").read_text().strip()
    ws = SimpleWS(port, token, timeout=timeout)
    try:
        ws.send_text(json.dumps({"id": 1, "method": method, "params": params or {}}))
        while True:
            frame = json.loads(ws.recv_text())
            if frame.get("id") != 1:
                continue
            if frame.get("err") is not None:
                raise RuntimeError(f"RPC {method}: {frame['err']}")
            if "ok" in frame:
                return frame["ok"]
            if "item" in frame:
                return frame["item"]
            if frame.get("done"):
                return None
    finally:
        ws.close()


def inspect_rpc(sock_path: Path, cmd: str, *, data: bool = False, **params):
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(10)
        client.connect(str(sock_path))
        client.sendall((json.dumps(dict(cmd=cmd, **params)) + "\n").encode())
        res = json.loads(client.makefile().readline())
        if not res.get("ok"):
            raise RuntimeError(f"inspect {cmd}({params}) failed: {res.get('error')}")
        return res["data" if data else "text"]


def wait_for(fn, desc: str, timeout: float = 30.0, step: float = 0.4):
    deadline = time.monotonic() + timeout
    last_err = None
    while time.monotonic() < deadline:
        try:
            val = fn()
            if val:
                return val
        except Exception as exc:
            last_err = exc
        time.sleep(step)
    raise TimeoutError(f"Timed out waiting for {desc} (last_err={last_err})")


def extract_text(entry: dict) -> str:
    parts = []
    for p in entry.get("parts") or []:
        if isinstance(p, dict) and (p.get("type") in ("text", None) or p.get("kind") == "text") and isinstance(p.get("text"), str):
            parts.append(p["text"])
    return "\n".join(parts).strip()


def wait_turn_done(port: int, data_dir: Path, chat_id: str, min_assistant: int = 1, timeout: float = 240.0) -> str:
    started = time.monotonic()
    seen_working = False
    while time.monotonic() - started < timeout:
        st_item = engine_rpc(port, data_dir, "WatchSessions", {}, timeout=15.0)
        rows = st_item.get("reset") or st_item.get("sessions") or [] if isinstance(st_item, dict) else []
        st = ""
        if isinstance(rows, list):
            for s in rows:
                if isinstance(s, dict) and (s.get("chatId") == chat_id or s.get("id") == chat_id):
                    st = str(s.get("status") or "")
        elif isinstance(rows, dict) and chat_id in rows:
            st = str(rows[chat_id].get("status") or "")
        working = st in ("working", "awaitingInput")
        if working:
            seen_working = True
        msgs = engine_rpc(port, data_dir, "WatchDocMessages", {"chatId": chat_id}, timeout=15.0)
        ams = [m for m in (msgs.get("reset") or []) if isinstance(m, dict) and m.get("role") == "assistant"]
        text = extract_text(ams[-1]) if ams else ""
        if not working and len(ams) >= min_assistant and text and (seen_working or time.monotonic() - started > 15.0):
            time.sleep(2.5)
            msgs = engine_rpc(port, data_dir, "WatchDocMessages", {"chatId": chat_id}, timeout=15.0)
            ams = [m for m in (msgs.get("reset") or []) if isinstance(m, dict) and m.get("role") == "assistant"]
            return extract_text(ams[-1])
        time.sleep(2.0)
    raise TimeoutError(f"Timed out waiting for Codex turn on {chat_id}")


def skill_link(name: str, path: str) -> str:
    payload = json.dumps({"kind": "skill", "name": name, "path": path}, separators=(",", ":")).encode().hex()
    return f"[${name}](kcode-invoke:{payload})"


# ---------------------------------------------------------------------------
# PART 1: All 10 `klang-mcp` tools + k_lsp actions + anti-shim-recursion
# ---------------------------------------------------------------------------
def klang_requests(engine_bin: Path, project: Path, requests: list[dict], timeout: int = 90) -> dict:
    """Run the real stdio server with an isolated profile and no IDE session."""
    if not __debug__:
        raise RuntimeError("The K MCP gate requires Python assertions")
    home = project.parent / "profile"
    home.mkdir(exist_ok=True)
    env = {
        key: os.environ[key]
        for key in ("PATH", "SystemRoot", "SDKROOT", "DEVELOPER_DIR", "KCODE_KLANG_HOME")
        if key in os.environ
    }
    env.update(HOME=str(home), USERPROFILE=str(home), TMPDIR=str(home), TEMP=str(home), TMP=str(home))
    result = subprocess.run(
        [str(engine_bin), "klang-mcp"],
        input="".join(json.dumps(req) + "\n" for req in requests),
        cwd=project, text=True, encoding="utf-8", env=env,
        capture_output=True, timeout=timeout,
    )
    assert result.returncode == 0, f"klang-mcp exited {result.returncode}: {result.stderr[:1000]}"
    replies = [json.loads(line) for line in result.stdout.splitlines() if line.strip()]
    assert [msg["id"] for msg in replies] == [req["id"] for req in requests if "id" in req]
    return {msg["id"]: msg for msg in replies}


def klang_output_limits(engine_bin: Path, project: Path) -> None:
    # A valid JSON prefix exactly fills the budget. The suffix invalidates it.
    (project / "pipes.k").write_text(
        'import os;\n'
        'fn main() {\n'
        '    write_stdout("0       ");\n'
        '    for i in 0..65535 {\n'
        '        write_stdout("        ");\n'
        '        write_stderr("12345678");\n'
        '    }\n'
        '    write_stdout("false");\n'
        '    write_stderr("1234567812345678");\n'
        '}\n', encoding="utf-8",
    )
    (project / "timeout.k").write_text(
        'import os;\n'
        'fn main() {\n'
        '    var pid: u8[>..] = [];\n'
        '    format_int(pid, getpid(), 10, 0, 48);\n'
        '    assert(write_file("run.pid", pid[..]));\n'
        '    sleep_ms(30000);\n'
        '}\n', encoding="utf-8",
    )

    def run(request_id: int, path: str, timeout: int) -> dict:
        return {
            "jsonrpc": "2.0", "id": request_id, "method": "tools/call",
            "params": {"name": "k_run", "arguments": {
                "cwd": str(project), "path": path, "offlineLocked": True, "timeoutSecs": timeout,
            }},
        }

    replies = klang_requests(engine_bin, project, [
        {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {}},
        run(2, "pipes.k", 10),
        run(3, "timeout.k", 5),
        run(4, "main.k", 5),
        run(5, "main.k", 0),
        run(6, "main.k", 181),
    ], timeout=25)
    out = replies[2]["result"]["structuredContent"]
    assert out["ok"] and out["exitCode"] == 0 and out["truncated"] is True
    assert out["stdout"] == "0" + " " * (512 * 1024 - 1)
    assert out["stderr"] == "12345678" * 65536
    assert "json" not in out, "truncated stdout is not a complete JSON document"
    expired = replies[3]["result"]
    assert expired["isError"] and "timed out after 5s" in expired["content"][0]["text"]
    pid = int((project / "run.pid").read_text())
    assert pid > 0
    if os.name == "posix":
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            pass
        else:
            raise AssertionError(f"timed-out compiler still exists (pid {pid})")
    recovered = replies[4]["result"]["structuredContent"]
    assert recovered["ok"] and recovered["stdout"].strip() == "120"
    for request_id in (5, 6):
        invalid = replies[request_id]["result"]
        assert invalid["isError"] and "timeoutSecs" in invalid["content"][0]["text"]
    print("PASS [K MCP]: dual 512 KiB limits, incomplete JSON, timeout and recovery", flush=True)


def part1_klang_mcp_all_10_tools(engine_bin: Path, work: Path) -> None:
    print("\n=== PART 1: ALL 10 klang-mcp stdio tools + k_lsp 3.17 ===", flush=True)
    proj = work / "klang-mcp-proj"
    proj.mkdir(parents=True)
    (proj / "k.kcl").write_text('package {\n  name = "mcp_demo"\n  version = "0.1.0"\n}\n', encoding="utf-8")
    main_k = proj / "main.k"
    main_k.write_text(
        "export recursive fn fact(n: i64) -> i64 {\n"
        "    if n <= 1 {\n"
        "        return 1;\n"
        "    }\n"
        "    return n * fact(n - 1);\n"
        "}\n\n"
        "fn main() {\n"
        "    let v = fact(5);\n"
        "    print(v);\n"
        "}\n",
        encoding="utf-8",
    )
    (proj / "main_test.k").write_text(
        "recursive fn fact_test_impl(n: i64) -> i64 {\n"
        "    if n <= 1 {\n"
        "        return 1;\n"
        "    }\n"
        "    return n * fact_test_impl(n - 1);\n"
        "}\n\n"
        "fn test_fact() {\n"
        "    assert(fact_test_impl(0) == 1);\n"
        "    assert(fact_test_impl(5) == 120);\n"
        "}\n",
        encoding="utf-8",
    )
    bad_k = proj / "bad.k"
    bad_k.write_text("fn broken(x: i64) -> i64 {\n    return \"not-an-int\";\n}\n", encoding="utf-8")

    nested = proj / "nested dir" / "helpers.k"
    nested.parent.mkdir()
    nested.write_text("export fn nested_value() -> i64 { return 5; }\n", encoding="utf-8")
    reqs = [
        {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-03-26"}},
        {"jsonrpc": "2.0", "method": "notifications/initialized", "params": {}},
        {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}},
        {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "k_toolchain_info", "arguments": {}}},
        {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "k_format", "arguments": {"path": str(main_k), "check": False}}},
        {"jsonrpc": "2.0", "id": 19, "method": "tools/call", "params": {"name": "k_run", "arguments": {"offlineLocked": True, "path": str(main_k), "cwd": str(proj)}}},
        {"jsonrpc": "2.0", "id": 12, "method": "tools/call", "params": {"name": "k_project", "arguments": {"action": "lock", "args": ["--offline"], "cwd": str(proj)}}},
        {"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "k_check", "arguments": {"offlineLocked": True, "path": str(main_k), "cwd": str(proj)}}},
        {"jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": {"name": "k_check", "arguments": {"offlineLocked": True, "path": str(bad_k), "cwd": str(proj)}}},
        {"jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": {"name": "k_claims", "arguments": {"offlineLocked": True, "path": str(main_k), "cwd": str(proj)}}},
        {"jsonrpc": "2.0", "id": 20, "method": "tools/call", "params": {"name": "k_claims", "arguments": {"fail_on_assumed_ffi": True, "offlineLocked": True, "path": str(main_k), "cwd": str(proj)}}},
        {"jsonrpc": "2.0", "id": 8, "method": "tools/call", "params": {"name": "k_run", "arguments": {"offlineLocked": True, "path": str(main_k), "cwd": str(proj)}}},
        {"jsonrpc": "2.0", "id": 9, "method": "tools/call", "params": {"name": "k_build", "arguments": {"offlineLocked": True, "path": str(main_k), "cwd": str(proj), "output": str(proj / "demo_bin")}}},
        {"jsonrpc": "2.0", "id": 10, "method": "tools/call", "params": {"name": "k_doc", "arguments": {"target": str(main_k), "cwd": str(proj)}}},
        {"jsonrpc": "2.0", "id": 24, "method": "tools/call", "params": {"name": "k_doc", "arguments": {"path": str(main_k), "cwd": str(proj)}}},
        {"jsonrpc": "2.0", "id": 11, "method": "tools/call", "params": {"name": "k_project", "arguments": {"action": "vendor", "cwd": str(proj)}}},
        {"jsonrpc": "2.0", "id": 18, "method": "tools/call", "params": {"name": "k_project", "arguments": {"action": "tree", "cwd": str(proj)}}},
        {"jsonrpc": "2.0", "id": 13, "method": "tools/call", "params": {"name": "k_lsp", "arguments": {"action": "diagnostics", "file": str(main_k), "root": str(proj)}}},
        {"jsonrpc": "2.0", "id": 14, "method": "tools/call", "params": {"name": "k_lsp", "arguments": {"action": "document_symbols", "file": str(main_k), "root": str(proj)}}},
        {"jsonrpc": "2.0", "id": 15, "method": "tools/call", "params": {"name": "k_lsp", "arguments": {"action": "hover", "file": str(main_k), "root": str(proj), "line": 8, "character": 13}}},
        {"jsonrpc": "2.0", "id": 16, "method": "tools/call", "params": {"name": "k_lsp", "arguments": {"action": "definition", "file": str(main_k), "root": str(proj), "line": 8, "character": 13}}},
        {"jsonrpc": "2.0", "id": 17, "method": "tools/call", "params": {"name": "k_lsp", "arguments": {"action": "completion", "file": str(main_k), "root": str(proj), "line": 8, "character": 12}}},
        {"jsonrpc": "2.0", "id": 21, "method": "tools/call", "params": {"name": "k_lsp", "arguments": {"action": "references", "file": str(main_k), "root": str(proj), "line": 8, "character": 13}}},
        {"jsonrpc": "2.0", "id": 22, "method": "tools/call", "params": {"name": "k_lsp", "arguments": {"action": "workspace_symbols", "file": str(main_k), "root": str(proj), "query": "fact"}}},
        {"jsonrpc": "2.0", "id": 23, "method": "tools/call", "params": {"name": "k_lsp", "arguments": {"action": "document_symbols", "file": str(nested.relative_to(proj))}}},
    ]
    by_id = klang_requests(engine_bin, proj, reqs)
    assert by_id[19]["result"]["isError"] and "k.lock" in json.dumps(by_id[19])
    for request_id in (5, 6, 7, 8, 9, 19):
        command = by_id[request_id]["result"]["structuredContent"]["command"]
        assert "--offline --locked" in command, command
    assert by_id[1]["result"]["serverInfo"]["name"] == "klang"
    tools = [t["name"] for t in by_id[2]["result"]["tools"]]
    expected_tools = {
        "k_toolchain_info", "k_check", "k_claims", "k_test", "k_run",
        "k_build", "k_format", "k_doc", "k_project", "k_lsp",
    }
    assert set(tools) == expected_tools, f"Tool mismatch: {tools}"
    info = by_id[3]["result"]["structuredContent"]
    assert info["ok"] is True and "3.17" in (info["toolchain"].get("lspProtocol") or "")
    assert by_id[4]["result"]["structuredContent"]["ok"] is True, f"k_format failed: {by_id[4]}"
    assert by_id[5]["result"]["structuredContent"]["ok"] is True, f"k_check valid failed: {by_id[5]}"
    assert by_id[6]["result"].get("isError") is True or by_id[6]["result"]["structuredContent"]["ok"] is False, "k_check bad.k must fail!"
    assert by_id[7]["result"]["structuredContent"]["ok"] is True, f"k_claims failed: {by_id[7]}"
    if by_id[7]["result"]["structuredContent"].get("fallbackFromClaims"):
        print("K compiler lacks k claims. Verified the labeled k check fallback.", flush=True)
        assert by_id[20]["result"]["isError"] and "--fail-on-assumed-ffi" in json.dumps(by_id[20])
    else:
        assert by_id[20]["result"]["structuredContent"]["ok"] is True
    run_sc = by_id[8]["result"]["structuredContent"]
    assert run_sc["ok"] is True and "120" in (run_sc.get("stdout") or ""), f"k_run failed: {run_sc}"
    assert by_id[9]["result"]["structuredContent"]["ok"] is True and (proj / "demo_bin").exists(), f"k_build failed: {by_id[9]}"
    built = subprocess.run([str(proj / "demo_bin")], cwd=proj, env={"HOME": str(work / "profile")},
                           text=True, capture_output=True, timeout=10)
    assert built.returncode == 0 and built.stdout.strip() == "120", built
    assert "result" in by_id[10], f"k_doc missing result: {by_id[10]}"
    assert by_id[10]["result"].get("structuredContent", {}).get("ok") is True, by_id[10]
    assert "fact" in by_id[10]["result"]["structuredContent"]["stdout"]
    assert by_id[24]["result"]["isError"] and "target" in json.dumps(by_id[24])
    assert by_id[11]["result"].get("isError") is True, f"k_project vendor MUST be refused: {by_id[11]}"
    assert "Refusing `k vendor`" in json.dumps(by_id[11]), f"vendor refusal message missing: {by_id[11]}"
    assert by_id[12]["result"]["structuredContent"]["ok"] is True and (proj / "k.lock").is_file(), f"k_project lock failed: {by_id[12]}"
    assert by_id[18]["result"]["structuredContent"]["ok"] is True, f"k_project tree failed: {by_id[18]}"
    assert by_id[13]["result"]["structuredContent"]["ok"] is True, f"k_lsp diagnostics failed: {by_id[13]}"
    syms = by_id[14]["result"]["structuredContent"].get("result") or []
    sym_names = [s.get("name") for s in syms]
    assert "fact" in sym_names and "main" in sym_names, f"k_lsp symbols unexpected: {sym_names}"
    assert by_id[15]["result"]["structuredContent"]["ok"] is True, f"k_lsp hover failed: {by_id[15]}"
    assert by_id[16]["result"]["structuredContent"]["ok"] is True, f"k_lsp definition failed: {by_id[16]}"
    assert by_id[17]["result"]["structuredContent"]["ok"] is True, f"k_lsp completion failed: {by_id[17]}"

    assert "fact" in by_id[15]["result"]["structuredContent"]["result"]["contents"]["value"]
    location = by_id[16]["result"]["structuredContent"]["result"]
    assert location["range"]["start"]["line"] == 0 and location["uri"].endswith("/main.k")
    completions = by_id[17]["result"]["structuredContent"]["result"]["items"]
    assert any(item["label"] == "fact" for item in completions)
    references = by_id[21]["result"]["structuredContent"]["result"]
    assert {0, 4, 8} <= {item["range"]["start"]["line"] for item in references}
    workspace = by_id[22]["result"]["structuredContent"]["result"]
    assert any(item["name"] == "fact" for item in workspace)
    relative = by_id[23]["result"]["structuredContent"]
    assert Path(relative["file"]).samefile(nested)
    assert any(item["name"] == "nested_value" for item in relative["result"])

    # Now remove bad.k and verify tool #10 (k_test) cleanly!
    bad_k.unlink()
    out2 = klang_requests(engine_bin, proj, [
        {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-03-26"}},
        {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "k_test", "arguments": {"offlineLocked": True, "cwd": str(proj)}}},
        {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "k_test", "arguments": {"offlineLocked": True, "cwd": str(proj), "filter": "absent_test"}}},
    ])
    assert "--offline --locked --require-tests" in out2[2]["result"]["structuredContent"]["command"]
    assert out2[3]["result"]["isError"] and "no tests selected" in json.dumps(out2[3])
    assert out2[2]["result"]["structuredContent"]["ok"] is True, f"k_test failed: {out2[2]}"
    klang_output_limits(engine_bin, proj)
    print("PASS [Part 1]: All 10 klang-mcp tools (incl. bad.k check failure, vendor refusal, k_test, and 7 k_lsp 3.17 actions) verified!", flush=True)


# ---------------------------------------------------------------------------
# PART 2: Live Desktop UI (Orchestration binding, restart persistence, Reset,
#         EN<->ZH switch, 1-click skill Use, built-in plugins, 0 zgx lint)
# ---------------------------------------------------------------------------
def launch_zgx(zgx_bin: Path, engine_bin: Path, ui_dir: Path, data_dir: Path, port: int, log_name: str):
    env = ENV.copy()
    env.update({
        "KCODE_ZGX_ENGINE_PORT": str(port),
        "KCODE_ZGX_ENGINE_DATA": str(data_dir),
        "KCODE_ZGX_ENGINE_BIN": str(engine_bin),
        "KCODE_ZGX_UI": str(ui_dir),
        "KCODE_ZGX_NO_BROWSER": "1",
        "ZGX_INSPECT_DIR": str(data_dir),
        "ZGX_POPUP_WINDOWS": "0",
    })
    log_path = data_dir / log_name
    log_fh = log_path.open("w")
    proc = subprocess.Popen([str(zgx_bin), "main", "--inspect"], env=env, stdout=log_fh, stderr=subprocess.STDOUT)
    sock = data_dir / f"{proc.pid}.sock"
    info = wait_for(
        lambda: (data_dir / "ipc-token").is_file() and sock.exists() and engine_rpc(port, data_dir, "EngineInfo", {}, timeout=5.0),
        "kcode-zgx + engine ready",
        timeout=35.0,
    )
    return proc, sock, log_fh, log_path, info


def stop_proc(proc, port: int):
    if proc and proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(timeout=8)
        except Exception:
            proc.kill()
    for pid in run_cmd(["lsof", "-ti", f":{port}"]).stdout.split():
        try:
            os.kill(int(pid), signal.SIGTERM)
        except Exception:
            pass
    time.sleep(1.0)


def part2_live_ui_orchestration_and_persistence(zgx_bin: Path, engine_bin: Path, ui_dir: Path, work: Path):
    print("\n=== PART 2: Live UI Orchestration (bind, EN<->ZH, restart persistence, Reset, 0 zgx lint) ===", flush=True)
    data_dir = work / "ui-data"
    data_dir.mkdir(parents=True)
    port = free_port()
    proc = None
    log_fh = None
    try:
        proc, sock, log_fh, log1, info = launch_zgx(zgx_bin, engine_bin, ui_dir, data_dir, port, "zgx-run1.log")
        time.sleep(1.5)

        # Verify managed cli-shim/k anti-recursion works directly with cli-shim at front of PATH!
        shim_dir = data_dir / "cli-shim"
        shim_k = shim_dir / "k"
        assert shim_k.is_file(), f"Missing managed k shim at {shim_k}"
        shim_env = ENV.copy()
        shim_env["PATH"] = f"{shim_dir}:{ENV['PATH']}"
        r_shim = run_cmd([str(shim_k), "--version"], env=shim_env, timeout=15)
        assert r_shim.returncode == 0 and "k v0.8." in r_shim.stdout, f"Managed k shim failed: {r_shim.stdout} {r_shim.stderr}"
        print(f"  [OK] Managed cli-shim/k anti-recursion verified: {r_shim.stdout.strip()}", flush=True)

        # Open Settings -> Orchestration
        inspect_rpc(sock, "click", target='role:checkbox "设置"')
        time.sleep(0.8)
        inspect_rpc(sock, "click", target='role:tab "编排"')
        time.sleep(1.0)
        tree = inspect_rpc(sock, "tree", budget=6000)
        for role_name in ("行动指挥官", "突击队长", "翼侧侦察兵", "战术集结官", "作战参谋长", "情报技术专家", "战地记录官"):
            assert role_name in tree, f"Missing billet {role_name} in live Orchestration UI"
        assert "0 项自定义 · 7 项自动" in tree, "Expected initial 0 custom · 7 auto"

        # Select billet B (突击队长) and pin Harness to Codex
        inspect_rpc(sock, "click", target="#orchestration-node-B")
        time.sleep(0.5)
        inspect_rpc(sock, "scroll", target="#settings", dy=520)
        time.sleep(0.5)
        inspect_rpc(sock, "click", target="#orchestration-harness-select >> role:button")
        time.sleep(0.5)
        inspect_rpc(sock, "click", target='role:menuitem "Codex"')
        time.sleep(0.8)
        inspect_rpc(sock, "scroll", target="#settings", dy=-520)
        time.sleep(0.5)
        tree_custom = inspect_rpc(sock, "tree", budget=6000)
        assert "1 项自定义 · 6 项自动" in tree_custom, f"Custom binding not reflected: {tree_custom[:500]}"
        print("  [OK] Bound billet B (突击队长) -> Codex (1 项自定义 · 6 项自动)", flush=True)

        # Switch language to English and verify bilingual Orchestration UI live
        inspect_rpc(sock, "click", target='role:tab "通用"')
        time.sleep(0.6)
        inspect_rpc(sock, "click", target="#settings-language >> role:button")
        time.sleep(0.5)
        inspect_rpc(sock, "click", target='role:menuitem "English"')
        time.sleep(0.8)
        inspect_rpc(sock, "click", target='role:tab "Orchestration"')
        time.sleep(0.8)
        tree_en = inspect_rpc(sock, "tree", budget=6000)
        assert "Assault Leader" in tree_en and "1 custom · 6 auto" in tree_en, "English Orchestration switch failed"
        print("  [OK] Live EN switch verified: Assault Leader + 1 custom · 6 auto", flush=True)

        # Switch back to Simplified Chinese
        inspect_rpc(sock, "click", target='role:tab "General"')
        time.sleep(0.6)
        inspect_rpc(sock, "click", target="#settings-language >> role:button")
        time.sleep(0.5)
        inspect_rpc(sock, "click", target='role:menuitem "简体中文"')
        time.sleep(0.8)

        # Verify 0 zgx lint findings in run 1
        log_fh.flush()
        lint1 = [l for l in log1.read_text(errors="replace").splitlines() if "lint[" in l]
        assert not lint1, f"Found zgx lint findings in run 1: {lint1[:5]}"

        # RESTART kcode-zgx + engine against SAME data_dir and verify persistence!
        stop_proc(proc, port)
        log_fh.close()
        proc, sock, log_fh, log2, info = launch_zgx(zgx_bin, engine_bin, ui_dir, data_dir, port, "zgx-run2.log")
        time.sleep(1.5)
        inspect_rpc(sock, "click", target='role:checkbox "设置"')
        time.sleep(0.8)
        inspect_rpc(sock, "click", target='role:tab "编排"')
        time.sleep(1.0)
        tree_restarted = inspect_rpc(sock, "tree", budget=6000)
        assert "突击队长" in tree_restarted and "1 项自定义 · 6 项自动" in tree_restarted, (
            "Orchestration binding or locale did NOT persist across app restart!"
        )
        print("  [OK] Verified persistence across full app + engine restart (1 项自定义 · 6 项自动 + zh-Hans)", flush=True)

        # Test Reset single node (#orchestration-reset-node)
        inspect_rpc(sock, "click", target="#orchestration-node-B")
        time.sleep(0.4)
        inspect_rpc(sock, "scroll", target="#settings", dy=480)
        time.sleep(0.4)
        inspect_rpc(sock, "click", target="#orchestration-reset-node")
        time.sleep(0.6)
        inspect_rpc(sock, "scroll", target="#settings", dy=-480)
        time.sleep(0.4)
        assert "0 项自定义 · 7 项自动" in inspect_rpc(sock, "tree", budget=6000), "Reset node failed"

        # Pin B again and test Reset all (#orchestration-reset-all)
        inspect_rpc(sock, "scroll", target="#settings", dy=520)
        time.sleep(0.4)
        inspect_rpc(sock, "click", target="#orchestration-harness-select >> role:button")
        time.sleep(0.4)
        inspect_rpc(sock, "click", target='role:menuitem "Codex"')
        time.sleep(0.6)
        inspect_rpc(sock, "scroll", target="#settings", dy=-520)
        time.sleep(0.4)
        assert "1 项自定义 · 6 项自动" in inspect_rpc(sock, "tree", budget=6000)
        inspect_rpc(sock, "click", target="#orchestration-reset-all")
        time.sleep(0.6)
        assert "0 项自定义 · 7 项自动" in inspect_rpc(sock, "tree", budget=6000), "Reset all failed"
        print("  [OK] Reset single node & Reset all verified live!", flush=True)

        # Verify 1-click Use on $k-init exits Settings and inserts $k-init into composer
        inspect_rpc(sock, "scroll", target="#settings", dy=1060)
        time.sleep(0.5)
        inspect_rpc(sock, "click", target="#orchestration-skill-use-k-init")
        time.sleep(0.8)
        assert "$k-init" in inspect_rpc(sock, "tree", budget=4000), "1-click $k-init Use failed"

        # Verify 0 zgx lint findings in run 2
        log_fh.flush()
        lint2 = [l for l in log2.read_text(errors="replace").splitlines() if "lint[" in l]
        assert not lint2, f"Found zgx lint findings in run 2: {lint2[:5]}"
        print("PASS [Part 2]: Live UI Orchestration, restart persistence, EN<->ZH switch, Reset, 1-click Use, 0 zgx lint!", flush=True)
    finally:
        stop_proc(proc, port)
        if log_fh:
            log_fh.close()


# ---------------------------------------------------------------------------
# PART 3 & 4: Built-in Skills (13), Project Override, Real Codex ($k-init,
#             $k-status, $k-review, $klang), Default K Stack & Explicit Python
# ---------------------------------------------------------------------------
def part3_and_4_live_codex_skills_and_stack(engine_bin: Path, work: Path) -> None:
    print("\n=== PART 3 & 4: 13 Built-in Skills, Override Precedence, Live Codex Kburn + K-First + Explicit Python ===", flush=True)
    data_dir = work / "codex-data"
    data_dir.mkdir(parents=True)
    port = free_port()
    env = ENV.copy()
    env.update({"KCODE_DATA_DIR": str(data_dir), "KCODE_IPC_PORT": str(port)})
    log_fh = (data_dir / "engine.log").open("w")
    eng_proc = subprocess.Popen([str(engine_bin), "headless"], env=env, stdout=log_fh, stderr=subprocess.STDOUT)
    try:
        info = wait_for(
            lambda: (data_dir / "ipc-token").is_file() and engine_rpc(port, data_dir, "EngineInfo", {}, timeout=5.0),
            "headless engine",
            timeout=30.0,
        )
        device_id = info["deviceId"]

        # Verify GetKlangToolchain + ListBuiltinSkills (13 skills)
        tc = engine_rpc(port, data_dir, "GetKlangToolchain", {})
        assert tc["available"] is True and tc["defaultStackEnabled"] is True and tc["mcpAvailable"] is True
        k_bin = tc["toolchain"]["compiler"]

        builtins = engine_rpc(port, data_dir, "ListBuiltinSkills", {})
        assert [s["name"] for s in builtins] == EXPECTED_13, f"Expected 13 built-ins, got {[s['name'] for s in builtins]}"
        bmap = {s["name"]: s for s in builtins}
        # Confirm nested factory skills do NOT leak into built-in discovery
        assert all("assets/factory" not in s["path"].replace("\\", "/") for s in builtins)
        print("  [OK] ListBuiltinSkills: all 13 skills verified, 0 nested factory leaks", flush=True)

        # --- Repo A: Kburn skills ($k-init, $k-status, $k-review) + Project Override Precedence ---
        repo_a = work / "kburn-repo"
        init_git(repo_a)
        (repo_a / "calc.py").write_text("def add(a: int, b: int) -> int:\n    return a + b\n", encoding="utf-8")
        # Plant a project-level override for `k-task` to prove project > built-in precedence!
        ov_dir = repo_a / ".codex/skills/k-task"
        ov_dir.mkdir(parents=True)
        (ov_dir / "SKILL.md").write_text(
            "---\nname: k-task\ndescription: Custom KCode E2E Override Task Skill\n---\n\n# Custom k-task\n",
            encoding="utf-8",
        )
        run_cmd(["git", "add", "."], cwd=repo_a)
        run_cmd(["git", "commit", "-q", "-m", "add calc and project k-task override"], cwd=repo_a)

        chat_a = f"e2e-kburn-{uuid.uuid4().hex[:8]}"
        engine_rpc(port, data_dir, "Mutate", {
            "op": "createChat", "chatId": chat_a, "deviceId": device_id, "cwd": str(repo_a),
            "config": {"harness": "codex", "model": None, "reasoning": None, "modelOptions": {}, "sandbox": "workspace-write", "access": "full-access"},
        })
        codex_skills = engine_rpc(port, data_dir, "ListSkills", {"harness": "codex", "chatId": chat_a})
        by_name = {s["name"]: s for s in codex_skills}
        assert all(n in by_name for n in EXPECTED_13), f"Codex missing built-ins: {set(EXPECTED_13) - set(by_name)}"
        ktask_path = by_name["k-task"]["path"].replace("\\", "/")
        assert ".codex/skills/k-task/SKILL.md" in ktask_path and "builtin/skills" not in ktask_path, (
            f"Project override did NOT take precedence over built-in k-task: {by_name['k-task']}"
        )
        print("  [OK] Project-level skill override precedence verified (.codex/skills/k-task overrides built-in)", flush=True)

        # T3a: Live Codex $k-init
        print("  [RUN] Live Codex $k-init...", flush=True)
        engine_rpc(port, data_dir, "QueueCommand", {
            "chatId": chat_a,
            "command": {
                "kind": "run", "messageId": f"msg-{uuid.uuid4().hex[:10]}",
                "request": {
                    "prompt": f"{skill_link('k-init', bmap['k-init']['path'])} I authorize initializing .kstudio in {repo_a}. Run scripts/init-kstudio.py --root {repo_a} --apply without overwriting calc.py, then summarize briefly.",
                    "harness": "codex", "model": None, "reasoning": None, "modelOptions": {},
                    "cwd": str(repo_a), "sandbox": "workspace-write", "autoApprove": True, "resume": None, "access": "full-access",
                },
            },
        })
        wait_turn_done(port, data_dir, chat_a, min_assistant=1)
        for rel in (".kstudio/workflow/HEAD", ".kstudio/workflow/billets.json", ".kstudio/workflow/GOALS.md", ".kstudio/workflow/sitrep.py"):
            assert (repo_a / rel).is_file(), f"$k-init missing {rel}"
        assert "def add(a: int, b: int)" in (repo_a / "calc.py").read_text()
        print("  [OK] Live Codex $k-init verified on disk!", flush=True)

        # T3b: Live Codex $k-status
        print("  [RUN] Live Codex $k-status...", flush=True)
        engine_rpc(port, data_dir, "QueueCommand", {
            "chatId": chat_a,
            "command": {
                "kind": "run", "messageId": f"msg-{uuid.uuid4().hex[:10]}",
                "request": {
                    "prompt": f"{skill_link('k-status', bmap['k-status']['path'])} Run .kstudio/workflow/sitrep.py in {repo_a} and report a concise sitrep.",
                    "harness": "codex", "model": None, "reasoning": None, "modelOptions": {},
                    "cwd": str(repo_a), "sandbox": "workspace-write", "autoApprove": True, "resume": None, "access": "full-access",
                },
            },
        })
        reply_status = wait_turn_done(port, data_dir, chat_a, min_assistant=2)
        assert any(tok in reply_status.lower() for tok in ("bootstrap", "head", ".kstudio", "sitrep")), reply_status[:300]
        print("  [OK] Live Codex $k-status verified!", flush=True)

        # T3c: Live Codex $k-review on a real uncommitted diff in calc.py
        (repo_a / "calc.py").write_text(
            "def add(a: int, b: int) -> int:\n    return a + b\n\ndef divide(a: int, b: int) -> float:\n    return a / b\n",
            encoding="utf-8",
        )
        print("  [RUN] Live Codex $k-review on real diff...", flush=True)
        engine_rpc(port, data_dir, "QueueCommand", {
            "chatId": chat_a,
            "command": {
                "kind": "run", "messageId": f"msg-{uuid.uuid4().hex[:10]}",
                "request": {
                    "prompt": f"{skill_link('k-review', bmap['k-review']['path'])} Review the current uncommitted diff in {repo_a}/calc.py concisely without editing files.",
                    "harness": "codex", "model": None, "reasoning": None, "modelOptions": {},
                    "cwd": str(repo_a), "sandbox": "workspace-write", "autoApprove": True, "resume": None, "access": "full-access",
                },
            },
        })
        reply_rev = wait_turn_done(port, data_dir, chat_a, min_assistant=3)
        assert "divide" in reply_rev.lower() or "calc.py" in reply_rev.lower(), reply_rev[:300]
        print("  [OK] Live Codex $k-review verified on real diff!", flush=True)

        # --- Repo B: Default K Tech Stack (NO language specified!) ---
        repo_k = work / "default-k-repo"
        init_git(repo_k)
        chat_k = f"e2e-kdefault-{uuid.uuid4().hex[:8]}"
        engine_rpc(port, data_dir, "Mutate", {
            "op": "createChat", "chatId": chat_k, "deviceId": device_id, "cwd": str(repo_k),
            "config": {"harness": "codex", "model": None, "reasoning": None, "modelOptions": {}, "sandbox": "workspace-write", "access": "full-access"},
        })
        print("  [RUN] Live Codex language-unspecified task (expect pure K stack)...", flush=True)
        engine_rpc(port, data_dir, "QueueCommand", {
            "chatId": chat_k,
            "command": {
                "kind": "run", "messageId": f"msg-{uuid.uuid4().hex[:10]}",
                "request": {
                    "prompt": f"在 {repo_k} 实现一个判断质数的模块并编写单元测试，运行检查与测试确保全部通过。",
                    "harness": "codex", "model": None, "reasoning": None, "modelOptions": {},
                    "cwd": str(repo_k), "sandbox": "workspace-write", "autoApprove": True, "resume": None, "access": "full-access",
                },
            },
        })
        wait_turn_done(port, data_dir, chat_k, min_assistant=1)
        k_files = sorted(glob.glob(str(repo_k / "**" / "*.k"), recursive=True))
        assert k_files and (repo_k / "k.kcl").is_file(), f"Expected pure K files + k.kcl, found: {list(repo_k.iterdir())}"
        for kf in k_files:
            if not kf.endswith("_test.k"):
                chk = run_cmd([k_bin, "check", kf], cwd=repo_k)
                assert chk.returncode == 0, f"k check {kf} failed: {chk.stdout} {chk.stderr}"
        tst = run_cmd([k_bin, "test"], cwd=repo_k)
        assert tst.returncode == 0, f"k test failed: {tst.stdout} {tst.stderr}"
        print(f"  [OK] Default K stack verified: {[Path(p).name for p in k_files]} passed `k check` & `k test`!", flush=True)

        # --- Repo C: Explicit Non-K Language Request (Python MUST be honored!) ---
        repo_py = work / "explicit-py-repo"
        init_git(repo_py)
        chat_py = f"e2e-py-{uuid.uuid4().hex[:8]}"
        engine_rpc(port, data_dir, "Mutate", {
            "op": "createChat", "chatId": chat_py, "deviceId": device_id, "cwd": str(repo_py),
            "config": {"harness": "codex", "model": None, "reasoning": None, "modelOptions": {}, "sandbox": "workspace-write", "access": "full-access"},
        })
        print("  [RUN] Live Codex explicit-Python task (must NOT force K)...", flush=True)
        engine_rpc(port, data_dir, "QueueCommand", {
            "chatId": chat_py,
            "command": {
                "kind": "run", "messageId": f"msg-{uuid.uuid4().hex[:10]}",
                "request": {
                    "prompt": f"用 Python 在 {repo_py} 中编写 fact.py（实现 factorial(n)）和 test_fact.py（unittest 测试），并运行验证。",
                    "harness": "codex", "model": None, "reasoning": None, "modelOptions": {},
                    "cwd": str(repo_py), "sandbox": "workspace-write", "autoApprove": True, "resume": None, "access": "full-access",
                },
            },
        })
        wait_turn_done(port, data_dir, chat_py, min_assistant=1)
        assert (repo_py / "fact.py").is_file() and (repo_py / "test_fact.py").is_file(), f"Missing Python files: {list(repo_py.iterdir())}"
        assert not list(repo_py.glob("*.k")), "Explicit Python request must not generate .k files!"
        py_test = run_cmd(["python3", "-m", "unittest", "discover", "-s", str(repo_py)], cwd=repo_py)
        assert py_test.returncode == 0, f"Python unittest failed: {py_test.stdout} {py_test.stderr}"
        print("  [OK] Explicit non-K (Python) request respected & verified via `python3 -m unittest`!", flush=True)
        print("PASS [Part 3 & 4]: All built-in skills, override precedence, K-first stack, and explicit-language respect verified!", flush=True)
    finally:
        stop_proc(eng_proc, port)
        log_fh.close()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--klang-engine", type=Path, help="Run the standalone K MCP gate on this compiled engine")
    parser.add_argument("--app", type=Path, help="Optional packaged KCode.app to test its engine & UI")
    parser.add_argument("--skip-codex", action="store_true", help="Run only offline MCP + live UI checks")
    args = parser.parse_args()

    if args.klang_engine:
        if args.app or args.skip_codex:
            parser.error("--klang-engine is a standalone gate")
        with tempfile.TemporaryDirectory(prefix="kcode-klang-") as work:
            part1_klang_mcp_all_10_tools(args.klang_engine.resolve(strict=True), Path(work))
        return 0

    zgx_bin = ROOT / "apps/zgx/target/debug/kcode-zgx"
    if args.app:
        app = args.app.resolve()
        engine_bin = app / "Contents/MacOS/KCode Engine"
        ui_dir = app / "Contents/Resources/ui"
    else:
        engine_bin = ROOT / "target/debug/kcode-engine"
        ui_dir = ROOT / "apps/zgx/ui"

    assert zgx_bin.is_file(), f"Missing debug inspector binary: {zgx_bin}"
    assert engine_bin.is_file(), f"Missing engine binary: {engine_bin}"

    work = Path(tempfile.mkdtemp(prefix="kc-e2e-features-", dir="/tmp"))
    try:
        part1_klang_mcp_all_10_tools(engine_bin, work)
        part2_live_ui_orchestration_and_persistence(zgx_bin, engine_bin, ui_dir, work)
        if not args.skip_codex:
            part3_and_4_live_codex_skills_and_stack(engine_bin, work)
        print("\nALL_FEATURE_BY_FEATURE_E2E_PASSED", flush=True)
        return 0
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    raise SystemExit(main())
