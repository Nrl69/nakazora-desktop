#!/bin/sh
# Lists the pictures of the wallpaper picker, one per line: PICTURE<tab>THUMBNAIL. Missing thumbnails are made.
# Starts with the line "missing" when the first folder can't be opened.
# usage: thumbs.sh THUMBNAIL_FOLDER PICTURE_FOLDER...
thumbs=$1
shift
mkdir -p "$thumbs"
[ -r "$1/." ] || echo missing
for folder in "$@"; do
    [ -d "$folder" ] || continue
    find -L "$folder" -maxdepth 1 -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) | sort
done | while IFS= read -r picture; do
    thumb="$thumbs/$(printf '%s' "$picture" | md5sum | cut -c1-16).jpg"
    [ -f "$thumb" ] || magick "${picture}[0]" -thumbnail '400x225^' -gravity center -extent 400x225 -quality 85 "$thumb"
    printf '%s\t%s\n' "$picture" "$thumb"
done
