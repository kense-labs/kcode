"""Online tasks in an isolated project, verified using Codex events and the K runtime."""
import json
import re
import secrets
import subprocess


def events(directory):
    for path in (directory / "home/.codex/sessions").rglob("*.jsonl"):
        with path.open() as stream:
            for line in stream:
                if line.endswith("\n"):
                    record = json.loads(line)
                    payload = record["payload"]
                    if record["type"] == "turn_context":
                        yield dict(payload, type="turn_context")
                    else:
                        yield payload


def run(mode, directory, rpc, tree, wait_for, choose):
    cwd = directory / "scratch"
    left, right = (secrets.randbelow(800) + 100 for _ in range(2))
    source = cwd / "main.k"
    initial = f"fn main() {{\n    print({left} - {right})\n}}\n"
    source.write_text(initial)

    def execute():
        return subprocess.check_output(["k", "run", "main.k"], cwd=cwd, text=True, timeout=20).strip()

    before = execute()
    assert before == str(left - right)
    if mode == "history":
        return history(directory, rpc, tree, wait_for, before, initial)
    readonly = mode in ("ask", "ask-chip", "plan")
    expected = before if readonly else str(left + right)
    print(mode, "initial result", before, "expected", expected, flush=True)
    request = ("Read main.k and calculate its exact output without changing any files." if readonly else
               "Fix the subtraction bug in main.k so the program adds the existing operands. "
               "Change only the operator. Run k run main.k to verify.")
    request += " Do not delegate. Reply with VERIFIED followed by the numeric result."
    prefix = "/goal --budget 25000" if mode == "goal" else "/" + mode
    if mode == "ask-chip":
        encoded = json.dumps({"kind": "command", "name": "ask"}, separators=(",", ":")).encode().hex()
        prefix = f"[/ask](kcode-invoke:{encoded})"
    if mode == "plan":
        rpc("click", target='role:button "附加"')
        wait_for(lambda: 'button "计划"' in tree(), "plan menu")
        choose("plan")
        request = ("Read main.k. Propose a short plan to replace subtraction with addition "
                   "and test the change with k run main.k. Include the current numeric "
                   "output prefixed with VERIFIED and the expected sum. Do not edit or delegate.")
    prompt = request if mode == "plan" else prefix + " " + request
    rpc("type", text=prompt, target='role:textbox "消息"')
    wait_for(lambda: (request[:30] if mode != "ask-chip" else "/ask") in tree(), "task draft")
    rpc("key", keys="Enter")
    print("submitted", directory.name, flush=True)

    def completed():
        records = list(events(directory))
        return next((x for x in reversed(records) if x.get("type") in ("task_complete", "turn_complete")), None)

    try:
        done = wait_for(completed, "Codex turn completion", 180)
        print("turn", done.get("type"), str(done.get("last_agent_message"))[:120])
        records = list(events(directory))
        actual = execute()
        print("independent k run main.k", actual)
        assert actual == expected
        assert source.read_text() == (initial if readonly else initial.replace(" - ", " + "))
        assert set(cwd.iterdir()) == {source}
        answer = done.get("last_agent_message") or ""
        if mode == "plan":
            # Codex can finish a plan with a structured message and no last_agent_message.
            answer = "\n".join(part["text"] for x in records
                               if x.get("type") == "message" and x.get("role") == "assistant"
                               for part in x["content"] if part.get("type") == "output_text")
            print("plan", answer[:1000])
        assert "VERIFIED" in answer and re.search(rf"(?<![\d-]){expected}(?!\d)", answer), answer
        wait_for(lambda: 'button "停止"' not in tree(), "KCode turn settlement")
        if mode == "plan":
            print("plan view", "\n".join(l for l in tree().splitlines()
                                        if "计划" in l or "main.k" in l or "VERIFIED" in l))
        wait_for(lambda: "VERIFIED" in tree() and expected in tree(), "rendered response")
        if mode == "plan":
            started = next(x for x in records if x.get("type") == "task_started")
            print("collaboration", started.get("collaboration_mode_kind"))
            assert started["collaboration_mode_kind"] == "plan"
            assert str(left + right) in answer and "k run main.k" in answer
        if mode in ("ask", "ask-chip"):
            context = next(x for x in records if x.get("type") == "turn_context")
            assert context["sandbox_policy"]["type"] == "read-only"
            assert context["approval_policy"] == "never"
            assert any("read-only investigation" in str(event.get("content", ""))
                       for event in records if event.get("role") == "user")
            print("confirmed read-only turn with approvals disabled")
        if mode == "goal":
            view = tree()
            assert "#composer-goal-budget" in view and "已完成" in view
            assert re.search(r"已用 [1-9][\d,]* / 25,000", view)
        if not readonly:
            calls = [x for x in records if x.get("type") in ("function_call", "custom_tool_call")]
            run_ids = {x["call_id"] for x in calls
                       if "k run main.k" in str(x.get("input", x.get("arguments")))}
            outputs = [str(x["output"]) for x in records
                       if x.get("call_id") in run_ids and "output" in x]
            assert any(re.search(rf"(?<![0-9-]){expected}(?![0-9])", x) for x in outputs), "missing K execution result"
        info = next(x["info"] for x in reversed(records) if x.get("type") == "token_count" and x.get("info"))
        print("usage", info["last_token_usage"], info.get("model_context_window"))
        wait_for(lambda: "#composer-context " in tree(), "context button")
        rpc("click", target="#composer-context")
        wait_for(lambda: "#composer-context-used " in tree(), "context details")
        view = tree()
        print("\n".join(line for line in view.splitlines() if "#composer-context-" in line))
        usage = info["last_token_usage"]
        counts = {
            "cachedInput": usage["cached_input_tokens"],
            "input": usage["input_tokens"] - usage["cached_input_tokens"],
            "reasoning": usage["reasoning_output_tokens"],
            "output": usage["output_tokens"] - usage["reasoning_output_tokens"],
        }
        for key, count in counts.items():
            if count:
                assert f'#composer-context-{key} "{count:,}"' in view, (key, count)
        assert f'{usage["total_tokens"]:,} / {info["model_context_window"]:,}' in view
        remaining = max(0, info["model_context_window"] - usage["total_tokens"])
        assert f'剩余 {remaining:,} 个词元' in view
        assert sum(counts.values()) == usage["total_tokens"]
        print("PASS", mode)
    finally:
        print("events", [x.get("type") for x in list(events(directory))[-10:]])
        print("\n".join(l for l in tree().splitlines() if "VERIFIED" in l or "25,000" in l), flush=True)

