"""Smoke test built macOS GUI → engine → installed Codex → goal card in a fresh profile."""
import argparse
import errno
import json
import os
import re
from pathlib import Path
import shutil
import signal
import socket
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]


def wait_for(read, description, timeout=35):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = read()
        if result:
            return result
        time.sleep(0.25)
    raise TimeoutError(description)


def exercise(app, directory, task):
    sock = str(directory / f"{app.pid}.sock")

    def rpc(cmd, *, data=False, **params):
        with socket.socket(socket.AF_UNIX) as client:
            client.settimeout(6)
            client.connect(sock)
            client.sendall((json.dumps(dict(cmd=cmd, **params)) + "\n").encode())
            result = json.loads(client.makefile().readline())
            if not result.get("ok"):
                raise RuntimeError(result.get("error"))
            return result["data" if data else "text"]

    def tree():
        return rpc("tree", budget=1200)

    def click(target):
        rpc("click", target=target)
        time.sleep(0.75)

    def menu_field(name, focused=True):
        def visible():
            panel = tree().partition("#composer-actions dialog")[2]
            for line in panel.splitlines():
                match = re.search(r'(@\d+) textbox "' + re.escape(name) + '"', line)
                if match and "hidden" not in line and (not focused or "focused" in line):
                    return match[1]
        return wait_for(visible, name)

    def choose(action):
        rpc("type", target=menu_field("搜索"), text=action)
        wait_for(lambda: f'textbox "搜索" ="{action}"' in tree(), action)
        rpc("key", keys="Enter")

    def menu():
        click('role:button "附加"')
        view = tree()
        for word in ["计划", "调试", "多任务", "询问", "目标", "词元预算（可选）", "管理服务器"]:
            assert word in view, word

    wait_for(lambda: "engine: connected" in (directory / "app.log").read_text(), "engine")
    wait_for(lambda: "codex" in rpc("state", name="chat_model").lower(), "Codex model")
    rpc("command", id="scratch")
    wait_for(lambda: 'button "附加"' in tree(), "composer")
    wait_for(lambda: "codex" in rpc("state", name="chat_model").lower(), "project model")
    time.sleep(2)
    if task == "notification":
        from notification import run
        run(directory, rpc, tree, wait_for)
        return
    if task:
        from tasks import run
        run(task, directory, rpc, tree, wait_for, choose)
        return
    for label, prefix in [("调试", "/debug"), ("多任务", "/multi"), ("询问", "/ask")]:
        menu()
        choose(prefix[1:])
        wait_for(lambda: f'消息" ="{prefix} "' in tree(), label)
        print("draft transition OK", label)
    menu()
    choose("plan")
    wait_for(lambda: '消息" =""' in tree(), "plan clears action")
    menu()
    menu_field("搜索")
    budget = menu_field("词元预算（可选）", focused=False)
    click(budget)
    menu_field("词元预算（可选）")
    rpc("type", no_click=True, text="25000")
    wait_for(lambda: 'textbox "词元预算（可选）" ="25000"' in tree(), "budget input")
    rpc("key", keys="Enter")
    wait_for(lambda: '消息" ="/goal --budget 25000 ' in tree(), "goal budget")
    rpc("type", text="verify local fixture", target='role:textbox "消息"')
    wait_for(lambda: "/goal --budget 25000 verify local fixture" in tree(), "draft")
    rpc("key", keys="Enter")
    wait_for(lambda: "#composer-goal-budget status" in tree(), "goal notification")
    view = tree()
    assert 'text "verify local fixture"' in view
    assert "0 / 25,000" in view
    print("Goal registration, objective, usage and budget bar OK")


