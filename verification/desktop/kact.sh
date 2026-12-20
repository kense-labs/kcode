#!/usr/bin/env bash
# Run workflow rejection tests through the installed runner without contacting a guest.
set -euo pipefail
cd "$(dirname "$0")/../.."
for script in scripts/{macos-release,build-local,package-zgx-macos,package-linux,qemu-package,qemu-guest,qemu-win-stage,zig-macos-x64}.sh; do
  bash -n "$script"
done
python3 -m py_compile scripts/build-report.py verification/desktop/build_props.py verification/desktop/e2e_package.py verification/desktop/e2e_features.py verification/desktop/models.py
log=$(mktemp)
trap 'rm -f "$log"' EXIT
reject() {
  local expected=$1
  shift
  if bash scripts/build-local.sh "$@" >"$log" 2>&1 || ! grep -Fq "$expected" "$log"; then
    cat "$log" >&2
    exit 1
  fi
  echo "Rejected $*"
}
reject 'Expected SSH alias' linux-arm64 '-bad'
reject '127.0.0.1' linux-x64 external.invalid
reject '127.0.0.1' win32-x64 external.invalid
reject '127.0.0.1' win32-arm64 external.invalid
reject 'Cross builds require' linux-arm64 127.0.0.1 127.0.0.1
reject 'Cross builds require' linux-x64 127.0.0.1 127.0.0.1
reject 'Cross builds require' win32-x64 127.0.0.1 127.0.0.1
reject 'Cross builds require' win32-arm64 127.0.0.1 127.0.0.1
reject 'Expected candidate, signed or verify' macos publish
reject 'No run' macos verify candidate.missing
reject 'Invalid run name' linux-arm64 127.0.0.1 collect ../foo
reject 'Invalid run name' linux-x64 127.0.0.1 collect linux-arm64.ABCDEF12
if KCODE_WIN_STAGE=1 bash scripts/build-local.sh linux-x64 127.0.0.1 >"$log" 2>&1 || ! grep -Fq 'KCODE_WIN_STAGE=1 requires' "$log"; then
  cat "$log" >&2
  exit 1
fi
echo "Rejected KCODE_WIN_STAGE=1 linux-x64"
if KCODE_WIN_STAGE=1 bash scripts/build-local.sh win32-x64 127.0.0.1 127.0.0.1 >"$log" 2>&1 || ! grep -Fq 'does not take a separate cross guest' "$log"; then
  cat "$log" >&2
  exit 1
fi
echo "Rejected KCODE_WIN_STAGE=1 win32-x64 with cross guest"
python3 verification/desktop/build_props.py
if command -v z3 >/dev/null 2>&1; then
  python3 verification/desktop/models.py
fi
