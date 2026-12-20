#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
python3 context.py
python3 source.py
python3 models.py
cargo test -p kcode-harness --lib -- codex::subagents::
cd ../../apps/zgx
cargo test --bin kcode-zgx -- desktop_bounded_ i18n_tests --test-threads=1 --nocapture
