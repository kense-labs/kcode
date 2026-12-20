#!/usr/bin/env python3
# Adapted for Kburn: portable installer, safe complete resources and shared discovery.
from pathlib import Path
import importlib.util
import sys
ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("kburn_install", Path(__file__).with_name("install-skills.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
if __name__ == "__main__":
    raise SystemExit(module.main(["--source", str(ROOT / ".kstudio/skills"), "--project", str(ROOT), *sys.argv[1:]]))