def main(tmp, task, bundle=None, candidate=False):
    home = tmp / "home"
    (home / ".codex").mkdir(parents=True)
    if task:
        auth = Path(os.getenv("CODEX_HOME", Path.home() / ".codex")) / "auth.json"
        if not auth.is_file():
            raise RuntimeError("Sign in to Codex before running online tasks")
        (home / ".codex/auth.json").symlink_to(auth)
    else:
        (home / ".codex/config.toml").write_text('openai_base_url = "http://127.0.0.1:1/v1"\n')
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    engine = tmp / "engine"
    if bundle:
        bundle = bundle.resolve()
        if candidate:
            subprocess.run(["codesign", "--verify", "--deep", "--strict", bundle], check=True)
            subprocess.run([bundle / "Contents/MacOS/kcode", "--verify-package"], check=True)
        else:
            subprocess.run(["codesign", "--verify", "--deep", "--strict", "-R",
                            '=identifier "com.kense.kcode" and anchor apple generic and certificate leaf[subject.OU] = "5L9P7TS6DM"', bundle], check=True)
        (tmp / "data").mkdir()
        (tmp / "data/ui-settings.json").write_text(json.dumps({
            "notificationsEnabled": task == "notification", "notificationsBackgroundOnly": False}))
    engine.write_text('#!/bin/sh\necho $$ > "$TEST_PID"\nif [ -n "$TEST_BUNDLE" ]; then export KCODE_APP="$TEST_BUNDLE"; fi\nexec "$TEST_BIN" "$@"\n')
    engine.chmod(0o700)
    ui = tmp / "ui"
    shutil.copytree(bundle / "Contents/Resources/ui" if bundle else ROOT / "apps/zgx/ui", ui)
    (tmp / "scratch").mkdir()
    entry = ui / "app.luau"
    # Bootstrap locale and a disposable project only. Drive actions via the real controls.
    setup = '''require("@app/screens/language").chosen:set("zh-Hans")
    ui.command {
        id = "scratch", title = "Scratch",
        run = function()
            require("@app/screens/shell/add_project").add(require("@account/sessions").here:get(), %s, false)
        end,
    }
    return shell()''' % json.dumps(str(tmp / "scratch"))
    entry.write_text(entry.read_text().replace("return shell()", setup))
    pid = tmp / "engine.pid"
    env = {key: os.environ[key] for key in ("PATH", "TMPDIR", "LANG", "USER") if key in os.environ}
    env.update(HOME=str(home), CODEX_HOME=str(home / ".codex"), KCODE_ZGX_ENGINE_HOME=str(home),
               TEST_BIN=str(ROOT / "target/debug/kcode-engine"), TEST_PID=str(pid),
               KCODE_ZGX_ENGINE_DATA=str(tmp / "data"), KCODE_ZGX_ENGINE_PORT=str(port),
               KCODE_ZGX_ENGINE_BIN=str(engine), KCODE_ZGX_UI=str(ui), ZGX_INSPECT_DIR=str(tmp),
               ZGX_LINT="0", ZGX_LAYOUT_WARNINGS="0")
    # A background macOS window holds native popovers offscreen. Keep the
    # offline pointer test in one window without taking foreground focus.
    if not task:
        env["ZGX_POPUP_WINDOWS"] = os.getenv("KCODE_VERIFY_NATIVE_POPUPS", "0")
    if bundle:
        env.update(TEST_BUNDLE=str(bundle), TEST_BIN=str(bundle / "Contents/MacOS/KCode Engine"))
    with (tmp / "app.log").open("w") as log:
        app = subprocess.Popen([ROOT / "apps/zgx/target/debug/kcode-zgx", "main", "--inspect"],
                               env=env, cwd=tmp, stdout=log, stderr=log)
        try:
            exercise(app, tmp, task)
        except Exception:
            print((tmp / "app.log").read_text()[-1000:], flush=True)
            raise
        finally:
            app.terminate()
            app.wait(timeout=10)
            if pid.exists():
                try:
                    os.kill(int(pid.read_text()), signal.SIGTERM)
                except ProcessLookupError:
                    pass
            time.sleep(4)


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without -O so verification assertions are active")
    parser = argparse.ArgumentParser()
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--notification-app", type=Path, help="run one online task with a signed macOS bundle")
    group.add_argument("--task", choices=["goal", "ask", "ask-chip", "debug", "plan", "history"])
    app_group = parser.add_mutually_exclusive_group()
    app_group.add_argument("--signed-app", type=Path, help="use a signed application’s engine and UI resources")
    app_group.add_argument("--candidate-app", type=Path, help="use a local candidate application’s engine and UI resources")
    args = parser.parse_args()
    if (args.signed_app or args.candidate_app) and not args.task:
        parser.error("--signed-app / --candidate-app requires --task")
    work = Path(tempfile.mkdtemp(prefix="kc-verify-", dir="/tmp"))
    try:
        main(
            work,
            "notification" if args.notification_app else args.task,
            args.notification_app or args.signed_app or args.candidate_app,
            candidate=bool(args.candidate_app),
        )
    finally:
        # macOS helpers can still update caches in the temporary home after exit.
        for attempt in range(12):
            try:
                shutil.rmtree(work)
                break
            except FileNotFoundError:
                break
            except OSError as exc:
                if exc.errno != errno.ENOTEMPTY or attempt == 11:
                    raise
                time.sleep(1)
