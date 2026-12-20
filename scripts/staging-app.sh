#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
unset KCODE_APP KCODE_ORIGIN KCODE_MANAGED_ENGINE KCODE_DATA_DIR KCODE_IPC_PORT \
  KCODE_EDGE_URL KCODE_WORKOS_CLIENT_ID KCODE_CALLBACK_PORT KCODE_IPC_TOKEN KCODE_IPC_TOKEN_FILE

(cd "$ROOT" && LUAU_CXXFLAGS=-DNDEBUG cargo build --release -p kcode --bin kcode-engine)
cd "$ROOT/apps/zgx"
KCODE_ZGX_ENGINE_BIN="$ROOT/target/release/kcode-engine" exec cargo run --release -- "${@:-main}"
