#!/usr/bin/env python3
# Cursor themes for Settings > Cursor.
# Adapted from HyprMod (GPL-3.0).
#
# Usage: cursor-preview.py <cache-dir> [size]
# Prints a JSON array, sorted by display name (case-insensitive):
#   [{ "name", "display", "path", "xcursor", "hyprcursor", "preview", "sizes" }]
#   name        theme directory name (what XCURSOR_THEME / HYPRCURSOR_THEME take)
#   display     Name= from index.theme [Icon Theme], else the directory name
#   xcursor     has cursors/            hyprcursor   has manifest.hl, manifest.toml or hyprcursors/
#   preview     PNG (size x size) of the default pointer, cached in <cache-dir>; "" if there is none
#   sizes       nominal sizes in the pointer file
# Stdlib only. Never fails: a broken theme just gets no preview.
import configparser
import hashlib
import json
import os
import struct
import sys
import zlib
from pathlib import Path

MAGIC = b"Xcur"
IMAGE_TYPE = 0xFFFD0002
POINTERS = ("default", "left_ptr", "arrow", "top_left_arrow")
ALPHA_MIN = 8
CACHE_VERSION = "v1"


def search_dirs() -> list[Path]:
    home = Path.home()
    dirs = [home / ".icons", home / ".local" / "share" / "icons"]
    for d in (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":"):
        if d:
            dirs.append(Path(d) / "icons")
    return dirs


def index_theme(theme_dir: Path) -> dict:
    """[Icon Theme] section of index.theme ({} if missing or unreadable)."""
    f = theme_dir / "index.theme"
    if not f.is_file():
        return {}
    p = configparser.RawConfigParser(strict=False, interpolation=None)
    p.optionxform = str
    try:
        p.read(f, encoding="utf-8")
    except (OSError, configparser.Error, UnicodeDecodeError):
        return {}
    if not p.has_section("Icon Theme"):
        return {}
    return dict(p.items("Icon Theme"))


# ── XCursor ─────────────────────────────────────────────
def frames(path: Path):
    """(data, {nominal_size: (width, height, pixel_offset)}), first frame per size."""
    data = path.read_bytes()
    if len(data) < 16 or data[:4] != MAGIC:
        return data, {}
    header, _version, ntoc = struct.unpack_from("<III", data, 4)
    toc = max(16, header)
    out = {}
    for i in range(ntoc):
        off = toc + i * 12
        if off + 12 > len(data):
            break
        ctype, nominal, pos = struct.unpack_from("<III", data, off)
        if ctype != IMAGE_TYPE or nominal in out or pos + 36 > len(data):
            continue
        w, h = struct.unpack_from("<II", data, pos + 16)
        if w == 0 or h == 0 or pos + 36 + w * h * 4 > len(data):
            continue
        out[nominal] = (w, h, pos + 36)
    return data, out


def find_in(theme_dir: Path, name: str, visited: set):
    """The cursor file `name` of a theme, following Inherits= (theme's parent dir first, then the search dirs)."""
    theme_dir = theme_dir.resolve()
    if theme_dir in visited:
        return None
    visited.add(theme_dir)
    f = theme_dir / "cursors" / name
    if f.is_file():
        data, fr = frames(f)
        if fr:
            return f.resolve(), data, fr
    inherits = [p.strip() for p in index_theme(theme_dir).get("Inherits", "").split(",") if p.strip()]
    for parent in inherits:
        for base in (theme_dir.parent, *search_dirs()):
            c = base / parent
            if c.is_dir() and c.resolve() not in visited:
                hit = find_in(c, name, visited)
                if hit:
                    return hit
    return None


def find_pointer(theme_dir: Path):
    for name in POINTERS:
        hit = find_in(theme_dir, name, set())
        if hit:
            return hit
    return None


def pick(sizes, target: int) -> int:
    """Nominal size closest to target, preferring sizes >= target."""
    pool = [s for s in sizes if s >= target] or list(sizes)
    return min(pool, key=lambda s: (abs(s - target), s))


