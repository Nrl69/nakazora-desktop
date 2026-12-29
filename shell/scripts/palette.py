#!/usr/bin/env python3
"""Material colours made from a picture, with matugen.

usage: palette.py IMAGE STYLE dark|light     prints one palette: {"primary": "rrggbb", ...}
       palette.py IMAGE all dark|light       prints a palette for every style: {"tonalspot": {...}, ...}
"""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image

STYLES = {
    "tonalspot": "tonal-spot", "vibrant": "vibrant", "expressive": "expressive", "fidelity": "fidelity",
    "content": "content", "fruitsalad": "fruit-salad", "rainbow": "rainbow", "neutral": "neutral",
    "monochrome": "monochrome",
}


def camel(name):
    first, *rest = name.split("_")
    return first + "".join(word.capitalize() for word in rest)


def palette(image, style, mode, config):
    result = subprocess.run(
        ["matugen", "image", image, "--type", "scheme-" + STYLES[style], "--mode", mode, "--json", "strip",
         "--prefer", "saturation", "--dry-run", "--quiet", "--config", config],
        capture_output=True, text=True, timeout=20)
    if result.returncode != 0:
        sys.exit("palette: " + result.stderr.strip()[:500])
    colours = json.loads(result.stdout)["colors"]
    return {camel(name): value[mode]["color"] for name, value in colours.items()}


def main():
    image, style, mode = sys.argv[1:4]
    if style != "all" and style not in STYLES or mode not in ("dark", "light"):
        sys.exit(__doc__)
    with tempfile.TemporaryDirectory(prefix="nakazora-palette-") as folder:
        # matugen would read the person's own configuration and refuses an empty one
        config = Path(folder) / "config.toml"
        config.write_text("[config]\n[templates]\n")
        # the colours of a large picture don't change when it is small, and this is much faster
        small = Path(folder) / "image.png"
        with Image.open(image) as picture:
            picture = picture.convert("RGB")
            picture.thumbnail((128, 128))
            picture.save(small)
        if style == "all":
            print(json.dumps({name: palette(small, name, mode, config) for name in STYLES}))
        else:
            print(json.dumps(palette(small, style, mode, config)))


main()
