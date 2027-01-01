#!/bin/bash
# Installs Nakazora Desktop on Arch Linux or CachyOS:
#   curl -fsSL https://github.com/Nrl69/nakazora-desktop/releases/latest/download/install.sh | bash
# Running it again is safe: it repairs the installation and keeps your settings.
# Everything is inside main(), so a download that breaks off half way runs nothing.
set -euo pipefail

RELEASES=${NAKAZORA_RELEASES:-https://github.com/Nrl69/nakazora-desktop/releases}
BASE=$HOME/.local/share/nakazora
# The same key as in share/release.pub. Every version is signed with its secret half.
KEY='-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAfre+igREtctEC9d/ph6qCZ3KpyNr/mBPBPUto/1spyM=
-----END PUBLIC KEY-----'

say() { printf '%s\n' "$*"; }
step() { printf '\n\033[1m%s\033[0m\n' "$*"; }
stop() { printf '\n\033[1;31m%s\033[0m\n' "$*" >&2; exit 1; }

# The script itself arrives on standard input, so questions are read from the terminal.
confirm() {
    [ "${NAKAZORA_YES:-}" = 1 ] && return 0
    local answer
    read -r -p "$1 [Y/n] " answer < /dev/tty || stop "No terminal to ask on. Set NAKAZORA_YES=1 to install without questions."
    [[ -z $answer || $answer == [yY]* ]]
}

# field NAME: one value of manifest.json, which has one entry per line
field() { sed -n "s/^ *\"$1\": \"\{0,1\}\([^\",]*\)\"\{0,1\},\{0,1\}\$/\1/p" "$work/manifest.json"; }

check_system() {
    [ "$EUID" -ne 0 ] || stop "Run this as your normal user, not as root. It asks for your password when it needs it."
    [ "$(uname -m)" = x86_64 ] || stop "Nakazora needs a 64-bit Intel or AMD processor."
    command -v pacman > /dev/null || stop "Nakazora is made for Arch Linux and CachyOS. This system has no pacman."
    for tool in curl openssl bsdtar sudo; do
        command -v $tool > /dev/null || stop "$tool is missing. Install it with: pacman -S $tool"
    done
}

download() {
    step "Downloading Nakazora"
    curl -fsSL "$RELEASES/latest/download/manifest.json" -o "$work/manifest.json" || stop "The download page can't be reached."
    curl -fsSL "$RELEASES/latest/download/manifest.sig" -o "$work/manifest.sig" || stop "The download page can't be reached."
    printf '%s\n' "$KEY" > "$work/key.pub"
    openssl pkeyutl -verify -pubin -inkey "$work/key.pub" -rawin -in "$work/manifest.json" -sigfile "$work/manifest.sig" \
        > /dev/null 2>&1 || stop "The download is not signed with Nakazora's key. Nothing was installed."
    version=$(field version)
    [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || stop "The release information is not valid. Nothing was installed."
    curl -fL --progress-bar "$RELEASES/download/v$version/$(field file)" -o "$work/archive" || stop "The download was interrupted. Try again."
    echo "$(field sha256)  $work/archive" | sha256sum --check --status || stop "The download is damaged. Try again."
    mkdir "$work/tree"
    bsdtar -xf "$work/archive" -C "$work/tree" --no-same-owner
}

explain() {
    mapfile -t packages < <(grep -v '^#' "$work/tree/packages.txt")
    mapfile -t missing < <(pacman -T "${packages[@]}" || true)
    step "Nakazora $version"
    say "Nakazora is added to your login screen. Your current desktop stays installed and keeps its settings."
    say ""
    say "The installer"
    say "  - updates the whole system first (pacman -Syu), then adds ${#missing[@]} packages"
    say "  - adds an entry to the login screen (3 small files in /usr/local)"
    say "  - puts everything else into your home folder"
    say "  - turns on automatic updates of Nakazora"
    say ""
    say "To remove it later: nakazora uninstall"
    say ""
    confirm "Install it?" || { say "Nothing was changed."; exit 0; }
}

install_packages() {
    [ ${#missing[@]} -gt 0 ] || return 0
    step "Packages (your password is needed)"
    local questions=/dev/tty
    [ "${NAKAZORA_YES:-}" = 1 ] && questions=/dev/null
    # Arch supports new packages only together with a full update
    sudo pacman -Syu --needed ${NAKAZORA_YES:+--noconfirm} "${missing[@]}" < $questions ||
        stop "The packages could not be installed, so Nakazora was not installed. Read the message above, then run the installer again."
}

# A package that is new here has its service switched off. NetworkManager is left alone: another program may
# be running the network.
enable_services() {
    local name
    for name in bluez:bluetooth power-profiles-daemon:power-profiles-daemon; do
        [[ " ${missing[*]} " != *" ${name%:*} "* ]] || sudo systemctl enable --now "${name#*:}" || true
    done
}

install_files() {
    step "Setting up"
    local target=$BASE/versions/$version
    "$work/tree/bin/starfiles" --version > /dev/null || stop "Nakazora Files can't start on this system. Update it with: sudo pacman -Syu"
    mkdir -p "$BASE/versions"
    rm -rf "$target"
    mv "$work/tree" "$target"
    "$target/bin/nakazora" setup "$version" "${missing[@]}"
    sudo install -Dm755 "$target/session/nakazora" /usr/local/bin/nakazora
    sudo install -Dm755 "$target/session/nakazora-session" /usr/local/bin/nakazora-session
    sudo install -Dm644 "$target/session/nakazora.desktop" /usr/local/share/wayland-sessions/nakazora.desktop
}

goodbye() {
    local manager
    manager=$(basename "$(readlink -f /etc/systemd/system/display-manager.service 2> /dev/null)" .service)
    step "Done"
    case $manager in
        sddm | plasmalogin) say "Log out and choose \"Nakazora\" on the login screen (the list is usually in a corner)." ;;
        '') say "No login screen was found. Log in on a text console and run: nakazora-session" ;;
        *)
            say "Log out and choose \"Nakazora\" on the login screen."
            say "Nakazora is tested with SDDM, and this system uses $manager. If it is not in the list, log in on a text"
            say "console (Ctrl+Alt+F3) and run: nakazora-session"
            ;;
    esac
    systemctl is-active --quiet NetworkManager || say "The Wi-Fi panel needs NetworkManager, which is not running here. Your network stays as it is."
    say ""
    say "Shortcuts: Super opens the launcher, Super+T a terminal, Super+E the file manager, Super+O the settings."
}

main() {
    check_system
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    download
    explain
    install_packages
    enable_services
    install_files
    goodbye
}

main "$@"
