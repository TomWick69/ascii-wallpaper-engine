#!/usr/bin/env python3
"""Exercise the real QML and QSB pipeline with a gradient and geometric edges."""
from pathlib import Path
import json
import re
import subprocess
import sys
from tempfile import TemporaryDirectory
from xml.etree import ElementTree

from PIL import Image, ImageChops, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
UI = ROOT / "contents/ui"


def check_config():
    schema = ElementTree.parse(ROOT / "contents/config/main.xml")
    names = {entry.get("name") for entry in schema.findall(".//{*}entry")}
    controls = set(re.findall(r"property \w+ cfg_(\w+)", (UI / "config.qml").read_text()))
    assert names == controls, f"UI/schema mismatch: {names ^ controls}"
    package = json.loads((ROOT / "metadata.json").read_text())
    assert package["KPlugin"]["Id"] == "com.ritvik.asciiwallpaper"


def render(folder, **overrides):
    settings = dict(ColorMode=1, DitherMode=0, DitherStrength=1, Sobel=False,
                    Gamma=1, Contrast=1, Brightness=0, Repulsion=False, Spotlight=False, Ripple=False)
    settings.update(overrides)
    output = folder / "render.png"
    cmd = [sys.executable, ROOT / "tools/preview.py", folder / "test shape.png",
           "--capture", output, "--delay", "950"]
    for key, value in settings.items():
        cmd.extend(["--set", f"{key}={value}"])
    subprocess.run(cmd, check=True, timeout=20)
    with Image.open(output) as result:
        return result.convert("RGB")


def main():
    check_config()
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

        plain = render(folder)
        small = render(folder, DitherMode=1)
        small_repeat = render(folder, DitherMode=1)
        large = render(folder, DitherMode=2)
        repeat = render(folder, DitherMode=2)
        edge = render(folder, Sobel=True)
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
        for ramp in (1, 2, 3):
            sample = render(folder, Ramp=ramp)
            assert ImageChops.difference(plain, sample).crop(gradient).getbbox(), ramp
    print("Passed schema, QML, four ramps, stable 4×4 and 8×8 Bayer modes, and Sobel checks.")


if __name__ == "__main__":
    main()
