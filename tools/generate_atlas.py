#!/usr/bin/env python3
"""Bake horizontal glyph strips. Each strip ends with the same Sobel glyphs."""
import argparse
from pathlib import Path
import subprocess

from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageStat

ASSETS = Path(__file__).resolve().parents[1] / "contents/assets"
RAMPS = {
    "classic": " .:-=+*#%@",
    "dense": "".join(
        chr(c) for c in range(32, 127) if chr(c) not in "`'\"_/\\<>|()[]{}"
    ),
    "blocks": " ░▒▓█",
    "directional": " _-/\\|",
}
EDGES = "/\\|-"
WIDTH, HEIGHT = 16, 32
DENSE_THICKEN = 0.50
DENSE_ALPHA_GAMMA = 0.85
DENSE_GAMMA_LUT = [round(255 * ((i / 255.0) ** DENSE_ALPHA_GAMMA)) for i in range(256)]


def match_font(pattern):
    return subprocess.check_output(["fc-match", "-f", "%{file}", pattern], text=True).strip()


def glyph(font, char):
    tile = Image.new("L", (WIDTH, HEIGHT))
    if char in "░▒▓█":
        # Font-independent, seamless 25/50/75/100% coverage, even with no ANSI glyphs.
        level = " ░▒▓█".index(char)
        order = ((0, 2), (3, 1))
        tile.putdata([255 * (order[(y // 4) % 2][(x // 4) % 2] < level)
                      for y in range(HEIGHT) for x in range(WIDTH)])
        return tile
    draw = ImageDraw.Draw(tile)
    # A shared baseline keeps periods and underscores below the midline.
    draw.text((WIDTH // 2, 24), char, fill=255, font=font, anchor="ms")
    if char != " " and not tile.getbbox():
        raise ValueError(f"Font did not render {char!r}")
    return tile


def fit_dense_font(font_path, chars):
    probe = 64
    cx, by = 32, 48
    for size in range(36, 9, -1):
        font = ImageFont.truetype(font_path, size)
        min_l, min_t, max_r, max_b = probe, probe, -probe, -probe
        for char in chars:
            if char == " ":
                continue
            im = Image.new("L", (probe, probe))
            ImageDraw.Draw(im).text((cx, by), char, fill=255, font=font, anchor="ms")
            bbox = im.getbbox()
            if not bbox:
                raise ValueError(f"Font did not render {char!r}")
            min_l = min(min_l, bbox[0] - cx)
            min_t = min(min_t, bbox[1] - by)
            max_r = max(max_r, bbox[2] - cx)
            max_b = max(max_b, bbox[3] - by)
        ink_h = max_b - min_t
        if ink_h <= HEIGHT - 1:
            baseline = round((HEIGHT - ink_h) / 2 - min_t)
            canvas_w = max(WIDTH, (max_r - min_l) + 1)
            return size, canvas_w, baseline
    raise ValueError("Font cannot fit the 16×32 cells")


def dense_glyph(font, char, canvas_w, baseline):
    if char == " ":
        return Image.new("L", (WIDTH, HEIGHT))
    scale = 2
    tile = Image.new("L", (canvas_w * scale, HEIGHT * scale))
    ImageDraw.Draw(tile).text((canvas_w * scale // 2, baseline * scale),
                              char, fill=255, font=font, anchor="ms")
    if not tile.getbbox():
        raise ValueError(f"Font did not render {char!r}")
    tile = Image.blend(tile, tile.filter(ImageFilter.MaxFilter(3)), DENSE_THICKEN)
    tile = tile.point(DENSE_GAMMA_LUT)
    return tile.resize((WIDTH, HEIGHT), Image.Resampling.LANCZOS)


def build_dense_strip(font_path, chars):
    size, canvas_w, baseline = fit_dense_font(font_path, chars + EDGES)
    font = ImageFont.truetype(font_path, size * 2)
    tiles = []
    for char in chars:
        tile = dense_glyph(font, char, canvas_w, baseline)
        coverage = 0.0 if char == " " else ImageStat.Stat(tile).mean[0] / 255.0
        tiles.append((coverage, char, tile))
    # Keep space first and sort remaining glyphs strictly by measured ink coverage.
    space = [entry for entry in tiles if entry[1] == " "]
    rest = sorted((entry for entry in tiles if entry[1] != " "),
                  key=lambda entry: (entry[0], entry[1]))
    ordered = space + rest
    edge_tiles = [dense_glyph(font, char, canvas_w, baseline) for char in EDGES]
    all_tiles = [tile for _, _, tile in ordered] + edge_tiles
    strip = Image.new("L", (WIDTH * len(all_tiles), HEIGHT))
    for i, tile in enumerate(all_tiles):
        strip.paste(tile, (i * WIDTH, 0))
    return strip, size, [cov for cov, _, _ in ordered]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--font", help="Path to a monospace TTF or OTF")
    args = parser.parse_args()
    path = args.font or match_font("Noto Sans Mono:style=Medium")
    dense_path = args.font or match_font("Noto Sans Mono:style=Black")
    for size in range(30, 7, -1):
        font = ImageFont.truetype(path, size)
        bounds = [font.getbbox(c, anchor="ms") for c in RAMPS["dense"]]
        if all(l >= -8 and r <= 8 and t >= -24 and b <= 8 for l, t, r, b in bounds):
            break
    else:
        raise ValueError("Font cannot fit the 16×32 cells")
    print(f"Using {path} at {size}px")
    ASSETS.mkdir(parents=True, exist_ok=True)
    for name, ramp in RAMPS.items():
        if name == "dense":
            strip, dense_size, covs = build_dense_strip(dense_path, ramp)
            strip.convert("RGB").save(ASSETS / f"{name}.png")
            print(
                f"{name}: {len(ramp)} levels + {len(EDGES)} edges "
                f"({dense_path} at {dense_size}px, "
                f"mean={sum(covs)/len(covs):.3f}, max={max(covs):.3f})"
            )
            continue
        strip = Image.new("L", (WIDTH * (len(ramp) + len(EDGES)), HEIGHT))
        for i, char in enumerate(ramp + EDGES):
            strip.paste(glyph(font, char), (i * WIDTH, 0))
        strip.convert("RGB").save(ASSETS / f"{name}.png")
        print(f"{name}: {len(ramp)} levels + {len(EDGES)} edges")


if __name__ == "__main__":
    main()
