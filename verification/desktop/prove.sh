#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
python3 context.py
python3 source.py
python3 models.py
python3 klang_capture.py
cargo test --offline --locked -p kcode-harness --lib -- codex::subagents::
cd ../../apps/zgx
cargo test --offline --locked --bin kcode-zgx -- desktop_bounded_ i18n_tests --test-threads=1 --nocapture
