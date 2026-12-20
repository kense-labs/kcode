#!/usr/bin/env bash
# Cross-compile and stage a Windows portable ZIP on an ARM64 Linux QEMU guest using cargo-xwin.
# Aligned with KStudio's qemu-win-stage architecture and KCode's package-windows.ps1 layout.
set -euo pipefail
target=$1 version=$2 run=$3 digest=$4
export PATH="$HOME/tools/bin:$HOME/.cargo/bin:/usr/lib/llvm-20/bin:$PATH"
export LUAU_CXXFLAGS=-DNDEBUG
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-3}"
export RUSTFLAGS="-C target-feature=+crt-static"
export RC="${RC:-/usr/lib/llvm-20/bin/llvm-rc}"
# Prefer the guest active toolchain that already has the *-pc-windows-msvc targets installed.
export RUSTUP_TOOLCHAIN="${RUSTUP_TOOLCHAIN:-$(rustup show active-toolchain | awk '{print $1}')}"

[[ $(uname -sm) == 'Linux aarch64' ]] || { echo "qemu-win-stage requires Linux aarch64 guest" >&2; exit 1; }
case "$target" in
  win32-x64)
    cpu=x86_64
    triple=x86_64-pc-windows-msvc
    pe_machine=0x8664
    ;;
  win32-arm64)
    cpu=aarch64
    triple=aarch64-pc-windows-msvc
    pe_machine=0xaa64
    ;;
  *)
    echo "Unsupported Windows stage target: $target" >&2
    exit 2
    ;;
esac

for tool in cargo cargo-xwin clang-cl lld-link llvm-readobj llvm-rc ninja python3 rsync 7z; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Missing required tool on cross guest: $tool" >&2; exit 1; }
done

# Translate cargo-xwin's MSVC-style `/imsvc` flags to `-isystem` when crates (e.g. ring on
# aarch64-pc-windows-msvc) invoke the GNU `clang` driver directly for assembly files.
shim_bin="$HOME/.cache/kcode-build/win-shims"
mkdir -p "$shim_bin"
cat >"$shim_bin/clang" <<'SHIM'
#!/usr/bin/env bash
args=()
for a in "$@"; do
  if [[ "$a" == "/imsvc" ]]; then
    args+=(-isystem)
  else
    args+=("$a")
  fi
done
exec /usr/lib/llvm-20/bin/clang "${args[@]}"
SHIM
cat >"$shim_bin/clang-cl" <<'SHIM'
#!/usr/bin/env bash
has_lower_s=0
for a in "$@"; do
  if [[ "$a" == *.s ]]; then has_lower_s=1; break; fi
done
if [[ $has_lower_s -eq 0 ]]; then
  exec /home/roylin/tools/bin/clang-cl "$@"
