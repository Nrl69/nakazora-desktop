#!/bin/sh
# folder-index.sh <out-file> [place…]
# Builds the launcher's folder list: one absolute folder path per line, each ending in "/".
# The launcher never scans while you type; it only greps this file (services/Launcher.qml).
#
# Depth is limited on purpose: a full walk of large NTFS drives fills the kernel's file cache with
# hundreds of MB. Home is walked 6 levels deep, folders that home links to (e.g. on another
# drive) 5 levels, each place given after the out-file (a drive, a big folder) 4 levels.
# FOLDER_SKIP: folder names, one per line, whose contents are left out (the folders themselves stay).
out="$1"
[ -n "$out" ] || { echo "usage: folder-index.sh <out-file> [place…]" >&2; exit 2; }
shift
command -v fd >/dev/null || { echo "folder-index: fd is not installed" >&2; exit 3; }
tmp="$out.tmp.$$"
trap 'rm -f "$tmp"' EXIT

walk() {   # walk <depth> <dir>
    nice -n 19 ionice -c 3 fd --type d --one-file-system --max-depth "$1" \
        --exclude node_modules --exclude '$RECYCLE.BIN' --exclude 'System Volume Information' \
        --exclude __pycache__ --exclude steamapps --exclude compatdata \
        . "$2" 2>/dev/null
}

# folders that home links to are listed under their home name only (~/Music, not the link's target too)
linked=""
for l in "$HOME"/*; do
    if [ -L "$l" ] && [ -d "$l" ]; then
        linked="$linked$(readlink -f "$l")/
"
    fi
done

{
    walk 6 "$HOME"
    # folders that home only links to are not followed by the walk above
    for l in "$HOME"/*; do
        if [ -L "$l" ] && [ -d "$l" ]; then
            printf '%s/\n' "$l"
            walk 5 "$l/"
        fi
    done
    for d in "$@"; do
        [ -d "$d" ] && walk 4 "$d"
    done
} | LINKED="$linked" awk '
    BEGIN { n = split(ENVIRON["LINKED"], pre, "\n"); m = split(ENVIRON["FOLDER_SKIP"], skip, "\n") }
    {
        for (i = 1; i <= n; i++)
            if (pre[i] != "" && index($0, pre[i]) == 1) next
        for (i = 1; i <= m; i++) {
            if (skip[i] == "") continue
            at = index($0, "/" skip[i] "/")
            # the line goes on after the skipped name: it is a folder inside it
            if (at > 0 && at + length(skip[i]) + 1 < length($0)) next
        }
        if (!seen[$0]++) print
    }' > "$tmp" || exit 1

mv "$tmp" "$out"
trap - EXIT
wc -l < "$out"
