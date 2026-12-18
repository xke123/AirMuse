#!/usr/bin/env python3
"""
Music.Log & LOML (吾生志) Logo Asset Generator
==============================================
Generates high-resolution vector (SVG) and raster (PNG / ICNS) assets using the
strict 3-element conserved morph geometry between LOML and Music.Log:

  1. barA       : LOML Left Arm (vertical capsule)  -> Music.Log Top Glass Bar
  2. barB       : LOML Right Arm (vertical capsule) -> Music.Log Bottom Glass Bar
  3. centerCore : LOML 45° Solid Diamond            -> Music.Log Central Play / Core

All coordinates are scaled cleanly 4x from the 256x256 reference geometry to a
1024x1024 canvas.

Outputs:
  icon/                   Music.Log primary app icon & brand kit (MusicLog.icns)
  icon/loml/              LOML (吾生志) brand kit (LOML.icns)

Usage:
  python3 generate_logo.py                # Generate both Music.Log and LOML assets
  python3 generate_logo.py --core play    # Music.Log center core: play (default), disc, or diamond
  python3 generate_logo.py --no-icns      # Skip .iconset / .icns generation
"""

from __future__ import annotations

import argparse
import math
import shutil
import subprocess
import sys
from pathlib import Path

try:
    from PIL import Image
    HAS_PIL = True
except ImportError:
    HAS_PIL = False


CANVAS_SIZE = 1024


# ==============================================================================
# Exact 3-Element Conserved Geometry Helpers (1024x1024 = 4x of 256x256)
# ==============================================================================
def rounded_poly_path(pts: list[tuple[float, float]], r: float) -> str:
    """Builds a smooth quadratic-rounded closed polygon SVG path."""
    n = len(pts)
    parts: list[str] = []
    for i in range(n):
        prev_pt = pts[(i - 1 + n) % n]
        curr_pt = pts[i]
        next_pt = pts[(i + 1) % n]

        v1 = (prev_pt[0] - curr_pt[0], prev_pt[1] - curr_pt[1])
        v2 = (next_pt[0] - curr_pt[0], next_pt[1] - curr_pt[1])
        l1 = math.hypot(v1[0], v1[1]) or 1.0
        l2 = math.hypot(v2[0], v2[1]) or 1.0
        cr = min(r, l1 * 0.42, l2 * 0.42)

        p_in = (curr_pt[0] + (v1[0] / l1) * cr, curr_pt[1] + (v1[1] / l1) * cr)
        p_out = (curr_pt[0] + (v2[0] / l2) * cr, curr_pt[1] + (v2[1] / l2) * cr)

        cmd = "M" if i == 0 else "L"
        parts.append(f"{cmd} {p_in[0]:.2f} {p_in[1]:.2f}")
        parts.append(f"Q {curr_pt[0]:.2f} {curr_pt[1]:.2f} {p_out[0]:.2f} {p_out[1]:.2f}")

    parts.append("Z")
    return " ".join(parts)


def diamond_pts(cx: float, cy: float, r: float) -> list[tuple[float, float]]:
    """45-degree rotated square (diamond) vertices centered at (cx, cy)."""
    return [
        (cx, cy - r),
        (cx + r, cy),
        (cx, cy + r),
        (cx - r, cy),
    ]


def play_tri_pts(cx: float, cy: float, r: float) -> list[tuple[float, float]]:
    """4-vertex rounded play triangle matching topological vertex count of the diamond."""
    return [
        (cx - r * 0.65, cy - r * 0.88),
        (cx + r * 0.95, cy),
        (cx - r * 0.65, cy + r * 0.88),
        (cx - r * 0.65, cy),
    ]


