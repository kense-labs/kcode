#!/usr/bin/env bash
# Executed via SSH in the prepared Linux or Git Bash guest.
set -euo pipefail
target=$1 version=$2 run=$3 digest=$4 mode=$5
export PATH="$HOME/tools/bin:$HOME/.cargo/bin:$PATH"
export LUAU_CXXFLAGS=-DNDEBUG CARGO_BUILD_JOBS=3
case "$target:$mode:$(uname -sm)" in
  linux-arm64:*:Linux\ aarch64) cpu=aarch64 ;;
  linux-x64:cross:Linux\ aarch64) cpu=x86_64 ;;
  linux-x64:*:Linux\ x86_64) cpu=x86_64 ;;
  win32-*:native:MINGW*|win32-*:native:MSYS*) cpu=$(rustc -vV | sed -n 's/^host: \([^-]*\)-pc-windows-msvc/\1/p')
    [[ $target:$cpu == win32-x64:x86_64 || $target:$cpu == win32-arm64:aarch64 ]] ;;
  *) echo "Wrong guest for $target ($mode)" >&2; exit 1 ;;
esac
if [[ $mode == cross ]]; then
  # Use the guest toolchain with the x86_64 standard library and prepared sysroot.
  export RUSTUP_TOOLCHAIN=$(rustup show active-toolchain | awk '{print $1}')
fi
cd "$HOME"
echo "$digest  $run.tar.gz" | sha256sum -c -
mkdir "$run"
tar -xzf "$run.tar.gz" -C "$run"
rm "$run.tar.gz"
cd "$run"
[[ $(awk -F'"' '/^version = /{print $2;exit}' Cargo.toml) == "$version" ]]
mkdir dist-local
if [[ $target == linux-* ]]; then
  cache="$HOME/.cache/kcode-build/$target"
  triple="$cpu-unknown-linux-gnu"
  if [[ $mode == cross ]]; then
    test -d "$HOME/sysroot/usr/lib/x86_64-linux-gnu"
    command -v x64cc x64cxx
    export PKG_CONFIG_SYSROOT_DIR_x86_64_unknown_linux_gnu="$HOME/sysroot"
    export PKG_CONFIG_LIBDIR_x86_64_unknown_linux_gnu="$HOME/sysroot/usr/lib/x86_64-linux-gnu/pkgconfig:$HOME/sysroot/usr/share/pkgconfig"
    export PKG_CONFIG_ALLOW_CROSS_x86_64_unknown_linux_gnu=1
    export CC_x86_64_unknown_linux_gnu=x64cc CXX_x86_64_unknown_linux_gnu=x64cxx
    export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER=x64cc AR_x86_64_unknown_linux_gnu=ar
  fi
  if [[ $mode == stage ]]; then
    tar -xzf "$HOME/$run-bin.tar.gz" -C dist-local
    rm "$HOME/$run-bin.tar.gz"
  else
    args=(--release --locked --target "$triple")
    cargo build "${args[@]}" --target-dir "$cache/engine" --bin kcode-engine
    (cd apps/zgx && KCODE_BETA_VERSION="$version" cargo build "${args[@]}" --target-dir "$cache/ui" --features beta --bin kcode-zgx)
    cp "$cache/engine/$triple/release/kcode-engine" "$cache/ui/$triple/release/kcode-zgx" dist-local/
    if [[ $mode == cross ]]; then
      tar -czf "$HOME/$run-bin.tar.gz" -C dist-local kcode-engine kcode-zgx
      exit
    fi
  fi
  export ZGX_ENGINE="$PWD/dist-local/kcode-engine" ZGX_BIN="$PWD/dist-local/kcode-zgx" ZGX_VERSION="$version"
  if [[ -z "${KCODE_KLANG_BUNDLE_DIR:-}" && -x "$HOME/.cache/klang-bundles/$target/k" ]]; then
    export KCODE_KLANG_BUNDLE_DIR="$HOME/.cache/klang-bundles/$target"
  fi
  [[ $("$ZGX_ENGINE" --version) == "kcode-engine $version" ]]
  bash scripts/package-linux.sh >package.log || { tail -30 package.log; exit 1; }
  base="kcode-$version-linux-$cpu"
  mkdir smoke
  tar -xzf "target/package/$base.tar.gz" -C smoke
  "smoke/$base/kcode" --verify-package
  [[ $("smoke/$base/kcode" --version) == "kcode $version" ]]
  cmp "$ZGX_ENGINE" "smoke/$base/kcode-engine"
  cmp "$ZGX_BIN" "smoke/$base/kcode"
  mv "target/package/$base.tar.gz" dist-local/
  files=("$base.tar.gz")
else
  cargo build --release --locked -p kcode --bin kcode
  pwsh -NoProfile -File scripts/package-windows.ps1 -ZgxVersion "$version" -ZgxEngine target/release/kcode.exe
  base="kcode-$version-windows-$cpu"
  "target/package/$base/kcode.exe" --verify-package
  pwsh -NoProfile -File scripts/test-windows-installer.ps1 -Setup "target/package/$base-setup.exe" -LocalCandidate -Force
  files=("$base.zip" "$base-setup.exe")
  for f in "${files[@]}"; do cp "target/package/$f" dist-local/; done
fi
cd dist-local
sha256sum "${files[@]}" >"SHA256SUMS-$target.txt"
