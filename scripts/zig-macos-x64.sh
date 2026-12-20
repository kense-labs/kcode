#!/usr/bin/env bash
# zgx-ghostty-sys invokes Zig for the host even when Cargo targets Intel.
set -euo pipefail
if [[ ${1:-} == build ]]; then set -- "$@" -Dtarget=x86_64-macos.13.0.0 -Dcpu=baseline; fi
exec "${KCODE_ZIG:-zig}" "$@"
