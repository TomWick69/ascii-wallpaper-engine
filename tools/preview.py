#!/usr/bin/env python3
"""Launch the packaged WallpaperItem with defaults from its KConfig schema."""
import argparse
import json
import os
from pathlib import Path
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parents[1]


def boolean(s):
    if s.lower() not in ("true", "false"):
        raise ValueError("expected true or false")
    return s.lower() == "true"


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("media", type=Path, nargs="?")
parser.add_argument("--set", action="append", default=[], metavar="KEY=VALUE")
parser.add_argument("--capture", type=Path, help="save one PNG and exit")
parser.add_argument("--delay", type=int, default=1300, help="capture delay in milliseconds")
args = parser.parse_args()
types = {"Bool": boolean, "String": str, "Double": float, "Int": int, "Color": str}
schema = ElementTree.parse(ROOT / "contents/config/main.xml")
settings = {}
converters = {}
for entry in schema.findall(".//{*}entry"):
    name = entry.get("name")
    converters[name] = types[entry.get("type")]
    settings[name] = converters[name](entry.findtext("{*}default"))
if args.media:
    if not args.media.is_file():
        parser.error(f"Cannot open {args.media}")
    settings["MediaFile"] = args.media.resolve().as_uri()
for pair in args.set:
    key, eq, value = pair.partition("=")
    if key not in settings or not eq:
        parser.error(f"Unknown setting {pair!r}")
    try:
        settings[key] = converters[key](value)
    except ValueError as error:
        parser.error(str(error))
options = dict(settings=settings, delay=args.delay,
               capture=str(args.capture.resolve()) if args.capture else "")
qml = os.environ.get("QML", "qml6")
os.execlp(qml, qml, "-a", "widget", str(ROOT / "tools/Preview.qml"), "--", json.dumps(options))
