#!/usr/bin/env bash
# Prepare a FAT32 transfer disk for a local Windows QEMU guest (when SSH is unavailable,
# e.g. Windows 11 ARM64 with usb-net), or collect the verified installer after detaching it.
# Aligned with KStudio's port/tools/windows/qemu-media.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/bin:$PATH"

action=${1:?prepare or collect}
target=${2:?win32-arm64 or win32-x64}
disk=${3:?absolute path to a detached raw disk}
stage=${4:?path to verified qemu-package stage directory}

[[ $disk == /* ]] || { echo "Disk path must be absolute" >&2; exit 2; }
case "$target" in
  win32-arm64) cpu=aarch64 ;;
  win32-x64) cpu=x86_64 ;;
  *) echo "Unsupported target: $target" >&2; exit 2 ;;
esac

version=$(awk -F'"' '/^version = /{print $2;exit}' Cargo.toml)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
zip="kcode-$version-windows-$cpu.zip"
exe="kcode-$version-windows-$cpu-setup.exe"
sums="SHA256SUMS-$target.txt"

for tool in mformat mcopy mtype python3; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Missing required tool: $tool (brew install mtools)" >&2; exit 1; }
done

volume="$disk@@1M"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

case "$action" in
  prepare)
    (cd "$stage" && shasum -a 256 "$zip" | cmp - "$sums")
    zip_sha=$(awk '{print $1}' "$stage/$sums")
    rm -f "$disk"
    python3 - "$disk" <<'PY'
import struct, sys
sectors = 1024 * 2048  # 1 GiB FAT32 partition starting at 1 MiB
with open(sys.argv[1], 'xb') as f:
    f.truncate(sectors * 512)
    f.seek(446)
    f.write(struct.pack('<B3sB3sII', 0, b'\x20\x21\x00', 12, b'\xfe\xff\xff', 2048, sectors - 2048))
    f.seek(510)
    f.write(b'\x55\xaa')
PY
    mformat -i "$volume" -F -v KBUILD ::
    printf 'target=%s\nversion=%s\ncpu=%s\nzip=%s\nzip_sha256=%s\n' \
      "$target" "$version" "$cpu" "$zip" "$zip_sha" >"$tmp/job.txt"
    mcopy -i "$volume" "$stage/$zip" "::$zip"
    mcopy -i "$volume" "$tmp/job.txt" ::job.txt
    mcopy -i "$volume" dist/windows/kcode.iss ::kcode.iss
    mcopy -i "$volume" dist/windows/kcode.ico ::kcode.ico
    mcopy -i "$volume" scripts/qemu-windows-guest.ps1 ::guest.ps1
    mcopy -i "$volume" scripts/test-windows-installer.ps1 ::test.ps1
    mcopy -i "$volume" scripts/qemu-win-media-run.ps1 ::pkg.ps1
    echo "Prepared FAT32 media $disk for $target ($zip)"
    ;;
  collect)
    digest=$(mtype -i "$volume" ::passed.txt | tr -d '\r\n' | tr 'A-F' 'a-f')
    [[ $digest =~ ^[0-9a-f]{64}$ ]] || { echo "Invalid or missing passed.txt on $disk" >&2; exit 1; }
    mcopy -i "$volume" "::$exe" "$tmp/$exe"
    mcopy -i "$volume" "::build.log" "$tmp/windows-verify.log" 2>/dev/null || true
    (cd "$tmp" && echo "$digest  $exe" | shasum -a 256 -c -)
    test ! -e "$stage/$exe"
    mv "$tmp/$exe" "$stage/"
    if [[ -f "$tmp/windows-verify.log" ]]; then
      mv "$tmp/windows-verify.log" "$stage/windows-verify.log"
    fi
    (cd "$stage" && shasum -a 256 "$zip" "$exe" >"$sums")
    if [[ -f "$stage/build.txt" ]]; then
      sed -i '' 's/^win_stage=1$/win_stage=0/' "$stage/build.txt" 2>/dev/null || true
      printf 'installer_verified_at=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$stage/build.txt"
    fi
    echo "Collected and verified $stage/$exe ($digest)"
    ;;
  *)
    echo "Usage: qemu-win-media.sh prepare|collect win32-arm64|win32-x64 /abs/disk.raw /path/to/stage" >&2
    exit 2
    ;;
esac
