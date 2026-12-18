# Music.Log & LOML（吾生志）Logo Assets

This directory contains the vector/raster logo assets and reproducible generator script for **Music.Log** (root) and its parent software brand **LOML（log of my life / 吾生志）** (`loml/`).

---

## 3-Element Conserved Morph Concept

Both logos share **the exact same 3 geometric elements** (`barA`, `barB`, `centerCore`) with zero added or removed shapes so **LOML** directly morphs into **Music.Log**'s dual Liquid Glass bar language:

| Element | LOML（吾生志） `loml/` | Music.Log（双玻璃条形态） `./` |
| --- | --- | --- |
| `barA` | Left vertical capsule arm (`L`) | Top horizontal Liquid Glass bar |
| `barB` | Right vertical capsule arm (`L`) | Bottom horizontal Liquid Glass bar |
| `centerCore` | Solid 45° rotated square diamond (`O`, forming `M` with arms) | Central rounded play triangle `▶` |

---

## Directory Layout & Generated Files

### Music.Log (Primary App Icon — `icon/`)
- `app_icon.svg` / `app_icon.png`: `1024×1024` RGBA macOS squircle app icon (Obsidian-Slate backdrop + Aurora glow + Liquid Glass bars & play triangle).
- `logo_transparent.svg` / `logo_transparent.png`: `1024×1024` RGBA transparent-background Liquid Glass mark.
- `logo_glyph.svg`: Flat monochrome vector glyph (`fill="currentColor"`, `1024×1024` viewBox).
- `MusicLog.icns`: macOS system icon bundle (`16×16` through `512×512@2x`).
- `AppIcon.iconset/`: Standard Apple iconset folder (10 PNGs).
- `MusicLog_Transparent.icns`: Transparent (no rounded-rectangle backdrop) macOS system icon bundle (`16×16` through `512×512@2x`).
- `AppIcon_Transparent.iconset/`: Transparent Apple iconset folder (10 PNGs).

### LOML（吾生志） (`icon/loml/`)
- `loml/app_icon.svg` / `loml/app_icon.png`: `1024×1024` RGBA Liquid Glass macOS squircle icon.
- `loml/logo_transparent.svg` / `loml/logo_transparent.png`: `1024×1024` RGBA transparent-background Liquid Glass mark.
- `loml/logo_glyph.svg`: Flat monochrome vector glyph (`fill="currentColor"`, `1024×1024` viewBox).
- `loml/LOML.icns`: macOS system icon bundle (`16×16` through `512×512@2x`).
- `loml/AppIcon.iconset/`: Standard Apple iconset folder (10 PNGs).
- `loml/LOML_Transparent.icns`: Transparent (no rounded-rectangle backdrop) macOS system icon bundle (`16×16` through `512×512@2x`).
- `loml/AppIcon_Transparent.iconset/`: Transparent Apple iconset folder (10 PNGs).

---

## How to Regenerate

```bash
# Default: Music.Log (play triangle core) + LOML (45° diamond core)
python3 generate_logo.py

# Optional alternative Music.Log center core (disc | diamond)
python3 generate_logo.py --core disc
python3 generate_logo.py --core diamond
```
