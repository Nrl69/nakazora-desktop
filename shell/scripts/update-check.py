#!/usr/bin/env python3
# Checks for system updates without root and without touching pacman's real database (no partial
# upgrades): checkupdates syncs a private copy of the package lists, paru -Qua asks the AUR, flatpak asks
# its remotes. Also: Arch / CachyOS news since the last full upgrade, updates that fix a known security
# issue (security.archlinux.org), updates that need a reboot, .pacnew files, a pending kernel reboot.
# Prints one JSON object on stdout (services/Updates.qml). Read-only apart from its own cache folder.
import json, os, re, subprocess, sys, time, urllib.request, xml.etree.ElementTree as ET
from datetime import datetime, timezone
from email.utils import parsedate_to_datetime

CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "island")
os.makedirs(CACHE, exist_ok=True)
out = {"time": datetime.now(timezone.utc).isoformat(), "repo": [], "aur": [], "flatpak": [], "news": [],
       "security": [], "reboot": [], "pacnew": [], "rebootPending": False, "lastUpgrade": None, "errors": {}}

def run(cmd, timeout=180, env=None):
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, env=env)
    return p.returncode, p.stdout, p.stderr

ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
def upgrades(text):
    rows = []
    for line in ANSI.sub("", text).splitlines():
        m = re.match(r"^\s*(\S+)\s+(\S+)\s+->\s+(\S+)\s*$", line)   # "name old -> new"; "[ignored]" lines don't match
        if m:
            rows.append({"name": m.group(1), "old": m.group(2), "new": m.group(3)})
    return rows

# ── repo packages ──
try:
    env = dict(os.environ, CHECKUPDATES_DB=os.path.join(CACHE, "checkup-db"))
    rc, so, se = run(["checkupdates", "--nocolor"], env=env)
    if rc in (0, 2):
        out["repo"] = upgrades(so)
    else:
        out["errors"]["repo"] = (se.strip() or "checkupdates failed (%d)" % rc)[-300:]
except Exception as e:
    out["errors"]["repo"] = str(e)

# ── AUR (paru) ──
if subprocess.run(["sh", "-c", "command -v paru"], capture_output=True).returncode == 0:
    try:
        rc, so, se = run(["paru", "-Qua", "--color", "never"], timeout=300)
        if rc in (0, 1):
            out["aur"] = upgrades(so)
        else:
            out["errors"]["aur"] = (se.strip() or "paru failed (%d)" % rc)[-300:]
    except Exception as e:
        out["errors"]["aur"] = str(e)

# ── Flatpak ──
if subprocess.run(["sh", "-c", "command -v flatpak"], capture_output=True).returncode == 0:
    for scope in ("--system", "--user"):
        try:
            rc, so, se = run(["flatpak", "remote-ls", scope, "--updates", "--columns=ref,version,origin"], timeout=120)
            if rc != 0:
                out["errors"]["flatpak"] = (se.strip() or "flatpak failed")[-300:]
                continue
            for line in so.splitlines():
                f = line.split("\t")
                if len(f) >= 1 and f[0].strip():
                    ref = f[0].strip()           # app/org.x.Y/x86_64/stable or runtime/...
                    parts = ref.split("/")
                    out["flatpak"].append({"name": parts[1] if len(parts) > 1 else ref, "kind": parts[0], "branch": parts[3] if len(parts) > 3 else "",
                                           "new": (f[1].strip() if len(f) > 1 else ""), "origin": (f[2].strip() if len(f) > 2 else ""),
                                           "scope": scope.strip("-")})
        except Exception as e:
            out["errors"]["flatpak"] = str(e)

# ── last full upgrade (pacman.log) ──
last = None
try:
    with open("/var/log/pacman.log", errors="replace") as f:
        for line in f:
            if "[PACMAN] starting full system upgrade" in line:
                last = line[1:line.index("]")]
    if last:
        out["lastUpgrade"] = datetime.strptime(last, "%Y-%m-%dT%H:%M:%S%z").isoformat()
except Exception as e:
    out["errors"]["log"] = str(e)
since = datetime.fromisoformat(out["lastUpgrade"]) if out["lastUpgrade"] else None

# ── news since then ──
def fetch(url, timeout=15):
    req = urllib.request.Request(url, headers={"User-Agent": "nakazora-desktop"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()
for source, url in (("Arch Linux", "https://archlinux.org/feeds/news/"), ("CachyOS", "https://discuss.cachyos.org/c/announcements/5.rss")):
    try:
        root = ET.fromstring(fetch(url))
        for item in root.iter("item"):
            title = (item.findtext("title") or "").strip()
            link = (item.findtext("link") or "").strip()
            date = parsedate_to_datetime(item.findtext("pubDate"))
            if since is None or date > since:
                out["news"].append({"source": source, "title": title, "link": link, "date": date.isoformat()})
    except Exception as e:
        out["errors"]["news"] = "%s: %s" % (source, e)
out["news"].sort(key=lambda n: n["date"], reverse=True)

# ── updates that fix a known security issue ──
def vercmp(a, b):
    return int(subprocess.run(["vercmp", a, b], capture_output=True, text=True).stdout.strip() or 0)
if out["repo"]:
    try:
        issues = json.loads(fetch("https://security.archlinux.org/issues/all.json", timeout=30))
        pending = {u["name"]: u for u in out["repo"]}
        for avg in issues:
            fixed = avg.get("fixed")
            if not fixed:
                continue
            for pkg in avg.get("packages", []):
                u = pending.get(pkg)
                if u and vercmp(u["old"], fixed) < 0 <= vercmp(u["new"], fixed):
                    out["security"].append({"name": pkg, "avg": avg["name"], "severity": avg.get("severity", ""),
                                            "type": avg.get("type", ""), "issues": len(avg.get("issues", []))})
    except Exception as e:
        out["errors"]["security"] = str(e)

# ── updates that want a reboot (CachyOS's own reboot hook list, plus glibc) ──
REBOOT = re.compile(r"^(linux(-[a-z0-9-]+)?|linux-firmware(-[a-z0-9]+)?|[a-z0-9]+-ucode|nvidia(-[a-z0-9-]+)?|lib32-nvidia-utils|"
                    r"mesa|lib32-mesa|systemd(-[a-z0-9-]+)?|glibc|lib32-glibc|wayland|mkinitcpio(-[a-z0-9-]+)?|dracut|booster|"
                    r"cryptsetup|btrfs-progs|grub|limine)$")
out["reboot"] = [u["name"] for u in out["repo"] if REBOOT.match(u["name"]) and not re.search(r"-(headers|docs|api-headers)$", u["name"])]

# ── after-update leftovers ──
try:
    rc, so, se = run(["pacdiff", "-o"], timeout=60)
    out["pacnew"] = [l.strip() for l in so.splitlines() if l.strip()]
except Exception as e:
    out["errors"]["pacnew"] = str(e)
out["rebootPending"] = not os.path.isdir("/usr/lib/modules/" + os.uname().release)

json.dump(out, sys.stdout)
