#!/usr/bin/env python3
# Prints the CURRENT value of every option in data/hypr-options.json as JSON {key: value},
# read from the running Hyprland with one `hyprctl -j --batch getoption ...` call. Read-only.
import json, os, re, subprocess, sys

here = os.path.dirname(os.path.abspath(__file__))
schema = json.load(open(os.path.join(here, "..", "data", "hypr-options.json")))
keys = [o["key"] for g in schema["groups"] for s in g["sections"] for o in s["options"]]
res = subprocess.run(["hyprctl", "-j", "--batch", "; ".join("getoption " + k for k in keys)],
                     capture_output=True, text=True, timeout=10).stdout
out = {}
dec = json.JSONDecoder()
i = 0
while i < len(res):
    m = re.compile(r"\{").search(res, i)
    if not m:
        break
    try:
        obj, end = dec.raw_decode(res, m.start())
    except json.JSONDecodeError:
        i = m.start() + 1
        continue
    i = end
    k = obj.get("option")
    if not k:
        continue
    for t in ("int", "float", "str", "vec2", "gradient", "bool", "custom"):
        if t in obj:
            v = obj[t]
            if t == "gradient":   # "e6c6c6c6 0deg" -> "rgba(c6c6c6e6) 0deg"; zeros at the front are left out
                parts = [p.zfill(8) if re.fullmatch(r"[0-9a-fA-F]{1,8}", p) else p for p in v.split()]
                v = " ".join(f"rgba({p[2:]}{p[:2]})" if re.fullmatch(r"[0-9a-fA-F]{8}", p) else p for p in parts)
            out[k] = "" if v == "[[EMPTY]]" else v   # how Hyprland writes an empty text
            break
    out.setdefault(k, obj.get("css"))
print(json.dumps(out))
