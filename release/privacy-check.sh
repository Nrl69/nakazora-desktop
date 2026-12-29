#!/bin/bash
# Looks for private details in everything that would be published: the files git tracks, the commit history and,
# when it is built, the archive in dist/.
# usage: release/privacy-check.sh      ends with an error if it finds something
#
# Your own words (names, addresses, devices) are not in the project. They come from
# ~/.config/nakazora-release/private-words, one regular expression per line; lines starting with # are skipped.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."

words=${NAKAZORA_PRIVATE_WORDS:-$HOME/.config/nakazora-release/private-words}
[ -r "$words" ] || { echo "$words is missing: list your private words there first" >&2; exit 2; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

{
    grep -vE '^(#|$)' "$words"
    # any home folder but the made-up ones of tests and pictures
    echo '/home/(?!friend\b|me\b|user\b|test\b|x\b)[a-z][a-z0-9_-]*'
    # e-mail addresses, except GitHub's own no-reply ones and the ones in licence texts
    echo '[A-Za-z0-9._%+-]+@(?!users\.noreply\.github\.com|example\.)[A-Za-z0-9-]+\.(com|net|org|me|io|dev)\b'
    # keys and access tokens
    echo 'BEGIN [A-Z ]*PRIVATE KEY'
    echo '\b(gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|sk-[A-Za-z0-9_-]{30,}|AKIA[A-Z0-9]{16})\b'
} > "$work/patterns"
# every line in a group of its own, so that (?i) in one doesn't reach the next
pattern=$(sed 's/.*/(?:&)/' "$work/patterns" | paste -sd'|')

# report TITLE: shows what arrives on standard input, if anything does. It is the end of a pipe and so runs in a
# process of its own: the result is kept in a file.
report() {
    local lines
    lines=$(cat)
    [ -n "$lines" ] || return 0
    printf '\n%s\n%s\n' "$1" "$lines"
    touch "$work/found"
}

git ls-files -z --cached --others --exclude-standard |
    xargs -0 grep -HnoP --binary-files=text -e "$pattern" -- 2> /dev/null |
    grep -vE '(^|/)(LICENSE[^:]*|OFL[^:]*):' | cut -c1-200 | report "In the files:" || true
git ls-files --cached --others --exclude-standard | grep -P "$pattern" | report "In file names:" || true
git log --format='%h %an <%ae> %cn <%ce> %s %b' 2> /dev/null | grep -vE '^Co-Authored-By: [^<]+ <noreply@anthropic\.com>$' |
    grep -P "$pattern" | cut -c1-200 | report "In the commits:" || true

for archive in dist/nakazora-desktop-*.tar.zst; do
    [ -e "$archive" ] || continue
    rm -rf "$work/tree"
    mkdir "$work/tree"
    tar -C "$work/tree" -xf "$archive"
    (cd "$work/tree" && grep -rnoP --binary-files=text -e "$pattern" . 2> /dev/null) |
        grep -vE '/(LICENSE|OFL)[^:]*:' | cut -c1-200 | report "In $archive:" || true
done

# pictures can carry the place and the program they were made with
if command -v exiv2 > /dev/null; then
    git ls-files --cached --others --exclude-standard | grep -iE '\.(png|jpe?g|webp)$' | while read -r picture; do
        exiv2 -g Exif.Photo -g Exif.GPSInfo -g Exif.Image.Artist -Pkt "$picture" 2> /dev/null | sed "s|^|$picture: |" || true
    done | report "In picture details:" || true
fi

if [ -e "$work/found" ]; then
    printf '\nNothing may be published like this.\n'
    exit 1
fi
echo "No private details found."