fi
# Lowercase .s files (e.g. psm's aarch_aapcs64.s) contain C preprocessor macros that
# clang-cl skips; assemble them via clang -x assembler-with-cpp with CFG_TARGET_OS_windows.
args=(-x assembler-with-cpp -DCFG_TARGET_OS_windows)
for a in "$@"; do
  case "$a" in
    -nologo|-MT|-MTd|-MD|-MDd|-Brepro|/nologo) continue ;;
    /imsvc) args+=(-isystem) ;;
    -D*|-I*|-U*|--target=*|-o|-c|--|-O*|-W*|-fuse-ld=*|/*|*.s|*.o|*) args+=("$a") ;;
  esac
done
exec /usr/lib/llvm-20/bin/clang "${args[@]}"
SHIM
chmod +x "$shim_bin/clang" "$shim_bin/clang-cl"
export PATH="$shim_bin:$PATH"

cd "$HOME"
echo "$digest  $run.tar.gz" | sha256sum -c -
rm -rf "$run"
mkdir "$run"
tar -xzf "$run.tar.gz" -C "$run"
rm -f "$run.tar.gz"
cd "$run"
[[ $(awk -F'"' '/^version = /{print $2;exit}' Cargo.toml) == "$version" ]] || {
  echo "Source snapshot version mismatch" >&2
  exit 1
}

cache="$HOME/.cache/kcode-build/$target"
mkdir -p "$cache/engine" "$cache/ui" dist-local

echo "[win-stage:$target] Building engine (kcode.exe) for $triple"
cargo xwin build --release --locked --target "$triple" --target-dir "$cache/engine" -p kcode --bin kcode

echo "[win-stage:$target] Building desktop UI (kcode-zgx.exe) for $triple"
(cd apps/zgx && KCODE_BETA_VERSION="$version" cargo xwin build --release --locked --target "$triple" --target-dir "$cache/ui" --features beta --bin kcode-zgx)

engine_exe="$cache/engine/$triple/release/kcode.exe"
ui_exe="$cache/ui/$triple/release/kcode-zgx.exe"
test -s "$engine_exe"
test -s "$ui_exe"

echo "[win-stage:$target] Inspecting PE headers and COFF imports"
python3 - "$pe_machine" "$ui_exe" "$engine_exe" <<'PY'
import struct, sys
want = int(sys.argv[1], 16)
for path in sys.argv[2:]:
    with open(path, "rb") as fh:
        data = fh.read(0x400)
    if len(data) < 0x40 or data[:2] != b"MZ":
        raise SystemExit(f"Not an MZ/PE binary: {path}")
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    if pe + 6 > len(data) or data[pe:pe+4] != b"PE\0\0":
        raise SystemExit(f"Missing PE header: {path}")
    machine = struct.unpack_from("<H", data, pe + 4)[0]
    if machine != want:
        raise SystemExit(f"PE arch mismatch for {path}: got 0x{machine:04x}, expected 0x{want:04x}")
    print(f"PE OK: {path} machine=0x{machine:04x}")
PY

report="dist-local/pe-report-$target.txt"
: >"$report"
for bin in "$ui_exe" "$engine_exe"; do
  echo "=== $bin ===" >>"$report"
  imports=$(llvm-readobj --coff-imports "$bin")
  printf '%s\n' "$imports" | grep -E 'Name:' >>"$report" || true
  if grep -Eiq 'Name: (vcruntime|msvcp)[0-9]' <<<"$imports"; then
    echo "Unexpected Visual C++ runtime DLL dependency in $bin" >&2
    exit 1
  fi
done

STAGING_MARKS='staging\.kcode\.sh|kcode-edge-staging|client_01KWD0E9SYPV2WE4QN9TP9DP0W'
for bin in "$ui_exe" "$engine_exe"; do
  if LC_ALL=C grep -aqE "$STAGING_MARKS" "$bin"; then
    echo "$bin carries staging's edge or sign-in client" >&2
    exit 1
  fi
done
! LC_ALL=C grep -aq "Luau was built with its asserts" "$ui_exe" || {
  echo "$ui_exe was built with Luau asserts" >&2
  exit 1
}
! LC_ALL=C grep -aqE 'VM[\\/]src[\\/]l[a-z]+\.cpp' "$engine_exe" || {
  echo "$engine_exe was built with Luau asserts" >&2
  exit 1
}
LC_ALL=C grep -aq "Local controller for coding agents" "$engine_exe" || {
  echo "$engine_exe predates the shared command line" >&2
  exit 1
}

base="kcode-$version-windows-$cpu"
stage="$PWD/stage/$base"
rm -rf "$stage"
mkdir -p "$stage/licenses/fonts" "$stage/beta/$version/engine"

cp "$ui_exe" "$stage/kcode.exe"
printf '{\n  "releases_url": ""\n}\n' >"$stage/kcode-update.json"
cp LICENSE THIRD_PARTY_NOTICES.md "$stage/"
cp assets/fonts/licenses/* "$stage/licenses/fonts/"
cp apps/zgx/fonts/*-OFL.txt "$stage/licenses/fonts/"
cp crates/voice/NOTICE.md "$stage/licenses/speech-models.txt"

cp "$engine_exe" "$stage/beta/$version/engine/kcode.exe"
klang_src="${KCODE_KLANG_BUNDLE_DIR:-}"
if [[ -z "$klang_src" && -f "$HOME/.cache/klang-bundles/$target/k.exe" ]]; then
  klang_src="$HOME/.cache/klang-bundles/$target"
fi
if [[ -n "$klang_src" && -f "$klang_src/k.exe" ]]; then
  mkdir -p "$stage/beta/$version/engine/klang"
  for item in k.exe stdlib tcclib native-runtime include pkg LICENSE LICENSE-APACHE NOTICE; do
    if [[ -e "$klang_src/$item" ]]; then
      rsync -aL --exclude '.DS_Store' "$klang_src/$item" "$stage/beta/$version/engine/klang/"
    fi
  done
  echo "[win-stage:$target] Bundled klang from $klang_src"
fi
rsync -a --exclude '.zgx/' --exclude '/tests/' --exclude '.lock' --exclude '.DS_Store' \
  apps/zgx/ui/ "$stage/beta/$version/ui/"
rsync -a --exclude '.*' \
  apps/zgx/plugins-builtin/ "$stage/beta/$version/plugins-builtin/"
for dir in "$stage/beta/$version/plugins-builtin/"*/; do
  cp apps/zgx/plugins-sdk/kcode.luau "$dir/kcode.luau"
done

python3 - "$stage/beta/$version" "$version" "dist-local/builtins-digest-$target.txt" <<'PY'
import hashlib, json, struct, sys
from pathlib import Path

root = Path(sys.argv[1])
version = sys.argv[2]
digest_out = Path(sys.argv[3])

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def collect(base: Path):
    items = []
    for p in base.rglob("*"):
        if p.is_symlink():
            raise SystemExit(f"Unexpected symlink: {p}")
        if p.is_file():
            items.append((p.relative_to(base).as_posix(), p))
    items.sort(key=lambda pair: pair[0])
    names = [rel for rel, _ in items]
    hashes = {rel: sha256(p) for rel, p in items}
    return names, hashes

