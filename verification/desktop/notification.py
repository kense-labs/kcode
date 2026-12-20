"""Observe a single signed KCode task via macOS unified logs without changing OS permissions."""
import json
import re
import subprocess
import time

from tasks import events


def inspect_delivery(start, end):
    def logs(filter_expr):
        return subprocess.check_output([
            "/usr/bin/log", "show", "--style", "compact", "--start", start, "--end", end,
            "--predicate", 'process == "usernoted" AND ' + filter_expr
        ], timeout=30, text=True)

    records = logs('eventMessage CONTAINS "com.kense.kcode"')
    ids = set(re.findall(r'NotificationRecord app:"com\.kense\.kcode"[^\n]*?uuid:"([A-Fa-f0-9-]+)"', records))
    if len(ids) != 1:
        raise RuntimeError(f"Expected one KCode notification in the time window, found {len(ids)}")
    note = ids.pop()
    details = logs(f'eventMessage CONTAINS "{note}"')
    auth = re.search(r'authorizationStatus: (\w+)', details)
    delivery = re.search(rf'actually deliver {note}: .*?shouldPresent: (true|false)', details)
    if not delivery:
        raise RuntimeError("macOS delivery unconfirmed")
    print("macOS delivery", note, "authorization", auth[1] if auth else "unknown",
          "shouldPresent", delivery[1])
    if delivery[1] != "true":
        raise RuntimeError("macOS received the notification but suppressed presentation")


def run(directory, rpc, tree, wait_for):
    cwd = directory / "scratch"
    (cwd / "main.k").write_text("fn main() { print(367 - 123) }\n")
    expected = subprocess.check_output(["k", "run", "main.k"], cwd=cwd, text=True, timeout=20).strip()
    prompt = ("KCode notification verification. Read main.k and compute the integer result "
              "without editing files or delegating. Reply with VERIFIED and the number.")
    rpc("type", text=prompt, target='role:textbox "消息"')
    wait_for(lambda: prompt[:20] in tree(), "draft")
    rpc("key", keys="Enter")
    done = wait_for(lambda: next((x for x in events(directory) if x.get("type") == "task_complete"), None),
                    "task completion", 150)
    assert expected == "244" and expected in done["last_agent_message"]
    wait_for(lambda: f"VERIFIED {expected}" in tree(), "rendered result")
    settings = json.loads((directory / "data/ui-settings.json").read_text())
    assert settings["notificationsEnabled"] and not settings["notificationsBackgroundOnly"]
    print("signed engine task verified", expected)
    # The engine holds completion for two seconds before posting.
    start = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(time.time() - 3))
    time.sleep(6)
    inspect_delivery(start, time.strftime("%Y-%m-%d %H:%M:%S"))
