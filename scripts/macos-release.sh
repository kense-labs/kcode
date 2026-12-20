#!/usr/bin/env bash
# Local-only macOS build. Signing is explicit and never publishes.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:/opt/homebrew/bin:$PATH"
mode=${1:-candidate}
version=$(awk -F'"' '/^version = /{print $2;exit}' Cargo.toml)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $(uname -s) == Darwin ]]
root="$PWD/target/macos-$version"
mkdir -p "$root"
case ${KCODE_TARGET:-both} in
  both) cpus=(arm64 x86_64) ;;
  darwin-arm64) cpus=(arm64) ;;
  darwin-x64) cpus=(x86_64) ;;
  *) echo 'Expected both, darwin-arm64 or darwin-x64' >&2; exit 2 ;;
esac
unset NOTARY_KEY_PATH NOTARY_KEY_ID NOTARY_ISSUER_ID CARGO_TARGET_DIR CARGO_BUILD_TARGET
case $mode in
  candidate) unset CODESIGN_IDENTITY NOTARY_PROFILE ;;
  signed)
    [[ -z $(git status --porcelain) ]] || { echo 'Signing requires a clean checkout' >&2; exit 2; }
    : "${NOTARY_PROFILE:?Supply the Keychain profile name}"
    export CODESIGN_IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application:/ {print $2}')}"
    [[ $CODESIGN_IDENTITY == 'Developer ID Application: '* && $CODESIGN_IDENTITY != *$'\n'* ]]
    xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null ;;
  verify)
    name=${KCODE_RUN:-signed}
    [[ $name == signed || $name =~ ^(signed|candidate)\.[a-zA-Z0-9]+$ ]] || exit 2
    run="$root/$name"
    [[ -d "$run" ]] || { echo "No run $name" >&2; exit 2; } ;;
  *) echo 'Expected candidate, signed or verify' >&2; exit 2 ;;
esac
if [[ $mode != verify ]]; then
  run=$(mktemp -d "$root/$mode.XXXXXXXX")
  started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  start_epoch=$(date +%s)
  dirty=0
  if [[ -n $(git status --porcelain) ]]; then dirty=1; fi
  echo "Building $run"
  git rev-parse HEAD >"$run/commit"
  signing_status=adhoc
  notarization_status=not_notarized
  if [[ $mode == signed ]]; then
    signing_status=developer_id
    notarization_status=notarized_stapled
  fi
  printf 'version=%s\nmode=%s\ntarget=%s\ncommit=%s\ndirty=%s\nstarted_at=%s\nsigning=%s\nnotarization=%s\n' \
    "$version" "$mode" "${KCODE_TARGET:-both}" "$(git rev-parse HEAD)" "$dirty" "$started_at" "$signing_status" "$notarization_status" >"$run/build.txt"
