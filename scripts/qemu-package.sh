#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
target=${KCODE_TARGET:?set KCODE_TARGET}
guest=${KCODE_GUEST:?set KCODE_GUEST}
cross=${KCODE_CROSS_GUEST:-}
version=$(awk -F'"' '/^version = /{print $2;exit}' Cargo.toml)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
case $target in
  linux-arm64) files=("kcode-$version-linux-aarch64.tar.gz") ;;
  linux-x64) files=("kcode-$version-linux-x86_64.tar.gz") ;;
  win32-arm64|win32-x64)
    cpu=x86_64; if [[ $target == win32-arm64 ]]; then cpu=aarch64; fi
    if [[ ${KCODE_WIN_STAGE:-} == 1 ]]; then
      files=("kcode-$version-windows-$cpu.zip")
    else
      files=("kcode-$version-windows-$cpu.zip" "kcode-$version-windows-$cpu-setup.exe")
    fi ;;
  *) echo "Invalid KCODE_TARGET: $target" >&2; exit 2 ;;
esac
opts=(-o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=60 -o ServerAliveInterval=30 -o ServerAliveCountMax=20 -o ProxyCommand=none -o ProxyJump=none -o ClearAllForwardings=yes)
check_guest() {
  [[ $1 =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ ]] || { echo 'Expected SSH alias' >&2; exit 2; }
  [[ $(ssh -G "${opts[@]}" "$1" 2>/dev/null | awk '$1=="hostname"{print $2}') == 127.0.0.1 ]] ||
    { echo 'QEMU guests must resolve to 127.0.0.1' >&2; exit 2; }
}
check_guest "$guest"
if [[ ${KCODE_WIN_STAGE:-} == 1 ]]; then
  [[ $target == win32-x64 || $target == win32-arm64 ]] || { echo 'KCODE_WIN_STAGE=1 requires win32-x64 or win32-arm64' >&2; exit 2; }
  [[ -z $cross ]] || { echo 'KCODE_WIN_STAGE=1 does not take a separate cross guest' >&2; exit 2; }
fi
if [[ -n $cross ]]; then
  [[ ($target == linux-x64 || $target == win32-x64 || $target == win32-arm64) && $guest != "$cross" ]] ||
    { echo 'Cross builds require two distinct guests and linux-x64, win32-x64, or win32-arm64' >&2; exit 2; }
  check_guest "$cross"
fi
root="$PWD/target/qemu-$version"
mkdir -p "$root"
if [[ -n ${KCODE_COLLECT:-} ]]; then
  [[ $KCODE_COLLECT =~ ^[a-z0-9-]+\.[A-Za-z0-9]{8}$ && $KCODE_COLLECT == "$target".* ]] ||
    { echo "Invalid run name" >&2; exit 2; }
  out="$root/$KCODE_COLLECT"
  run="kcode-$KCODE_COLLECT"
  grep -Fxq "target=$target" "$out/build.txt"
  grep -Fxq "version=$version" "$out/build.txt"
  grep -Fxq "source_sha256=$(shasum -a 256 "$out/source.tar.gz" | awk '{print $1}')" "$out/build.txt"
