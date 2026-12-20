"""Check every bundled UI and plug-in resource against the manifest and optionally the checkout."""
import argparse
import hashlib
import json
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("resources", type=Path)
parser.add_argument("--checkout", type=Path)
args = parser.parse_args()
manifest = json.loads((args.resources / "package-manifest.json").read_bytes())


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def files(root):
    for file in root.rglob("*"):
        require(not file.is_symlink(), f"Unexpected symlink {file}")
        if file.is_file():
            yield file.relative_to(root).as_posix(), file


def digest(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


def validate(root, names, hashes, source):
    actual = dict(files(root))
    require(len(names) == len(set(names)), f"Duplicate file in {root}")
    require(set(actual) == set(hashes) == set(names), f"Manifest mismatch in {root}")
    if source is not None:
        require(actual.keys() == source.keys(), f"Checkout file list mismatch in {root}")
    for name, file in actual.items():
        got = digest(file)
        require(got == hashes[name], f"Manifest hash mismatch for {file}")
        if source is not None:
            require(got == digest(source[name]), f"Stale resource {name}")
    return len(actual)


ui = None
if args.checkout:
    ui = {name: f for name, f in files(args.checkout / "ui")
          if not name.startswith("tests/") and ".zgx" not in Path(name).parts
          and f.name not in (".DS_Store", ".lock")}
count = validate(args.resources / "ui", manifest["ui"], manifest["ui_sha256"], ui)
plugins = args.resources / "plugins-builtin"
names = set(manifest["builtins"])
require({p.name for p in plugins.iterdir()} == names == set(manifest["builtins_sha256"]),
        "Unexpected plug-in list")
if args.checkout:
    expected = {p.name for p in (args.checkout / "plugins-builtin").iterdir()
                if p.is_dir() and not p.name.startswith(".")}
    require(names == expected, "Plug-ins differ from checkout")
for name in names:
    source = None
    if args.checkout:
        source = {path: f for path, f in files(args.checkout / "plugins-builtin" / name)
                  if not any(piece.startswith(".") for piece in Path(path).parts)}
        source["kcode.luau"] = args.checkout / "plugins-sdk/kcode.luau"
    count += validate(plugins / name, manifest["builtins"][name], manifest["builtins_sha256"][name], source)
print(f"Verified {count} files including {len(names)} plug-ins")