# ==============================================================================
# SVG Rendering
# ==============================================================================
def build_geometry(brand: str, core_mode: str = "play") -> dict[str, str]:
    """Returns exact SVG geometry attributes for barA, barB, and centerCore."""
    if brand == "loml":
        bar_a = {"x": 176, "y": 272, "w": 88, "h": 480, "rx": 44}
        bar_b = {"x": 760, "y": 272, "w": 88, "h": 480, "rx": 44}
        core_path = rounded_poly_path(diamond_pts(512, 512, 208), 56)
        glow_opacity = "0.22"
    elif brand == "musiclog":
        bar_a = {"x": 208, "y": 196, "w": 608, "h": 104, "rx": 52}
        bar_b = {"x": 208, "y": 724, "w": 608, "h": 104, "rx": 52}
        if core_mode == "play":
            core_path = rounded_poly_path(play_tri_pts(520, 512, 144), 32)
        elif core_mode == "disc":
            core_path = rounded_poly_path(diamond_pts(512, 512, 176), 176)
        elif core_mode == "diamond":
            core_path = rounded_poly_path(diamond_pts(512, 512, 152), 40)
        else:
            raise ValueError(f"Unsupported core_mode: {core_mode}")
        glow_opacity = "0.34"
    else:
        raise ValueError(f"Unsupported brand: {brand}")

    return {
        "bar_a": f'x="{bar_a["x"]}" y="{bar_a["y"]}" width="{bar_a["w"]}" height="{bar_a["h"]}" rx="{bar_a["rx"]}"',
        "bar_b": f'x="{bar_b["x"]}" y="{bar_b["y"]}" width="{bar_b["w"]}" height="{bar_b["h"]}" rx="{bar_b["rx"]}"',
        "core_d": core_path,
        "glow_opacity": glow_opacity,
    }


def create_svg(brand: str, style: str, core_mode: str = "play") -> str:
    """
    Creates the 1024x1024 SVG document for:
      - brand: "musiclog" or "loml"
      - style: "app_icon" | "transparent" | "glyph"
    """
    geom = build_geometry(brand, core_mode=core_mode)

    if style == "glyph":
        return (
            f'<svg xmlns="http://www.w3.org/2000/svg" '
            f'viewBox="0 0 {CANVAS_SIZE} {CANVAS_SIZE}" '
            f'width="{CANVAS_SIZE}" height="{CANVAS_SIZE}" fill="none">\n'
            f'  <rect {geom["bar_a"]} fill="currentColor"/>\n'
            f'  <rect {geom["bar_b"]} fill="currentColor"/>\n'
            f'  <path d="{geom["core_d"]}" fill="currentColor"/>\n'
            f'</svg>\n'
        )

    glass_defs = f"""    <linearGradient id="barFill" x1="240" y1="160" x2="800" y2="864" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#FFFFFF" stop-opacity="0.52"/>
      <stop offset="50%" stop-color="#E2E8F0" stop-opacity="0.24"/>
      <stop offset="100%" stop-color="#CBD5E1" stop-opacity="0.38"/>
    </linearGradient>
    <linearGradient id="coreFill" x1="352" y1="352" x2="672" y2="672" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#FFFFFF" stop-opacity="0.82"/>
      <stop offset="55%" stop-color="#BAE6FD" stop-opacity="0.46"/>
      <stop offset="100%" stop-color="#E0E7FF" stop-opacity="0.72"/>
    </linearGradient>
    <linearGradient id="str" x1="160" y1="160" x2="864" y2="864" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#FFFFFF" stop-opacity="0.96"/>
      <stop offset="55%" stop-color="#E2E8F0" stop-opacity="0.68"/>
      <stop offset="100%" stop-color="#94A3B8" stop-opacity="0.90"/>
    </linearGradient>"""

    backdrop_defs = ""
    backdrop_nodes = ""
    if style == "app_icon":
        backdrop_defs = f"""    <linearGradient id="sq" x1="80" y1="64" x2="944" y2="960" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#272D38"/>
      <stop offset="55%" stop-color="#141820"/>
      <stop offset="100%" stop-color="#0B0E14"/>
    </linearGradient>
    <radialGradient id="glow" cx="50%" cy="48%" r="54%">
      <stop offset="0%" stop-color="#7DD3FC" stop-opacity="{geom["glow_opacity"]}"/>
      <stop offset="65%" stop-color="#A5B4FC" stop-opacity="0.10"/>
      <stop offset="100%" stop-color="#000000" stop-opacity="0"/>
    </radialGradient>
"""
        backdrop_nodes = (
            '  <rect x="56" y="56" width="912" height="912" rx="216" '
            'fill="url(#sq)" stroke="#FFFFFF" stroke-opacity="0.24" stroke-width="8"/>\n'
            '  <rect x="56" y="56" width="912" height="912" rx="216" fill="url(#glow)"/>\n'
        )
    elif style != "transparent":
        raise ValueError(f"Unsupported style: {style}")

    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {CANVAS_SIZE} {CANVAS_SIZE}" width="{CANVAS_SIZE}" height="{CANVAS_SIZE}" fill="none">
  <defs>
{backdrop_defs}{glass_defs}
  </defs>
{backdrop_nodes}  <rect {geom["bar_a"]} fill="url(#barFill)" stroke="url(#str)" stroke-width="8"/>
  <rect {geom["bar_b"]} fill="url(#barFill)" stroke="url(#str)" stroke-width="8"/>
  <path d="{geom["core_d"]}" fill="url(#coreFill)" stroke="url(#str)" stroke-width="8"/>
