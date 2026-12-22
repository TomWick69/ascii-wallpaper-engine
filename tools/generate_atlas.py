#!/usr/bin/env python3
"""Bake horizontal glyph strips plus the ink tables that calibrate them.

NAME.png      One 64x128 tile per brightness level, sorted by how much ink each
              glyph really has, followed by four edge strokes. Qt scales the
              strip to the exact cell size while loading it. Transitions use
              it unscaled for their oversized glyphs.
NAME_ink.png  256x5 lookup table.
              Row 0: relative brightness (square root spaced) -> level.
              Row 1: tile index -> ink coverage.
              Both are 16 bit values split over red and green. Blue of row 1
              is the ink of the ramp's densest glyph, or of the edge stroke.
              Rows 2-4: tile index -> the shape of its glyph, as the ink in
              each of 2x4 sub-cells, reading order, three per row. The ninth
              value is 1 for glyphs that also suit flat areas.
"""
import argparse
from pathlib import Path
import subprocess

from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageStat

ASSETS = Path(__file__).resolve().parents[1] / "contents/assets"
RAMPS = {
    "classic": " .:-=+*#%@",
    "dense": "".join(chr(c) for c in range(32, 127)),
    "blocks": " ░▒▓█",
    "directional": " _-/\\|",
}
WEIGHTS = {"classic": "Bold", "dense": "Black", "directional": "Black"}
EDGES = "/\\|-"
WIDTH, HEIGHT = 64, 128
SCALE = 3               # supersampling while drawing
FILL = 0.95             # share of the tile height covered by the tallest glyph
EDGE_WIDTH = 10.0       # stroke width in tile pixels
THICKEN = {"dense": 0.5}


def match_font(style):
    return subprocess.check_output(
        ["fc-match", "-f", "%{file}", f"Noto Sans Mono:style={style}"], text=True).strip()


def coverage(tile):
    return ImageStat.Stat(tile).mean[0] / 255.0


def shade_tile(level):
    """Font-independent, seamless 0/25/50/75/100% coverage."""
    order = ((0, 2), (3, 1))
    tile = Image.new("L", (WIDTH, HEIGHT))
    tile.putdata([255 * (order[(y // 16) % 2][(x // 16) % 2] < level)
                  for y in range(HEIGHT) for x in range(WIDTH)])
    return tile


def edge_tile(char):
    """Strokes run from border to border so contours connect between cells."""
    w, h = WIDTH * SCALE, HEIGHT * SCALE
    tile = Image.new("L", (w, h))
    draw = ImageDraw.Draw(tile)
    half = EDGE_WIDTH * SCALE / 2
    if char == "|":
        draw.rectangle((w / 2 - half, 0, w / 2 + half - 1, h), fill=255)
    elif char == "-":
        draw.rectangle((0, h / 2 - half, w, h / 2 + half - 1), fill=255)
    else:
        # Half the horizontal span of a stroke of this width on a 1:2 diagonal.
        dx = half * 5 ** 0.5 / 2
        draw.polygon([(w - dx, 0), (w + dx, 0), (dx, h), (-dx, h)], fill=255)
        if char == "\\":
            tile = tile.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
    return tile.resize((WIDTH, HEIGHT), Image.Resampling.BOX)


def font_tiles(font_path, chars, thicken):
    """Draw glyphs at the font's own width and stretch them to fill the cell."""
    w, h = WIDTH * SCALE, HEIGHT * SCALE
    font = ImageFont.truetype(font_path, 100)
    advance = max(font.getlength(c) for c in chars)
    font = ImageFont.truetype(font_path, round(100 * w / advance))
    canvas, top, bottom = {}, 2 * h, 0
    for char in chars:
        image = Image.new("L", (w, 2 * h))
        ImageDraw.Draw(image).text((w // 2, h), char, fill=255, font=font, anchor="ms")
        box = image.getbbox()
        if char != " " and not box:
            raise ValueError(f"Font did not render {char!r}")
        if box:
            top, bottom = min(top, box[1]), max(bottom, box[3])
        canvas[char] = image
    ink = round(h * FILL)
    tiles = []
    for char in chars:
        # One shared crop keeps every glyph on the same baseline.
        tile = Image.new("L", (w, h))
        body = canvas[char].crop((0, top, w, bottom)).resize((w, ink), Image.Resampling.BICUBIC)
        tile.paste(body, (0, (h - ink) // 2))
        if thicken:
            tile = Image.blend(tile, tile.filter(ImageFilter.MaxFilter(4 * SCALE + 1)), thicken)
        tiles.append((char, tile.resize((WIDTH, HEIGHT), Image.Resampling.BOX)))
    return tiles


def plain(char, name):
    """Brackets and quotes only look right where they follow a contour."""
    return name != "dense" or char.isalnum() or char in " .:-=+*#%&@$"


def shape(tile):
    w, h = WIDTH // 2, HEIGHT // 4
    return [coverage(tile.crop((x * w, y * h, (x + 1) * w, (y + 1) * h)))
            for y in range(4) for x in range(2)]


def ink_table(covers, levels, shapes):
    """Invert the measured coverage so brightness maps to it linearly."""
    rows = [[], []]
    peak = covers[levels - 1]
    for x in range(256):
        target = (x / 255) ** 2 * peak
        level = next((i for i in range(1, levels) if covers[i] >= target), levels - 1)
        low, high = covers[level - 1], covers[level]
        position = level - 1 + (min(1.0, (target - low) / (high - low)) if high > low else 1.0)
        rows[0].append(position / (levels - 1))
        rows[1].append(covers[x] if x < len(covers) else 0.0)
    table = Image.new("RGB", (256, 5))
    for y, row in enumerate(rows):
        for x, value in enumerate(row):
            fixed = round(value * 65535)
            peak = covers[max(x, levels - 1)] if x < len(covers) else 0.0
            table.putpixel((x, y), (fixed >> 8, fixed & 255, round(255 * peak) if y else 0))
    for x, cells in enumerate(shapes):
        for row in range(3):
            table.putpixel((x, 2 + row), tuple(round(255 * c) for c in cells[3 * row:3 * row + 3]))
    return table


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--font", help="Path to a monospace TTF or OTF")
    parser.add_argument("--output", type=Path, default=ASSETS, help="Target folder")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    for name, ramp in RAMPS.items():
        if name == "blocks":
            tiles = [(char, shade_tile(i)) for i, char in enumerate(ramp)]
            source = "procedural"
        else:
            source = args.font or match_font(WEIGHTS[name])
            tiles = font_tiles(source, ramp, THICKEN.get(name, 0))
            tiles.sort(key=lambda entry: (coverage(entry[1]), entry[0]))
        levels = len(tiles)
        tiles += [(char, edge_tile(char)) for char in EDGES]
        covers = [coverage(tile) for _, tile in tiles]
        strip = Image.new("L", (WIDTH * len(tiles), HEIGHT))
        for i, (_, tile) in enumerate(tiles):
            strip.paste(tile, (i * WIDTH, 0))
        strip.convert("RGB").save(args.output / f"{name}.png", optimize=True)
        ink_table(covers, levels, [shape(tile) + [float(plain(char, name))] for char, tile in tiles]).save(args.output / f"{name}_ink.png", optimize=True)
        print(f"{name}: {levels} levels + {len(EDGES)} edges, ink up to {covers[levels - 1]:.3f}, edges {sum(covers[levels:]) / len(EDGES):.3f}"
              f" ({source})\n  {''.join(char for char, _ in tiles[:levels])}")


if __name__ == "__main__":
    main()
