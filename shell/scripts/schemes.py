#!/usr/bin/env python3
"""Prints the named colour schemes (assets/schemes/NAME/FLAVOUR/MODE.txt) as JSON:
[{"id": "rosepine/main/dark", "label": "rosepine", "mode": "dark", "colours": {"primary": "rrggbb", ...}}]
"""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "assets/schemes"
MAIN_FLAVOURS = ("default", "medium", "main")     # not worth mentioning in the label

schemes = []
for file in sorted(ROOT.glob("*/*/*.txt")):
    name, flavour, mode = file.parent.parent.name, file.parent.name, file.stem
    lines = (line.split(None, 1) for line in file.read_text().splitlines() if line.strip())
    schemes.append({
        "id": f"{name}/{flavour}/{mode}",
        "label": name if flavour in MAIN_FLAVOURS else f"{name}-{flavour}",
        "mode": mode,
        "colours": {key: value.strip().lower() for key, value in lines},
    })
print(json.dumps(schemes))