engine_sha = sha256(root / "engine/kcode.exe")
ui_files, ui_sha = collect(root / "ui")

builtins = {}
builtins_sha = {}
plugins_dir = root / "plugins-builtin"
for pdir in sorted((p for p in plugins_dir.iterdir() if p.is_dir()), key=lambda p: p.name):
    pfiles, phashes = collect(pdir)
    builtins[pdir.name] = pfiles
    builtins_sha[pdir.name] = phashes

manifest = {
    "engine_version": version,
    "engine_sha256": engine_sha,
    "ui": ui_files,
    "ui_sha256": ui_sha,
    "builtins": builtins,
    "builtins_sha256": builtins_sha,
}
(root / "package-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")

h = hashlib.sha256()
h.update(b"kcode-builtins-v1\n")
for plugin_id in sorted(builtins_sha.keys(), key=lambda s: s.encode("utf-8")):
    files = builtins_sha[plugin_id]
    pid_b = plugin_id.encode("utf-8")
    for rel_path in sorted(files.keys(), key=lambda s: s.encode("utf-8")):
        rel_b = rel_path.encode("utf-8")
        dig_b = str(files[rel_path]).lower().encode("utf-8")
        h.update(struct.pack("<Q", len(pid_b)))
        h.update(pid_b)
        h.update(struct.pack("<Q", len(rel_b)))
        h.update(rel_b)
        h.update(struct.pack("<Q", len(dig_b)))
        h.update(dig_b)
digest_out.write_text(h.hexdigest() + "\n", encoding="utf-8")
print(f"Manifest written: {len(ui_files)} ui files, {len(builtins)} builtins, builtins_digest={h.hexdigest()}")
PY

zip_path="$PWD/dist-local/$base.zip"
rm -f "$zip_path"
(cd "$stage" && 7z a -tzip -mx=7 -bso0 "$zip_path" ./*)
7z t "$zip_path" | tail -4

# Verify extracted ZIP matches package-manifest.json and checkout
mkdir -p verify-zip
7z x -bso0 -o"$PWD/verify-zip" "$zip_path"
python3 - "$PWD/verify-zip/beta/$version" "$PWD/apps/zgx" <<'PY'
import hashlib, json, sys
from pathlib import Path

resources = Path(sys.argv[1])
checkout = Path(sys.argv[2])
manifest = json.loads((resources / "package-manifest.json").read_bytes())

def files(root: Path):
    out = {}
    for f in root.rglob("*"):
        if f.is_symlink():
            raise SystemExit(f"Unexpected symlink {f}")
        if f.is_file():
            out[f.relative_to(root).as_posix()] = f
    return out

def digest(f: Path) -> str:
    return hashlib.sha256(f.read_bytes()).hexdigest()

assert digest(resources / "engine/kcode.exe") == manifest["engine_sha256"], "engine sha mismatch"
ui_actual = files(resources / "ui")
ui_src = {k: v for k, v in files(checkout / "ui").items()
          if not k.startswith("tests/") and ".zgx" not in Path(k).parts and v.name not in (".DS_Store", ".lock")}
assert set(ui_actual) == set(manifest["ui"]) == set(manifest["ui_sha256"]) == set(ui_src)
for k, f in ui_actual.items():
    assert digest(f) == manifest["ui_sha256"][k] == digest(ui_src[k]), f"ui mismatch {k}"

plugins_dir = resources / "plugins-builtin"
expected_plugins = {p.name for p in (checkout / "plugins-builtin").iterdir() if p.is_dir() and not p.name.startswith(".")}
assert {p.name for p in plugins_dir.iterdir() if p.is_dir()} == set(manifest["builtins"]) == expected_plugins
total = len(ui_actual)
for name in sorted(expected_plugins):
    p_actual = files(plugins_dir / name)
    p_src = {k: v for k, v in files(checkout / "plugins-builtin" / name).items()
             if not any(part.startswith(".") for part in Path(k).parts)}
    p_src["kcode.luau"] = checkout / "plugins-sdk/kcode.luau"
    assert set(p_actual) == set(manifest["builtins"][name]) == set(manifest["builtins_sha256"][name]) == set(p_src)
    for k, f in p_actual.items():
        assert digest(f) == manifest["builtins_sha256"][name][k] == digest(p_src[k]), f"plugin mismatch {name}/{k}"
    total += len(p_actual)
print(f"Verified extracted Windows ZIP: {total} resource files across ui and {len(expected_plugins)} built-in plugins")
PY
rm -rf verify-zip stage

cd dist-local
sha256sum "$base.zip" >"SHA256SUMS-$target.txt"
echo "[win-stage:$target] Done: $base.zip"
