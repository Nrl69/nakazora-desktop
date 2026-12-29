#!/usr/bin/env python3
# apps-list.py: what Settings → Apps shows, as JSON on stdout:
#   { "apps": [...], "packages": [...] }
# apps:     programs with a launcher entry (pacman/AUR packages that ship a .desktop file, Flatpak apps,
#           AppImages with an entry in ~/.local/share/applications)
# packages: packages installed by hand that have no launcher entry (command-line tools and the like)
# each item: { source: "repo"|"aur"|"flatpak"|"appimage", id, name, icon, desc, size (bytes),
#              installed (unix time, 0 = unknown), hidden, neededBy: [packages], protected }
# id is what scripts/apps-remove.sh takes: the package name, the Flatpak id, or the .desktop file's name.
import glob
import json
import os
import re
import subprocess
import sys

HOME = os.path.expanduser("~")
# packages the desktop or the system can't run without: listed, never offered for removal
PROTECTED = re.compile(
    r"^(base|base-devel|linux($|-).*|.*-keyring|systemd.*|pacman.*|glibc|bash|fish|zsh|sudo|grub|limine.*|refind|"
    r"efibootmgr|mkinitcpio.*|dracut|booster|networkmanager|iwd|nvidia.*|mesa|hyprland.*|quickshell.*|sddm.*|plymouth.*|"
    r"uwsm|pipewire.*|wireplumber|cachyos-.*|amd-ucode|intel-ucode|btrfs-progs|e2fsprogs|dosfstools|ntfs-3g|coreutils|"
    r"util-linux|paru|flatpak|xdg-desktop-portal.*|kitty|python|expac|app2unit|polkit.*|dbus.*|openssh|tailscale)$")
# what Nakazora itself needs: the list the installer uses
try:
    with open(os.path.join(os.path.dirname(os.path.realpath(__file__)), "../../packages.txt")) as f:
        NEEDED = {line.strip() for line in f if line.strip() and not line.startswith("#")}
except OSError as e:
    print(f"apps-list: packages.txt: {e}", file=sys.stderr)
    NEEDED = set()


def run(cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, env={**os.environ, "LC_ALL": "C"}).stdout
    except OSError as e:
        print(f"apps-list: {cmd[0]}: {e}", file=sys.stderr)
        return ""


def desktop(path):
    """The [Desktop Entry] keys of a .desktop file that the list needs."""
    out = {}
    try:
        with open(path, errors="replace") as f:
            main = False
            for line in f:
                line = line.strip()
                if line.startswith("["):
                    if main:
                        break
                    main = line == "[Desktop Entry]"
                elif main and "=" in line:
                    k, v = line.split("=", 1)
                    if k in ("Name", "Icon", "Comment", "NoDisplay", "Exec", "Type"):
                        out[k] = v
    except OSError as e:
        print(f"apps-list: {path}: {e}", file=sys.stderr)
    return out


def human_bytes(text):
    m = re.match(r"([\d.,]+)\s*([kMGT]?)i?B", text.strip())
    if not m:
        return 0
    return int(float(m.group(1).replace(",", ".")) * {"": 1, "k": 1e3, "M": 1e6, "G": 1e9, "T": 1e12}[m.group(2)])


# ── pacman: every installed package, and which ones ship a launcher entry ──
pkgs = {}
for line in run(["expac", "-Q", "--timefmt=%s", "%n\t%m\t%l\t%w\t%d\t%N"]).splitlines():
    p = line.split("\t")
    if len(p) == 6:
        pkgs[p[0]] = {"size": int(p[1]), "installed": int(p[2]), "explicit": p[3] == "explicit", "desc": p[4],
                      "neededBy": p[5].split()}
foreign = set(run(["pacman", "-Qmq"]).split())

entries = {}    # package -> its .desktop files
for files in glob.glob("/var/lib/pacman/local/*/files"):
    name = re.sub(r"-[^-]+-[^-]+$", "", os.path.basename(os.path.dirname(files)))
    try:
        with open(files, errors="replace") as f:
            for line in f:
                if line.startswith("usr/share/applications/") and line.rstrip().endswith(".desktop"):
                    entries.setdefault(name, []).append("/" + line.rstrip())
    except OSError as e:
        print(f"apps-list: {files}: {e}", file=sys.stderr)


def package_item(name, info, shown):
    return {"source": "aur" if name in foreign else "repo", "id": name, "name": shown.get("Name", name),
            "icon": shown.get("Icon", ""), "desc": info["desc"], "size": info["size"], "installed": info["installed"],
            "hidden": shown.get("NoDisplay", "") == "true", "neededBy": info["neededBy"],
            "protected": name in NEEDED or bool(PROTECTED.match(name))}


apps, packages = [], []
for name, info in pkgs.items():
    ds = [d for d in (desktop(p) for p in entries.get(name, [])) if d.get("Type", "Application") == "Application"]
    if ds:
        # the entry the launcher shows, if there is one, names the app
        apps.append(package_item(name, info, next((d for d in ds if d.get("NoDisplay") != "true"), ds[0])))
    elif info["explicit"]:
        packages.append(package_item(name, info, {}))

# ── Flatpak apps ──
for line in run(["flatpak", "list", "--app", "--columns=application,name,size,installation,description"]).splitlines():
    p = line.split("\t")
    if len(p) < 4 or not p[0]:
        continue
    d = {}
    for base in (HOME + "/.local/share/flatpak", "/var/lib/flatpak"):
        path = f"{base}/exports/share/applications/{p[0]}.desktop"
        if os.path.exists(path):
            d = desktop(path)
            break
    apps.append({"source": "flatpak", "id": p[0], "name": p[1] or p[0], "icon": d.get("Icon", p[0]),
                 "desc": p[4] if len(p) > 4 else "", "size": human_bytes(p[2]), "installed": 0,
                 "hidden": d.get("NoDisplay", "") == "true", "neededBy": [], "protected": False})

# ── AppImages with a launcher entry of their own ──
for path in glob.glob(HOME + "/.local/share/applications/*.desktop"):
    d = desktop(path)
    m = re.match(r'"?(/[^"]*?\.AppImage)"?(\s|$)', d.get("Exec", ""), re.I)
    if not m or not os.path.isfile(m.group(1)):
        continue
    st = os.stat(m.group(1))
    apps.append({"source": "appimage", "id": os.path.basename(path), "name": d.get("Name", os.path.basename(m.group(1))),
                 "icon": d.get("Icon", ""), "desc": m.group(1).replace(HOME, "~", 1), "size": st.st_size,
                 "installed": int(st.st_mtime), "hidden": d.get("NoDisplay", "") == "true", "neededBy": [],
                 "protected": False})

json.dump({"apps": apps, "packages": packages}, sys.stdout)
