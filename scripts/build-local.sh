#!/usr/bin/env bash
# Unified local kact entry point for all 6 KCode platform targets, preflight checks,
# status reporting, and full verification. Never pushes tags or publishes releases.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:/opt/homebrew/bin:$PATH"
runner=(kact workflow_dispatch -P self-hosted=-self-hosted --env-file /dev/null --secret-file /dev/null)

usage() {
  cat >&2 <<'USAGE'
Usage:
  build-local.sh doctor [--json]
  build-local.sh status [--json]
  build-local.sh verify [--allow-partial] [target...]
  build-local.sh all
  build-local.sh macos [candidate|signed|verify] [run-name]
  build-local.sh darwin-arm64|darwin-x64 [candidate|signed|verify] [run-name]
  build-local.sh linux
  build-local.sh windows
  build-local.sh linux-arm64|linux-x64|win32-arm64|win32-x64 GUEST [CROSS_GUEST | collect RUN_NAME]
USAGE
  exit 2
}

run_qemu_target() {
  local target=$1 guest=$2 third=${3:-} fourth=${4:-}
  local job=("${runner[@]}" -W scripts/kact-qemu.yml --env "KCODE_TARGET=$target" --env "KCODE_GUEST=$guest")
  if [[ -n ${KCODE_WIN_STAGE:-} ]]; then
    job+=(--env "KCODE_WIN_STAGE=$KCODE_WIN_STAGE")
  fi
  if [[ -n ${KCODE_WIN_FROM_STAGE:-} ]]; then
    job+=(--env "KCODE_WIN_FROM_STAGE=$KCODE_WIN_FROM_STAGE")
  fi
  if [[ $third == collect ]]; then
    job+=(--env "KCODE_COLLECT=${fourth:?Expected previous run directory name}")
  elif [[ -n $third ]]; then
    job+=(--env "KCODE_CROSS_GUEST=$third")
  fi
  "${job[@]}"
}

run_macos_target() {
  local target=$1 task=${2:-candidate} run_name=${3:-}
  if [[ $target == macos ]]; then target=both; fi
  local job=("${runner[@]}" -W scripts/kact-macos.yml --env "KCODE_TARGET=$target" --env "KCODE_TASK=$task")
  if [[ $task == signed ]]; then
    job+=(--env "NOTARY_PROFILE=${NOTARY_PROFILE:?Supply the Keychain profile}")
  fi
  if [[ -n $run_name ]]; then
    job+=(--env "KCODE_RUN=$run_name")
  fi
  "${job[@]}"
}

run_linux_all() {
  local arm_guest=${KCODE_LINUX_ARM64_GUEST:-krun-arm64}
  local x64_guest=${KCODE_LINUX_X64_GUEST:-krun-amd64}
  local failed=0
  run_qemu_target linux-arm64 "$arm_guest" || failed=1
  run_qemu_target linux-x64 "$x64_guest" "$arm_guest" || failed=1
  return "$failed"
}

run_windows_all() {
  local cross_guest=${KCODE_WIN_CROSS_GUEST:-krun-arm64}
  local x64_guest=${KCODE_WIN_X64_GUEST:-win-x64}
  local arm_guest=${KCODE_WIN_ARM64_GUEST:-win-arm64}
  local failed=0
  if [[ ${KCODE_WIN_STAGE:-} == 1 ]]; then
    run_qemu_target win32-x64 "$cross_guest" || failed=1
    run_qemu_target win32-arm64 "$cross_guest" || failed=1
  else
    run_qemu_target win32-x64 "$x64_guest" "$cross_guest" || failed=1
    run_qemu_target win32-arm64 "$arm_guest" "$cross_guest" || failed=1
  fi
  return "$failed"
}

case ${1:-macos} in
  doctor)
    shift
    exec python3 scripts/build-report.py doctor "$@"
    ;;
  status)
    shift
    exec python3 scripts/build-report.py status "$@"
    ;;
  verify)
    shift
    exec python3 scripts/build-report.py verify "$@"
    ;;
  macos|darwin-arm64|darwin-x64)
    run_macos_target "${1:-macos}" "${2:-candidate}" "${3:-}"
    ;;
  linux)
    run_linux_all
    ;;
  windows)
    run_windows_all
    ;;
  all)
    python3 scripts/build-report.py doctor
    failed=0
    run_macos_target macos "${KCODE_TASK:-candidate}" || failed=1
    run_linux_all || failed=1
    run_windows_all || failed=1
    python3 scripts/build-report.py verify || failed=1
    if [[ $failed -ne 0 ]]; then
      echo "One or more platform builds failed; see target/dist-*/build-report.json" >&2
      exit 1
    fi
    ;;
  linux-arm64|linux-x64|win32-arm64|win32-x64)
    run_qemu_target "$1" "${2:?Expected local SSH alias}" "${3:-}" "${4:-}"
    ;;
  -h|--help|help)
    usage
    ;;
  *)
    usage
    ;;
esac