fi
verify() (
  cd "$run"
  shasum -a 256 "$base.dmg" "$base-app.tar.gz" | cmp - "SHA256SUMS-$target.txt"
  tmp=$(mktemp -d)
  volume=""
  cleanup_verify() {
    if [[ -n "$volume" && -d "$volume" ]]; then
      hdiutil detach "$volume" >/dev/null 2>&1 || { sleep 3; hdiutil detach "$volume" >/dev/null 2>&1 || hdiutil detach -force "$volume" >/dev/null 2>&1 || true; }
      rmdir "$volume" 2>/dev/null || true
    fi
    rm -rf "$tmp"
  }
  trap cleanup_verify EXIT
  tar -xzf "$base-app.tar.gz" -C "$tmp"
  app="$tmp/KCode.app"
  codesign --verify --deep --strict "$app"
  for bin in kcode "KCode Engine"; do
    [[ $(lipo -archs "$app/Contents/MacOS/$bin") == "$cpu" ]]
  done
  [[ $("$app/Contents/MacOS/kcode" --version) == "kcode $version" ]]
  [[ $("$app/Contents/MacOS/KCode Engine" --version) == "kcode-engine $version" ]]
  "$app/Contents/MacOS/kcode" --verify-package
  cd "$repo"
  if [[ ${run##*/} == candidate.* ]]; then
    python3 verification/desktop/manifest.py "$app/Contents/Resources" --checkout apps/zgx
    hdiutil verify "$run/$base.dmg" >/dev/null
    volume=$(mktemp -d)
    hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$volume" "$run/$base.dmg" >/dev/null
    [[ $(readlink "$volume/Applications") == /Applications ]]
    diff -qr "$app" "$volume/KCode.app"
    hdiutil detach "$volume" >/dev/null || { sleep 3; hdiutil detach "$volume" >/dev/null || hdiutil detach -force "$volume" >/dev/null; }
    rmdir "$volume" 2>/dev/null || true
    volume=""
  else
    STAGED_APP="$app" bash verification/desktop/package-macos.sh "$run/$base.dmg" --checkout apps/zgx
  fi
)
repo=$PWD
for cpu in "${cpus[@]}"; do
  target=darwin-arm64
  if [[ $cpu == x86_64 ]]; then target=darwin-x64; fi
  base="kcode-$version-macos-$cpu"
  if [[ $mode != verify ]]; then
    extra=()
    subdir=release
    if [[ $cpu != "$(uname -m)" ]]; then
      [[ $cpu == x86_64 ]] || { echo 'Use Apple Silicon for arm64' >&2; exit 2; }
      arch -x86_64 /usr/bin/true
      extra=(--target x86_64-apple-darwin)
      subdir=x86_64-apple-darwin/release
      export KCODE_ZIG="${ZIG:-$(command -v zig)}"
      if [[ -z ${ZIG:-} && -x /opt/homebrew/opt/zig@0.16/bin/zig ]]; then
        KCODE_ZIG=/opt/homebrew/opt/zig@0.16/bin/zig
      fi
      export ZIG="$PWD/scripts/zig-macos-x64.sh"
      export ZGX_GHOSTTY_CACHE="${ZGX_GHOSTTY_CACHE:-$HOME/Library/Caches/zgx-ghostty}-x86_64"
    fi
    export LUAU_CXXFLAGS=-DNDEBUG
    echo "Building $target"
    cargo build --release --locked --bin kcode-engine ${extra[@]+"${extra[@]}"}
    (cd apps/zgx && KCODE_BETA_VERSION="$version" cargo build --release --locked --features beta --bin kcode-zgx ${extra[@]+"${extra[@]}"})
    tag="${run##*/}-$cpu"
    tag=${tag//./-}
    klang_dir="${KCODE_KLANG_BUNDLE_DIR:-}"
    if [[ -z "$klang_dir" && -x "$HOME/.cache/klang-bundles/$target/k" ]]; then
      klang_dir="$HOME/.cache/klang-bundles/$target"
    fi
    ZGX_PACKAGE_TAG="$tag" ZGX_DMG=1 ZGX_ARCH="$cpu" ZGX_VERSION="$version" \
      KCODE_KLANG_BUNDLE_DIR="$klang_dir" \
      ZGX_ENGINE="$PWD/target/$subdir/kcode-engine" ZGX_BIN="$PWD/apps/zgx/target/$subdir/kcode-zgx" \
      bash scripts/package-zgx-macos.sh
    cp "target/package-zgx/$tag/$base.dmg" "target/package-zgx/$tag/$base-app.tar.gz" "$run/"
    (cd "$run" && shasum -a 256 "$base.dmg" "$base-app.tar.gz" >"SHA256SUMS-$target.txt")
  fi
  verify
done
if [[ $mode != verify ]]; then
  end_epoch=$(date +%s)
  printf 'finished_at=%s\nduration_seconds=%d\nstatus=verified\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$((end_epoch - start_epoch))" >>"$run/build.txt"
fi
if [[ $mode == signed && ${#cpus[@]} == 2 ]]; then
  ln -s "${run##*/}" "$run-link"
  mv -fh "$run-link" "$root/signed"
fi
echo "Verified $run"
