#!/bin/bash
# The update itself. scripts/update-start.sh runs it in its own pseudo-terminal, shown in Settings →
# Updates, where pacman's questions get buttons and sudo a password field: repo packages first (never a
# partial upgrade: always -Syu), then the AUR (paru prints the build-script changes, PARU_PAGER=cat, so
# they can be read before saying yes), then Flatpak, then what is left to do by hand.
here=$(dirname "$(readlink -f "$0")")
# a step starts below everything printed so far: a command stopped in the middle of redrawing its progress
# (pacman's download lines) leaves the cursor up among them, and the rest (the end marker too) went there
step() { printf '\e[999E\n:: %s\n' "$1"; }
# the pseudo-terminal has no size of its own; pacman and paru lay out their lines and bars by it
stty cols 110 rows 40 2>/dev/null
status=0

step "System packages (pacman -Syu)"
sudo pacman -Syu || status=$?

if [ $status -eq 0 ] && command -v paru >/dev/null; then
    step "AUR packages (paru)"
    PARU_PAGER=cat paru -Sua || status=$?
fi

if [ $status -eq 0 ] && command -v flatpak >/dev/null; then
    step "Flatpak"
    flatpak update || status=$?
fi

step "After the update"
pacnew=$(pacdiff -o 2>/dev/null)
if [ -n "$pacnew" ]; then
    echo "New config files to merge (pacdiff):"
    printf '%s\n' "$pacnew" | sed 's/^/    /'
fi
[ -d "/usr/lib/modules/$(uname -r)" ] || echo "Restart needed: the running kernel was replaced."
[ $status -eq 0 ] && echo "Done." || echo "error: the update stopped (exit code $status)."
echo "__ISLAND_UPDATE_DONE__ $status"
exit $status
