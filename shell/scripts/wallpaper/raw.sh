#!/bin/sh
# Makes the plain pictures scripts/wallpaper/wallpaper shows. usage: raw.sh <picture> <folder> <WxH>...
# Prints "<WxH>\t<file>" per size. The file covers that size exactly (cropped in the middle) and is reused next
# time, so a start doesn't have to decode anything. Files of earlier wallpapers are removed.
pic="$1"; dir="$2"; shift 2
mkdir -p "$dir" || exit 1
key=$(stat -Lc '%n %Y %s' "$pic" | md5sum | cut -c1-16)
[ -r "$pic" ] || { echo "raw.sh: can't read the wallpaper" >&2; exit 1; }
for size in "$@"; do
    out="$dir/$key-$size.bgrx"
    if [ ! -f "$out" ]; then
        # written under another name first: a half-made file must never be shown
        magick "$pic[0]" -background black -alpha remove -colorspace sRGB -resize "$size^" -gravity center -extent "$size" -depth 8 "BGRA:$out.$$" &&
            mv "$out.$$" "$out" || { rm -f "$out.$$"; exit 1; }
    fi
    printf '%s\t%s\n' "$size" "$out"
done
for f in "$dir"/*.bgrx; do
    case "$f" in "$dir/$key-"*) ;; *) rm -f "$f" ;; esac
done
