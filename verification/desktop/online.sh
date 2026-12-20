#!/bin/bash
# Runs paid model turns through the desktop application, serially in fresh projects.
set -euo pipefail
if (( $# > 1 )); then echo "Usage: $0 [KCode.app]" >&2; exit 2; fi
bundle=""
if (( $# )); then bundle=$(cd "$1" && pwd -P); fi
cd "$(dirname "$0")/../.."
k --version
codex login status
if [[ -z "$bundle" ]]; then cargo build --locked --bin kcode-engine; fi
(cd apps/zgx && cargo build --locked --bin kcode-zgx)
for mode in ask-chip ask debug goal plan history; do
  if [[ -n "$bundle" ]]; then
    python3 -Bu verification/desktop/live.py --task "$mode" --signed-app "$bundle"
  else
    python3 -Bu verification/desktop/live.py --task "$mode"
  fi
done