def render(data: bytes, w: int, h: int, off: int, target: int) -> bytes:
    """Crop to alpha > 8, pad to a centred square, nearest-neighbour scale to target, straight RGBA."""
    minx, miny, maxx, maxy = w, h, -1, -1
    for y in range(h):
        row = off + y * w * 4
        xs = [x for x, a in enumerate(data[row + 3:row + w * 4:4]) if a > ALPHA_MIN]
        if xs:
            minx, maxx = min(minx, xs[0]), max(maxx, xs[-1])
            miny, maxy = min(miny, y), y
    if maxx < 0:
        minx, miny, maxx, maxy = 0, 0, w - 1, h - 1
    cw, ch = maxx - minx + 1, maxy - miny + 1
    side = max(cw, ch)
    ox, oy = (side - cw) // 2, (side - ch) // 2
    out = bytearray(target * target * 4)
    for y in range(target):
        py = y * side // target - oy
        if py < 0 or py >= ch:
            continue
        src_row = off + ((miny + py) * w + minx) * 4
        for x in range(target):
            px = x * side // target - ox
            if px < 0 or px >= cw:
                continue
            s = src_row + px * 4
            b, g, r, a = data[s], data[s + 1], data[s + 2], data[s + 3]
            if a:   # XCursor pixels are premultiplied
                r, g, b = min(255, r * 255 // a), min(255, g * 255 // a), min(255, b * 255 // a)
            d = (y * target + x) * 4
            out[d:d + 4] = bytes((r, g, b, a))
    return bytes(out)


def png(w: int, h: int, rgba: bytes) -> bytes:
    def chunk(kind: bytes, body: bytes) -> bytes:
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)
    raw = b"".join(b"\x00" + rgba[y * w * 4:(y + 1) * w * 4] for y in range(h))
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9))
            + chunk(b"IEND", b""))


def preview(theme_dir: Path, cache: Path | None, target: int):
    """(png path or "", nominal sizes of the pointer)."""
    hit = find_pointer(theme_dir)
    if not hit:
        return "", []
    path, data, fr = hit
    sizes = sorted(fr)
    if cache is None:
        return "", sizes
    st = path.stat()
    key = hashlib.sha1(f"{CACHE_VERSION}:{path}:{st.st_mtime_ns}:{st.st_size}:{target}".encode()).hexdigest()[:16]
    out = cache / f"{key}.png"
    if not out.is_file():
        w, h, off = fr[pick(sizes, target)]
        tmp = cache / f".{key}.{os.getpid()}.tmp"
        tmp.write_bytes(png(target, target, render(data, w, h, off, target)))
        os.replace(tmp, out)
    return str(out), sizes


# ── discovery ───────────────────────────────────────────
def discover(cache: Path | None, target: int) -> list[dict]:
    seen: dict[str, dict] = {}
    for base in search_dirs():
        try:
            entries = sorted(base.iterdir()) if base.is_dir() else []
        except OSError:
            continue
        for d in entries:
            try:
                if d.name in seen or not d.is_dir():
                    continue
                has_x = (d / "cursors").is_dir()
                has_h = (d / "manifest.hl").is_file() or (d / "manifest.toml").is_file() or (d / "hyprcursors").is_dir()
                if not (has_x or has_h):
                    continue
                t = {"name": d.name, "display": index_theme(d).get("Name") or d.name, "path": str(d.absolute()),
                     "xcursor": has_x, "hyprcursor": has_h, "preview": "", "sizes": []}
                seen[d.name] = t
            except OSError:
                continue
            try:
                t["preview"], t["sizes"] = preview(d, cache, target)
            except Exception:
                t["preview"], t["sizes"] = "", []
    return sorted(seen.values(), key=lambda t: t["display"].lower())


def main() -> None:
    cache = Path(sys.argv[1]) if len(sys.argv) > 1 and sys.argv[1] else None
    try:
        target = max(8, min(256, int(sys.argv[2]))) if len(sys.argv) > 2 else 48
    except ValueError:
        target = 48
    if cache is not None:
        try:
            cache.mkdir(parents=True, exist_ok=True)
        except OSError:
            cache = None
    print(json.dumps(discover(cache, target)))


if __name__ == "__main__":
    main()
