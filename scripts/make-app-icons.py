#!/usr/bin/env python3
"""Regenerates every KCode icon from the Kense mark (dist/icon/kense-mark-*.svg).

Rasterizes with AppKit (scripts/svg-to-png.swift), so it runs on macOS only.
"""

import re
import struct
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ART = ROOT / "dist/icon"
DOCUMENT = ROOT / "dist/macos/KCode.icon"
RASTER = ROOT / "scripts/svg-to-png.swift"

TILE = "#FCFCFC"
INK = "#0B0B0F"
PAPER = "#FCFCFC"
ACCENT = "#4D60FD"

SOURCE = (ART / "kense-mark-light.svg").read_text()
BODY = re.search(r"<svg[^>]*>(.*)</svg>", SOURCE, re.S).group(1).strip()
SHAPES = re.findall(r'<path d="([^"]+)"/>', re.search(r"<clipPath[^>]*>(.*?)</clipPath>", BODY, re.S).group(1))
STEM = re.search(r'<path fill="[^"]+" d="([^"]+)"/>', BODY).group(1)
GLYPH_BOX = "13 10 74 78"


def mark(ink, clip_id):
    return BODY.replace(INK, ink).replace("kense-bars-light", clip_id)


def solid_svg(fill):
    paths = "".join(f'<path d="{d}"/>' for d in (STEM, *SHAPES))
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{GLYPH_BOX}" fill="{fill}">{paths}</svg>\n'


def tile_svg(size, inset, radius, glyph):
    tile = size - 2 * inset
    box = tile * glyph
    at = (size - box) / 2
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 {size} {size}" fill="none">'
        f'<rect x="{inset}" y="{inset}" width="{tile}" height="{tile}" rx="{tile * radius:.2f}" fill="{TILE}"/>'
        f'<g transform="translate({at:.2f} {at:.2f}) scale({box / 100:.4f})">{mark(INK, "kcode-tile-bars")}</g>'
        "</svg>\n"
    )


def render(svg, size, out):
    with tempfile.NamedTemporaryFile("w", suffix=".svg", delete=False) as f:
        f.write(svg)
    out.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["swift", str(RASTER), f.name, str(out), str(size)], check=True)
    Path(f.name).unlink()


def ico(svg, sizes, out):
    pngs = []
    with tempfile.TemporaryDirectory() as tmp:
        for size in sizes:
            png = Path(tmp) / f"{size}.png"
            render(svg, size, png)
            pngs.append((size, png.read_bytes()))
    header = struct.pack("<HHH", 0, 1, len(pngs))
    offset = len(header) + 16 * len(pngs)
    entries, blobs = b"", b""
    for size, data in pngs:
        dim = 0 if size >= 256 else size
        entries += struct.pack("<BBBBHHII", dim, dim, 0, 0, 1, 32, len(data), offset + len(blobs))
        blobs += data
    out.write_bytes(header + entries + blobs)


def main():
    macos = tile_svg(1024, 100, 185.4 / 824, 0.72)
    (ROOT / "dist/kcode.svg").write_text(macos)
    render(macos, 1024, ROOT / "dist/macos/icon-1024.png")
    render(macos, 1024, ROOT / "dist/kcode.png")

    full = tile_svg(256, 8, 0.2, 0.74)
    ico(full, (16, 24, 32, 48, 64, 128, 256), ROOT / "dist/windows/kcode.ico")
    render(full, 64, ROOT / "apps/zgx/ui/assets/favicons/kcode.png")

    (DOCUMENT / "Assets").mkdir(parents=True, exist_ok=True)
    for old in (DOCUMENT / "Assets").iterdir():
        old.unlink()
    (DOCUMENT / "Assets/kense.svg").write_text(
        '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 100 100" fill="none">'
        f'<g transform="translate(50 50) scale(0.86) translate(-50 -49.8)">{mark(INK, "kense-bars-light")}</g>'
        "</svg>\n"
    )
    r, g, b = (int(TILE[i : i + 2], 16) / 255 for i in (1, 3, 5))
    (DOCUMENT / "icon.json").write_text(
        "{\n"
        f'  "fill" : {{ "solid" : "srgb:{r:.5f},{g:.5f},{b:.5f},1.00000" }},\n'
        '  "groups" : [\n'
        '    { "layers" : [ { "glass" : false, "image-name" : "kense.svg", "name" : "Kense" } ] }\n'
        "  ],\n"
        '  "supported-platforms" : { "squares" : "shared" }\n'
        "}\n"
    )

    solid = solid_svg("currentColor")
    (ROOT / "assets/icons/kcode-logo.svg").write_text(solid)
    (ROOT / "apps/zgx/ui/assets/icons/ui/kcode-logo.svg").write_text(solid)
    (ROOT / "apps/zgx/ui/assets/icons/kcode-mark.svg").write_text(SOURCE)
    subprocess.run(["python3", str(ROOT / "apps/zgx/tools/icon_svgs.py")], check=True)


if __name__ == "__main__":
    main()
