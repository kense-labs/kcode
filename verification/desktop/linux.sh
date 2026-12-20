#!/bin/bash
# The Rust container sees read-only sources and the public Cargo cache, no home or credentials.
set -euo pipefail
cd "$(dirname "$0")/../.."
registry="${CARGO_HOME:-$HOME/.cargo}/registry"
docker run --rm --network none \
  -v "$PWD:/src:ro" \
  -v "$registry/cache:/usr/local/cargo/registry/cache:ro" \
  -v "$registry/index:/usr/local/cargo/registry/index:ro" \
  -w /src -e CARGO_PROFILE_TEST_DEBUG=0 -e CARGO_BUILD_JOBS=4 -e CARGO_TARGET_DIR=/tmp/target rust:1.95-slim-bookworm sh -ec '
    export RUSTUP_TOOLCHAIN=$(ls /usr/local/rustup/toolchains | head -1)
    rustc -Vv
    cargo test --offline --locked -p kcode-proto -p kcode-notify --lib
    cargo test --offline --locked -p kcode-harness --lib -- codex::subagents:: codex::tests::encoded_and_literal_commands_have_the_same_mode_and_restrictions
  '
