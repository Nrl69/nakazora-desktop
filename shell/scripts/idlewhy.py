#!/usr/bin/env python3
"""Append one line to the idle log: the time, the shell's message, and the windows Hyprland reports as
keeping the computer awake (inhibiting idle, or tagged as games by your window rules).

usage: idlewhy.py LOGFILE MESSAGE
"""
import json
import subprocess
import sys
import time

log, msg = sys.argv[1], " ".join(sys.argv[2:])
try:
    out = subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=5).stdout
    clients = json.loads(out or "[]")
except Exception:
    clients = []

awake = []
for c in clients:
    game = any(t.startswith("game") for t in c.get("tags") or [])
    if c.get("inhibitingIdle") or game:
        title = (c.get("title") or "").replace("\n", " ")[:60]
        awake.append(f'{c.get("class")} "{title}"' + (" (game rule)" if game else ""))

line = time.strftime("%Y-%m-%d %H:%M:%S") + "  " + msg
if awake:
    line += "  | windows keeping it awake: " + "; ".join(awake)
elif "held back" in msg or "restarted" in msg:
    line += "  | no window says it's inhibiting idle right now"

with open(log, "a") as f:
    f.write(line + "\n")
