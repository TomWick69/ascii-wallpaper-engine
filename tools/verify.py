#!/usr/bin/env python3
"""Exercise the real QML and QSB pipeline with a gradient and geometric edges."""
from concurrent.futures import ThreadPoolExecutor
from itertools import count
from pathlib import Path
import json
import re
import subprocess
import sys
from tempfile import TemporaryDirectory
from xml.etree import ElementTree

from PIL import Image, ImageChops, ImageDraw, ImageStat

ROOT = Path(__file__).resolve().parents[1]
UI = ROOT / "contents/ui"
numbers = count()


def check_config():
    schema = ElementTree.parse(ROOT / "contents/config/main.xml")
    names = {entry.get("name") for entry in schema.findall(".//{*}entry")}
    controls = set(re.findall(r"property \w+ cfg_(\w+)", (UI / "config.qml").read_text()))
    assert names == controls, f"UI/schema mismatch: {names ^ controls}"
    package = json.loads((ROOT / "metadata.json").read_text())
    assert package["KPlugin"]["Id"] == "com.ritvik.asciiwallpaper"


def check_shared_shader_code():
    """GLSL has no portable include here, so make sure the copies agree."""
    blocks = [re.search(r"// BEGIN SHARED.*?// END SHARED", (UI / "shaders" / name).read_text(), re.S)[0]
              for name in ("glyphs.frag", "glyphs_pond.frag", "transition.frag")]
    assert len(set(blocks)) == 1, "Shared coloring code differs between shaders"


def check_atlases():
    """The strips must run from dark to bright and match their ink tables."""
    source = (UI / "AsciiView.qml").read_text()
    counts = json.loads(re.search(r"int levels: (\[[\d, ]+\])", source)[1])
    for name, levels in zip(("classic", "dense", "blocks", "directional"), counts):
        with Image.open(ROOT / f"contents/assets/{name}.png") as image:
            strip = image.convert("L")
        assert strip.size == ((levels + 4) * 64, 128), f"{name}: {strip.size}"
        ink = [ImageStat.Stat(strip.crop((x, 0, x + 64, 128))).mean[0] / 255
               for x in range(0, strip.width, 64)]
        assert ink[0] == 0 and ink[:levels] == sorted(ink[:levels]), f"{name} is not sorted by ink"
        with Image.open(ROOT / f"contents/assets/{name}_ink.png") as image:
            table = image.convert("RGB")
        for i, value in enumerate(ink):
            high, low, peak = table.getpixel((i, 1))
            assert abs((high * 256 + low) / 65535 - value) < 0.002, f"{name}: stale ink table"
            assert abs(peak / 255 - ink[max(i, levels - 1)]) < 0.004, f"{name}: stale ink table"
            shape = [c for row in (2, 3, 4) for c in table.getpixel((i, row))][:8]
            assert abs(sum(shape) / 8 / 255 - value) < 0.004, f"{name}: stale glyph shapes"


def correlation(a, b):
    a, b = ([x for x in image.convert("L").resize((46, 26), Image.Resampling.BOX).tobytes()]
            for image in (a, b))
    ma, mb = sum(a) / len(a), sum(b) / len(b)
    cov = sum((x - ma) * (y - mb) for x, y in zip(a, b))
    return cov / (sum((x - ma) ** 2 for x in a) * sum((y - mb) ** 2 for y in b)) ** 0.5


def render(folder, media="test shape.png", **overrides):
    settings = dict(ColorMode=1, DitherMode=0, DitherStrength=1, Sobel=False,
                    Gamma=1, Contrast=1, Brightness=0, Repulsion=False, Spotlight=False, Ripple=False)
    settings.update(overrides)
    output = folder / f"render {next(numbers)}.png"
    cmd = [sys.executable, ROOT / "tools/preview.py", folder / media,
           "--capture", output, "--delay", "950"]
    for key, value in settings.items():
        cmd.extend(["--set", f"{key}={value}"])
    subprocess.run(cmd, check=True, timeout=20)
    with Image.open(output) as result:
        return result.convert("RGB")


