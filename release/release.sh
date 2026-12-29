#!/bin/bash
# Publishes a new version: checks, tests, builds, signs, asks, uploads.
# usage: release/release.sh VERSION "What is new, in one line"
# Every installed Nakazora takes the new version by itself, usually within a few hours.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."

version=${1:-}
notes=${2:-}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && -n $notes ]] || { sed -n 2,3p "$0" >&2; exit 2; }
repo=Nrl69/nakazora-desktop

step() { printf '\n\033[1m%s\033[0m\n' "$*"; }
stop() { printf '\n%s\n' "$*" >&2; exit 1; }

[ "$(git branch --show-current)" = main ] || stop "Versions are made from the branch main."
[ -z "$(git status --porcelain)" ] || stop "There are changes that are not committed."
git fetch --quiet origin
[ "$(git rev-parse HEAD)" = "$(git rev-parse '@{upstream}')" ] || stop "This isn't the version on GitHub. Push or pull first."
last=$(gh release view --repo $repo --json tagName --jq .tagName 2> /dev/null | tr -d v || true)
if [ -n "$last" ]; then
    # installed copies only take a higher number
    [ "$last" != "$version" ] && [ "$(printf '%s\n' "$last" "$version" | sort -V | tail -1)" = "$version" ] ||
        stop "The last version is $last, so this one needs a higher number."
fi

step "Settings of Hyprland"
Hyprland --verify-config -c "$PWD/hypr/hyprland.lua" > /dev/null || stop "Hyprland finds mistakes: Hyprland --verify-config -c hypr/hyprland.lua"

step "Build"
release/build.sh "$version" "$notes"

step "Tests"
for app in files monitor; do
    cmake --build build/release/$app -j "${JOBS:-$(nproc)}"
    ctest --test-dir build/release/$app --no-tests=error --output-on-failure
done

step "Private details"
release/privacy-check.sh

step "Signature"
release/sign.sh

step "Version $version"
echo "$notes"
ls -lh dist
echo
read -r -p "Publish it for everyone? Type the version number: " answer
[ "$answer" = "$version" ] || stop "Nothing was published."
gh release create "v$version" --repo $repo --target "$(git rev-parse HEAD)" --title "Nakazora $version" --notes "$notes" \
    dist/install.sh dist/manifest.json dist/manifest.sig "dist/nakazora-desktop-$version-x86_64.tar.zst"