</svg>
"""


# ==============================================================================
# Rasterization & macOS Iconset / ICNS Builders
# ==============================================================================
CHROME_CANDIDATES = [
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "google-chrome",
    "chromium",
    "chromium-browser",
]


def _find_chrome_binary() -> str | None:
    for candidate in CHROME_CANDIDATES:
        resolved = shutil.which(candidate) if "/" not in candidate else (candidate if Path(candidate).exists() else None)
        if resolved:
            return resolved
    return None


def _verify_png_transparency(png_path: Path, size: int) -> None:
    if not HAS_PIL:
        return
    with Image.open(png_path) as im:
        rgba = im.convert("RGBA")
        if rgba.size != (size, size):
            raise RuntimeError(f"Expected {size}x{size} PNG for {png_path.name}, got {rgba.size}")
        min_alpha, max_alpha = rgba.getchannel("A").getextrema()
        if min_alpha != 0 or max_alpha == 0:
            raise RuntimeError(
                f"Expected transparent background in {png_path.name}, got alpha extrema ({min_alpha}, {max_alpha})"
            )


def rasterize_svg_transparent(svg_path: Path, png_path: Path, size: int = CANVAS_SIZE) -> bool:
    """Rasterizes an SVG to a true RGBA PNG with transparent background."""
    rsvg = shutil.which("rsvg-convert")
    if rsvg:
        res = subprocess.run(
            [rsvg, "-w", str(size), "-h", str(size), "-o", str(png_path), str(svg_path)],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            text=True,
        )
        if res.returncode == 0 and png_path.exists():
            _verify_png_transparency(png_path, size)
            return True

    chrome_bin = _find_chrome_binary()
    if chrome_bin:
        res = subprocess.run(
            [
                chrome_bin,
                "--headless=new",
                "--disable-gpu",
                f"--window-size={size},{size}",
                "--force-device-scale-factor=1",
                "--default-background-color=00000000",
                "--hide-scrollbars",
                f"--screenshot={png_path}",
                svg_path.resolve().as_uri(),
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            text=True,
        )
        if res.returncode == 0 and png_path.exists():
            _verify_png_transparency(png_path, size)
            return True
        raise RuntimeError(f"Chrome failed to rasterize {svg_path.name}: {res.stderr.strip()}")

    raise RuntimeError("No transparent SVG rasterizer found (install rsvg-convert or Google Chrome).")


def build_iconset_and_icns(
    source_png: Path,
    output_icns: Path,
    iconset_name: str = "AppIcon.iconset",
) -> bool:
    """Builds an Apple iconset (16..1024) and compiles a macOS .icns bundle via iconutil."""
    if not HAS_PIL:
        print("  [!] Pillow not installed; skipping .icns generation.", file=sys.stderr)
        return False
    if not shutil.which("iconutil"):
        print("  [!] iconutil not available; skipping .icns generation.", file=sys.stderr)
        return False

    iconset_dir = source_png.parent / iconset_name
    shutil.rmtree(iconset_dir, ignore_errors=True)
    iconset_dir.mkdir(parents=True, exist_ok=True)

    sizes = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024),
    ]

    try:
        with Image.open(source_png) as base_img:
            rgba = base_img.convert("RGBA")
            for filename, sz in sizes:
                resized = rgba.resize((sz, sz), Image.Resampling.LANCZOS)
                resized.save(iconset_dir / filename, format="PNG")

        subprocess.run(
            ["iconutil", "-c", "icns", str(iconset_dir), "-o", str(output_icns)],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        return True
    except Exception as exc:
        print(f"  [!] Failed to build {output_icns.name}: {exc}", file=sys.stderr)
        return False


def generate_brand_suite(
    brand: str,
    outdir: Path,
    icns_filename: str,
    core_mode: str = "play",
    build_icns: bool = True,
) -> None:
    """Generates app_icon, logo_transparent, logo_glyph, PNGs, iconset, and .icns."""
    outdir.mkdir(parents=True, exist_ok=True)

    app_svg_path = outdir / "app_icon.svg"
    trans_svg_path = outdir / "logo_transparent.svg"
    glyph_svg_path = outdir / "logo_glyph.svg"

    app_svg_path.write_text(create_svg(brand, "app_icon", core_mode=core_mode), encoding="utf-8")
    trans_svg_path.write_text(create_svg(brand, "transparent", core_mode=core_mode), encoding="utf-8")
    glyph_svg_path.write_text(create_svg(brand, "glyph", core_mode=core_mode), encoding="utf-8")
    print(f"  [+] SVG ({brand}): {app_svg_path.name}, {trans_svg_path.name}, {glyph_svg_path.name}")

    app_png_path = outdir / "app_icon.png"
    trans_png_path = outdir / "logo_transparent.png"

    if not rasterize_svg_transparent(app_svg_path, app_png_path, size=CANVAS_SIZE):
        raise RuntimeError(f"Failed to rasterize {app_svg_path}")
    if not rasterize_svg_transparent(trans_svg_path, trans_png_path, size=CANVAS_SIZE):
        raise RuntimeError(f"Failed to rasterize {trans_svg_path}")
    print(f"  [+] PNG ({brand}): {app_png_path.name}, {trans_png_path.name} (1024x1024 RGBA)")

    if build_icns and sys.platform == "darwin":
        icns_path = outdir / icns_filename
        if build_iconset_and_icns(app_png_path, icns_path):
            print(f"  [+] ICNS ({brand}): {icns_path.name} + AppIcon.iconset/")
        transparent_icns_name = f"{Path(icns_filename).stem}_Transparent.icns"
        transparent_icns_path = outdir / transparent_icns_name
        if build_iconset_and_icns(
            trans_png_path,
            transparent_icns_path,
            iconset_name="AppIcon_Transparent.iconset",
        ):
            print(f"  [+] ICNS ({brand}): {transparent_icns_path.name} + AppIcon_Transparent.iconset/")


# ==============================================================================
# CLI Entry Point
# ==============================================================================
def main() -> None:
    parser = argparse.ArgumentParser(
        description="Generate Music.Log and LOML (吾生志) Liquid Glass vector & macOS icon assets"
    )
    parser.add_argument(
        "--core",
        choices=["play", "disc", "diamond"],
        default="play",
        help="Music.Log center core geometry (default: play)",
    )
    parser.add_argument(
        "--no-icns",
        action="store_true",
        help="Skip AppIcon.iconset and .icns bundle generation",
    )
    parser.add_argument(
        "--outdir",
        type=str,
        default=str(Path(__file__).parent),
        help="Root output directory (default: directory containing this script)",
    )
    args = parser.parse_args()

    root_outdir = Path(args.outdir).resolve()
    build_icns = not args.no_icns

    print("=" * 68)
    print("  Music.Log & LOML (吾生志) Logo Generator")
    print(f"  3-Element Conserved Morph | Music.Log Core: {args.core}")
    print("=" * 68)

    generate_brand_suite(
        brand="musiclog",
        outdir=root_outdir,
        icns_filename="MusicLog.icns",
        core_mode=args.core,
        build_icns=build_icns,
    )
    generate_brand_suite(
        brand="loml",
        outdir=root_outdir / "loml",
        icns_filename="LOML.icns",
        core_mode=args.core,
        build_icns=build_icns,
    )

    print("\n  [✓] Generated Music.Log (root) and LOML (loml/) assets in:")
    print(f"      {root_outdir}")
    print("=" * 68)


if __name__ == "__main__":
    main()
