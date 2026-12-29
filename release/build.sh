#!/bin/bash
# Builds everything a release contains into dist/tree and packs it.
# usage: release/build.sh VERSION [NOTES]
# Result: dist/nakazora-desktop-VERSION-x86_64.tar.zst and dist/manifest.json (still to be signed)
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."

version=${1:?usage: release/build.sh VERSION [NOTES]}
notes=${2:-}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "VERSION looks like 1.2.3" >&2; exit 2; }
jobs=${JOBS:-$(nproc)}
tree=dist/tree
archive=nakazora-desktop-$version-x86_64.tar.zst

rm -rf dist
mkdir -p "$tree"

# the desktop: scripts and settings, as they are in the project
cp -r bin hypr session share shell systemd packages.txt LICENSE THIRD-PARTY.md "$tree/"
echo "$version" > "$tree/VERSION"
find "$tree" -name __pycache__ -prune -exec rm -r {} +

# the shell's two small C programs
cc -O2 -Wall -o "$tree/shell/scripts/padwatch" shell/scripts/padwatch.c
"$tree/shell/scripts/wallpaper/build.sh"

# the apps
for app in files monitor; do
    cmake -S apps/$app -B build/release/$app -G Ninja -DCMAKE_BUILD_TYPE=Release -DNAKAZORA_VERSION="$version"
done
cmake --build build/release/files -j "$jobs" --target starfiles starview starview-save
cmake --build build/release/monitor -j "$jobs" --target nakazora-monitor
install -m755 -s build/release/files/{starfiles,starview,starview-save} build/release/monitor/nakazora-monitor "$tree/bin/"

tar -C "$tree" --sort=name --owner=0 --group=0 --numeric-owner -cf - . | zstd -q -19 -T"$jobs" -o "dist/$archive"

python3 - "$version" "$archive" "$notes" <<'PY'
import hashlib, json, sys
from pathlib import Path

version, archive, notes = sys.argv[1:]
data = Path("dist", archive).read_bytes()
packages = [line for line in Path("packages.txt").read_text().split("\n") if line and not line.startswith("#")]
# install.sh reads the simple values line by line, so every entry stays on a line of its own
Path("dist/manifest.json").write_text(json.dumps({
    "version": version, "file": archive, "sha256": hashlib.sha256(data).hexdigest(), "size": len(data),
    "notes": notes, "packages": packages}, indent=2) + "\n")
PY
cp install.sh dist/
rm -rf "$tree"
ls -l dist