def main():
    check_config()
    check_shared_shader_code()
    check_atlases()
    subprocess.run([ROOT / "scripts/build.sh"], check=True)
    subprocess.run(["/usr/lib/qt6/bin/qmllint", *sorted(UI.glob("*.qml")),
                    ROOT / "tools/Preview.qml"], check=True)
    with TemporaryDirectory() as tmp:
        folder = Path(tmp)
        test = Image.new("RGB", (1104, 624))
        draw = ImageDraw.Draw(test)
        for x in range(test.width):
            draw.line((x, 0, x, 287), fill=(round(255*x/1103),)*3)
        draw.rectangle((82, 344, 295, 550), fill="#aaaaaa")
        draw.ellipse((418, 330, 678, 585), fill="#cccccc")
        draw.polygon([(768, 550), (906, 330), (1032, 550)], fill="white")
        test.save(folder / "test shape.png")

        scene = Image.open(ROOT / "contents/assets/dusk.png").convert("RGB")
        scene.save(folder / "scene.png")
        exif = Image.Exif()
        exif[0x0112] = 6  # stored sideways: the left half belongs on top
        sideways = Image.new("RGB", (900, 600), "white")
        sideways.paste("black", (0, 0, 450, 600))
        sideways.save(folder / "photo.jpg", exif=exif)

        paper = dict(ColorMode=1, Foreground="#101010", Background="#f4f0e6")
        jobs = [dict(), dict(DitherMode=1), dict(DitherMode=1), dict(DitherMode=2),
                dict(DitherMode=2), dict(Sobel=True), dict(Ramp=1), dict(Ramp=2), dict(Ramp=3),
                dict(media="photo.jpg", ColorMode=0),
                *(dict(media="scene.png", ColorMode=0, Ramp=ramp) for ramp in range(4)),
                dict(media="scene.png", Ramp=1, CellSize=5),
                dict(media="scene.png", Ramp=1, CellSize=5, **paper)]
        with ThreadPoolExecutor(4) as pool:
            results = list(pool.map(lambda job: render(folder, **job), jobs))
        plain, small, small_repeat, large, repeat, edge, *ramps = results[:9]
        photo, *colors, mono, on_paper = results[9:]
        assert plain.getbbox() and len(plain.getcolors(65536)) > 3, "No glyphs"
        assert not ImageChops.difference(small, small_repeat).getbbox(), "Dither pattern moved"
        assert not ImageChops.difference(large, repeat).getbbox(), "Dither pattern moved"
        w, h = plain.size
        gradient = (0, 0, w, int(h * 0.4))
        for a, b in [(plain, small), (plain, large), (small, large)]:
            assert ImageChops.difference(a, b).crop(gradient).getbbox(), "Missing dither"
        strokes = ImageChops.difference(plain, edge)
        assert not strokes.crop(gradient).getbbox(), "Sobel changed the smooth gradient"
        assert strokes.crop((0, h//2, w, h)).getbbox(), "Missing Sobel edges"
        for ramp, sample in enumerate(ramps, 1):
            assert ImageChops.difference(plain, sample).crop(gradient).getbbox(), ramp

        rotated = ImageStat.Stat(photo.convert("L").crop((0, 0, w, h // 3))).mean[0], \
            ImageStat.Stat(photo.convert("L").crop((0, h * 2 // 3, w, h))).mean[0]
        assert rotated[0] + 40 < rotated[1], f"EXIF orientation ignored: {rotated}"
        source = scene.resize((w, round(w * 9 / 16)), Image.Resampling.BOX)
        source = source.crop((0, (source.height - h) // 2, w, (source.height - h) // 2 + h))
        for name, sample in zip(("classic", "dense", "blocks", "directional", "mono", "paper"),
                                [*colors, mono, on_paper]):
            score = correlation(source, sample)
            print(f"  {name}: {score:.3f} correlation with the source picture")
            assert score > 0.9, f"{name} no longer resembles the picture"
        for name, sample, least in zip(("classic", "dense", "blocks"), colors, (0.8, 0.8, 0.9)):
            kept = ImageStat.Stat(sample.convert("L")).mean[0] / ImageStat.Stat(source.convert("L")).mean[0]
            print(f"  {name}: keeps {kept:.0%} of the displayed brightness")
            assert kept > least, f"{name} is too dark"
    print("Passed schema, QML, atlas calibration, four ramps, dithering, Sobel, EXIF and fidelity checks.")


if __name__ == "__main__":
    main()