else
  out=$(mktemp -d "$root/$target.XXXXXXXX")
  run="kcode-${out##*/}"
  started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  start_epoch=$(date +%s)
  echo "Building $run"
  # Include new source files for local candidates. Never send .git, build outputs or the home directory.
  git ls-files -z --cached --others --exclude-standard -- .cargo apps crates assets dist scripts Cargo.toml Cargo.lock rust-toolchain.toml LICENSE THIRD_PARTY_NOTICES.md README.md |
    COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata -czf "$out/source.tar.gz" --null -T -
  digest=$(shasum -a 256 "$out/source.tar.gz" | awk '{print $1}')
  dirty=0
  if [[ -n $(git status --porcelain) ]]; then dirty=1; fi
  printf 'version=%s\ntarget=%s\ncommit=%s\ndirty=%s\nstarted_at=%s\nguest=%s\ncross_guest=%s\nwin_stage=%s\nsource_sha256=%s\n' \
    "$version" "$target" "$(git rev-parse HEAD)" "$dirty" "$started_at" "$guest" "$cross" "${KCODE_WIN_STAGE:-0}" "$digest" >"$out/build.txt"
  build() {
    local host=$1 shell='bash -s'
    if [[ $target == win32-* && ${KCODE_WIN_STAGE:-} != 1 ]]; then shell='"C:\Program Files\Git\bin\bash.exe" -l -s'; fi
    scp "${opts[@]}" "$out/source.tar.gz" "$host:$run.tar.gz"
    ssh "${opts[@]}" "$host" "$shell -- $target $version $run $digest $2" <scripts/qemu-guest.sh
  }
  if [[ ${KCODE_WIN_STAGE:-} == 1 ]]; then
    scp "${opts[@]}" "$out/source.tar.gz" "$guest:$run.tar.gz"
    ssh "${opts[@]}" "$guest" "bash -s -- $target $version $run $digest" <scripts/qemu-win-stage.sh
  elif [[ -n ${KCODE_WIN_FROM_STAGE:-} && $target == win32-* ]]; then
    # Stage B only, consuming an already-verified local staged ZIP from KCODE_WIN_FROM_STAGE
    [[ $KCODE_WIN_FROM_STAGE =~ ^[a-z0-9-]+\.[A-Za-z0-9]{8}$ && $KCODE_WIN_FROM_STAGE == "$target".* ]] ||
      { echo "Invalid KCODE_WIN_FROM_STAGE run name" >&2; exit 2; }
    stage_src="$root/$KCODE_WIN_FROM_STAGE"
    zip_name="kcode-$version-windows-$cpu.zip"
    (cd "$stage_src" && shasum -a 256 "$zip_name" | cmp - "SHA256SUMS-$target.txt")
    zip_sha=$(awk '{print $1}' "$stage_src/SHA256SUMS-$target.txt")
    if [[ -f "$stage_src/pe-report-$target.txt" ]]; then cp "$stage_src/pe-report-$target.txt" "$out/"; fi
    win_work_rel="$run"
    win_home=$(ssh -n "${opts[@]}" "$guest" 'echo %USERPROFILE%' | tr -d '\r\n')
    win_work="${win_home}\\${win_work_rel}"
    ssh -n "${opts[@]}" "$guest" "mkdir ${win_work}\\dist\\windows ${win_work}\\scripts"
    scp "${opts[@]}" "$stage_src/$zip_name" "$guest:$win_work_rel/$zip_name"
    scp "${opts[@]}" dist/windows/kcode.iss dist/windows/kcode.ico "$guest:$win_work_rel/dist/windows/"
    scp "${opts[@]}" scripts/qemu-windows-guest.ps1 scripts/test-windows-installer.ps1 "$guest:$win_work_rel/scripts/"
    ssh -n "${opts[@]}" "$guest" "powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File ${win_work}\\scripts\\qemu-windows-guest.ps1 -Target $target -Version $version -ZipSha256 $zip_sha -WorkDir ${win_work}" 2>&1 | tee "$out/windows-verify.log"
    test "${PIPESTATUS[0]}" -eq 0
  elif [[ -n $cross && $target == win32-* ]]; then
    # Stage A: cross-compile + package portable ZIP on ARM64 Linux guest via cargo-xwin
    scp "${opts[@]}" "$out/source.tar.gz" "$cross:$run.tar.gz"
    ssh "${opts[@]}" "$cross" "bash -s -- $target $version $run $digest" <scripts/qemu-win-stage.sh
    stage_tmp=$(mktemp -d "$out/.stage.XXXXXXXX")
    zip_name="kcode-$version-windows-$cpu.zip"
    scp "${opts[@]}" "$cross:$run/dist-local/$zip_name" "$cross:$run/dist-local/SHA256SUMS-$target.txt" "$cross:$run/dist-local/pe-report-$target.txt" "$stage_tmp/"
    (cd "$stage_tmp" && shasum -a 256 "$zip_name" | cmp - "SHA256SUMS-$target.txt")
    zip_sha=$(awk '{print $1}' "$stage_tmp/SHA256SUMS-$target.txt")
    mv "$stage_tmp/pe-report-$target.txt" "$out/"
    # Stage B: transfer staged ZIP + Inno Setup + installer test scripts to native Windows QEMU guest
    win_work_rel="$run"
    win_home=$(ssh -n "${opts[@]}" "$guest" 'echo %USERPROFILE%' | tr -d '\r\n')
    win_work="${win_home}\\${win_work_rel}"
    ssh -n "${opts[@]}" "$guest" "mkdir ${win_work}\\dist\\windows ${win_work}\\scripts"
    scp "${opts[@]}" "$stage_tmp/$zip_name" "$guest:$win_work_rel/$zip_name"
    scp "${opts[@]}" dist/windows/kcode.iss dist/windows/kcode.ico "$guest:$win_work_rel/dist/windows/"
    scp "${opts[@]}" scripts/qemu-windows-guest.ps1 scripts/test-windows-installer.ps1 "$guest:$win_work_rel/scripts/"
    rm -rf "$stage_tmp"
    ssh -n "${opts[@]}" "$guest" "powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File ${win_work}\\scripts\\qemu-windows-guest.ps1 -Target $target -Version $version -ZipSha256 $zip_sha -WorkDir ${win_work}" 2>&1 | tee "$out/windows-verify.log"
    test "${PIPESTATUS[0]}" -eq 0
  elif [[ -n $cross ]]; then
    build "$cross" cross
    scp "${opts[@]}" "$cross:$run-bin.tar.gz" "$out/bin.tar.gz"
    scp "${opts[@]}" "$out/bin.tar.gz" "$guest:$run-bin.tar.gz"
    build "$guest" stage
  else
    build "$guest" native
  fi
fi
incoming=$(mktemp -d "$out/.incoming.XXXXXXXX")
cd "$incoming"
for name in "${files[@]}" "SHA256SUMS-$target.txt"; do
  scp "${opts[@]}" "$guest:$run/dist-local/$name" "$name"
  test -s "$name"
done
shasum -a 256 "${files[@]}" | cmp - "SHA256SUMS-$target.txt"
mv "${files[@]}" "SHA256SUMS-$target.txt" "$out/"
if [[ ${KCODE_WIN_STAGE:-} == 1 ]]; then
  scp "${opts[@]}" "$guest:$run/dist-local/pe-report-$target.txt" "$out/" 2>/dev/null || true
fi
if [[ -n ${start_epoch:-} ]]; then
  end_epoch=$(date +%s)
  printf 'finished_at=%s\nduration_seconds=%d\nstatus=verified\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$((end_epoch - start_epoch))" >>"$out/build.txt"
fi
cd "$out"
rmdir "$incoming"
echo "Verified $out"