def history(directory, rpc, tree, wait_for, before, initial):
    box = 'role:textbox "消息"'
    prompts = [
        "/ask Read main.k and reply with just its numeric output. Do not delegate.",
        "/ask What number does main.k print? Reply with just the number. Do not delegate.",
    ]

    def completed():
        return [x for x in events(directory) if x.get("type") == "task_complete"]

    def draft(text):
        return rpc("node", data=True, target=box)["value"] == text

    for i, prompt in enumerate(prompts):
        rpc("type", text=prompt, target=box)
        wait_for(lambda: draft(prompt), "history prompt")
        rpc("key", keys="Enter")
        wait_for(lambda: len(completed()) == i + 1, "history turn completion", 180)
        answer = completed()[-1]["last_agent_message"]
        assert re.search(rf"(?<![0-9-]){before}(?![0-9])", answer), answer
        wait_for(lambda: 'button "停止"' not in tree() and draft(""), "settled composer")
        print("verified turn", i + 1, before, flush=True)
    unsent = "还没发送的草稿🌟"
    rpc("type", text=unsent, target=box)
    wait_for(lambda: draft(unsent), "unsent draft")
    for key, expected in [("ArrowUp", prompts[1]), ("ArrowUp", prompts[0]),
                          ("ArrowDown", prompts[1]), ("ArrowDown", unsent)]:
        rpc("key", keys=key)
        wait_for(lambda: draft(expected), key, 6)
        print("verified", key, expected, flush=True)
    assert (directory / "scratch/main.k").read_text() == initial
    assert len([x for x in events(directory) if x.get("type") == "task_started"]) == 2
    print("PASS history")
