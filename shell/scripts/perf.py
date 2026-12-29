#!/usr/bin/env python3
"""Prints one JSON line of system numbers every 5 seconds, for services/Perf.qml."""
import json
import os
import subprocess
import time
from pathlib import Path

INTERVAL = 5
CPU_SENSORS = ("coretemp", "k10temp", "zenpower")


def cpu_times():
    """(all, idle) ticks since the computer started"""
    with open("/proc/stat", encoding="ascii") as stat:
        ticks = [int(value) for value in stat.readline().split()[1:]]
    return sum(ticks), ticks[3] + ticks[4]


def cpu_temp():
    for sensor in Path("/sys/class/hwmon").iterdir():
        try:
            if (sensor / "name").read_text().strip() in CPU_SENSORS:
                return int((sensor / "temp1_input").read_text()) / 1000
        except (OSError, ValueError):
            continue
    return None


def memory():
    with open("/proc/meminfo", encoding="ascii") as meminfo:
        info = {name: int(value.split()[0]) * 1024 for name, value in (line.split(":") for line in meminfo)}
    return {"memTotal": info["MemTotal"], "memUsed": info["MemTotal"] - info["MemAvailable"],
            "swapTotal": info["SwapTotal"], "swapUsed": info["SwapTotal"] - info["SwapFree"]}


def disks():
    command = ["df", "-B1", "--output=source,target,size,used,fstype"]
    for kind in ("tmpfs", "devtmpfs", "efivarfs", "overlay"):
        command += ["-x", kind]
    try:
        lines = subprocess.run(command, capture_output=True, text=True, timeout=3).stdout.splitlines()[1:]
    except (OSError, subprocess.TimeoutExpired):
        return []
    found = {}
    for line in lines:
        parts = line.split()
        if len(parts) < 5 or parts[1].startswith(("/boot", "/efi", "/run", "/var/", "/tmp")):
            continue
        # btrfs mounts one device several times
        found.setdefault(parts[0], {"mount": parts[1], "size": int(parts[2]), "used": int(parts[3]), "fs": parts[4]})
    return list(found.values())


def main():
    parent = os.getppid()
    total, idle = cpu_times()
    drives, turn = [], 0
    time.sleep(0.5)
    while os.getppid() == parent:
        last_total, last_idle = total, idle
        total, idle = cpu_times()
        busy = 1 - (idle - last_idle) / max(1, total - last_total)
        if turn % 12 == 0:      # once a minute: a network drive can take its time to answer
            drives = disks()
        turn += 1
        with open("/proc/uptime", encoding="ascii") as uptime:
            seconds = float(uptime.read().split()[0])
        print(json.dumps({"cpu": round(100 * busy, 1), "temp": cpu_temp(), "uptime": seconds, "disks": drives, **memory()}),
              flush=True)
        time.sleep(INTERVAL)


main()
