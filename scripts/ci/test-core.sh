#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

skip=" codex_availability windows_native managed_install muse_account_live pi_live omp_live real_acp_lifecycle real_quiet_survey coordinator "
tests=()
for f in crates/harness/tests/*.rs crates/preview/tests/*.rs crates/doc/tests/*.rs; do
  name="$(basename "$f" .rs)"
  [[ "$skip" == *" $name "* ]] || tests+=(--test "$name")
done
for t in misc geometry session_publication restart_resume side_chats message_queue voice_runtime device_routing device_room plugin_services restart_hook; do
  tests+=(--test "$t")
done

exec cargo nextest run --config-file scripts/ci/nextest.toml --locked --no-fail-fast \
  -p kcode-harness -p kcode-engine -p kcode-sync -p kcode-update -p kcode-doc -p kcode-preview \
  -p kcode-mcp -p kcode-proto -p kcode-rpc -p kcode-orb -p kcode-voice-session -p kcode-voice-media \
  -p kcode-cli -p kcode-launch -p kcode-notify -p kcode-voice \
  --features kcode-harness/native-fixture \
  --lib --bins "${tests[@]}" \
  -E 'not ((package(kcode-proto) & not test(voice)) | (package(kcode-rpc) & kind(lib)))' "$@"
