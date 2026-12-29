#!/bin/sh
# Builds scripts/wallpaper/wallpaper (needs gcc, wayland and wayland-protocols).
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
wp=/usr/share/wayland-protocols
src=""
for x in wlr-layer-shell:wlr-layer-shell.xml viewporter:$wp/stable/viewporter/viewporter.xml cursor-shape:$wp/staging/cursor-shape/cursor-shape-v1.xml \
         tablet:$wp/stable/tablet/tablet-v2.xml xdg-shell:$wp/stable/xdg-shell/xdg-shell.xml; do
    wayland-scanner client-header "${x#*:}" "$tmp/${x%%:*}.h"
    wayland-scanner private-code "${x#*:}" "$tmp/${x%%:*}.c"
    src="$src $tmp/${x%%:*}.c"
done
gcc -O2 -s -Wall -Wextra -I"$tmp" -o wallpaper wallpaper.c $src -lwayland-client
