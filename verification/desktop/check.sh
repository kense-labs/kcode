#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
bash verification/desktop/prove.sh
cargo test -p kcode-engine --test e2e -- rpc_surface_over_in_memory_transport context_usage_settles_after_done_without_reopening_the_turn
cargo test -p kcode-engine --lib -- desktop_notify:: context_only_commits_reach_remote_watch_and_reconnect
cargo test -p kcode-doc --lib context_snapshot_survives_remote_import_restart_and_rebuild
cargo build --bin kcode-engine
(
  cd apps/zgx
  cargo build --bin kcode-zgx
  cargo test --bin kcode-zgx -- desktop_feature_scenarios minimap_navigates luau_stability_batch2 context_usage_publishes a_projects_header_renames_it removing_a_project_asks_first --test-threads=1 --nocapture
)
python3 verification/desktop/live.py
bash verification/desktop/coverage.sh
