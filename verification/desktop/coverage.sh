#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dir=$(mktemp -d /tmp/kcode-cov.XXXXXX)
echo "$dir"
llvm="$(rustc --print sysroot)/lib/rustlib/$(rustc -vV|awk '/^host:/ {print $2}')/bin"
cat >"$dir/instrument" <<'WRAP'
#!/bin/bash
case " $* " in
  *" --crate-name kcode_harness "*|*" --crate-name kcode_proto "*|*" --crate-name codex "*) exec "$@" -C instrument-coverage ;;
  *) exec "$@" ;;
esac
WRAP
chmod +x "$dir/instrument"
export RUSTC_WORKSPACE_WRAPPER="$dir/instrument" LLVM_PROFILE_FILE="$dir/%m-%p.profraw"
cargo test --offline --locked -p kcode-harness --lib --test codex --no-run --message-format=json >"$dir/build.jsonl"
python3 - "$dir/build.jsonl" <<'PY' >"$dir/bin"
import json,sys
for line in open(sys.argv[1]):
    event=json.loads(line)
    if event.get('executable') and event["profile"]["test"]:
        print(event['target']['name'],event['executable'])
PY
lib=$(awk '$1=="kcode_harness"{print $2}' "$dir/bin")
integration=$(awk '$1=="codex"{print $2}' "$dir/bin")
"$lib" acp::normalize claude::normalize codex::normalize pi::normalize codex::tests:: codex::skill_discovery_tests::
"$integration"
LLVM_PROFILE_FILE="$dir/live-%m-%p.profraw" "$integration" --ignored live_goal_report_from_isolated_codex
"$llvm/llvm-profdata" merge -sparse "$dir"/*.profraw -o "$dir/merged"
"$llvm/llvm-cov" export "$integration" -object "$lib" -instr-profile="$dir/merged" crates/harness/src/codex/mod.rs crates/harness/src/codex/normalize.rs crates/harness/src/acp/normalize.rs crates/harness/src/pi/normalize.rs crates/harness/src/claude/normalize.rs crates/proto/src/agent.rs >"$dir/coverage.json"
base=${BASE:-6fedc39e01211cb5b46f53d4c2bb278e43bb40af}
"$llvm/llvm-profdata" merge -sparse "$dir"/live-*.profraw -o "$dir/live"
python3 verification/desktop/lines.py "$dir" "$llvm" "$base" live
python3 verification/desktop/lines.py "$dir" "$llvm" "$base" merged
