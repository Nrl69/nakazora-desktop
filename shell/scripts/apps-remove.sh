#!/bin/bash
# apps-remove.sh <pacman|flatpak|appimage> <id>
# Removes one program for Settings → Apps. Runs in the built-in terminal (scripts/update-start.sh), so
# pacman's and flatpak's own "remove these? [Y/n]" question is what the user answers: nothing goes before.
#   pacman:   the package and the dependencies nothing else needs (-Rns); pacman refuses if another
#             package needs it
#   flatpak:  the app
#   appimage: <id> is the name of its .desktop file in ~/.local/share/applications; the AppImage file it
#             starts and that entry are deleted
# After a removal that worked, what the program left in the home folder (settings, cache, data) is listed
# with its size and deleted only on a "y": a Flatpak app's ~/.var/app/<id>, otherwise the folders in
# ~/.config, ~/.cache, ~/.local/share and ~/.local/state named exactly like the program.
kind=$1
id=$2
step() { printf '\e[999E\n:: %s\n' "$1"; }
stty cols 110 rows 40 2>/dev/null
status=0

# the names a program's own folders go by: the package name (also without -bin, -git…), its launcher
# entries' file names and their Name=. Called before the removal, while the entries still exist.
names=()
add_name() {
    local n=${1,,}
    [ ${#n} -ge 3 ] && names+=("$n")
}
names_from_entry() {    # <.desktop file>
    add_name "$(basename -- "$1" .desktop)"
    # "LM-Studio (0.4.26+4)" -> "LM-Studio"
    add_name "$(sed -n 's/^Name=\(.*\)$/\1/p' "$1" 2>/dev/null | head -n 1 | sed 's/ *(.*$//')"
    add_name "$(sed -n 's/^X-AppImage-Old-Name=\(.*\)$/\1/p' "$1" 2>/dev/null | head -n 1)"
}
# prints the leftover folders, one per line (exact names only, never a guess by part of a name)
find_leftovers() {
    local dir entry name
    if [ "$kind" = flatpak ]; then
        [ -d "$HOME/.var/app/$id" ] && printf '%s\n' "$HOME/.var/app/$id"
        return
    fi
    for dir in "$HOME/.config" "$HOME/.cache" "$HOME/.local/share" "$HOME/.local/state"; do
        for entry in "$dir"/*; do
            [ -d "$entry" ] && [ ! -L "$entry" ] || continue
            name=$(basename -- "$entry")
            for n in "${names[@]}"; do
                if [ "${name,,}" = "$n" ]; then
                    printf '%s\n' "$entry"
                    break
                fi
            done
        done
    done
}
offer_leftovers() {
    local found
    found=$(find_leftovers)
    [ -n "$found" ] || return 0
    step "Left behind in your home folder"
    while IFS= read -r path; do
        printf '    %s  %s\n' "$(du -sh -x -- "$path" 2>/dev/null | cut -f1)" "$path"
    done <<< "$found"
    read -r -p "Delete these too? [y/N] " answer
    case "$answer" in
    y | Y | yes)
        while IFS= read -r path; do
            rm -rf -- "$path" && echo "deleted $path" || echo "error: could not delete $path"
        done <<< "$found"
        ;;
    *) echo "Kept." ;;
    esac
}

case "$kind" in
pacman)
    add_name "$id"
    add_name "$(printf '%s' "$id" | sed -E 's/-(bin|git|appimage|desktop|stable|nightly|beta)$//')"
    while IFS= read -r entry; do
        names_from_entry "$entry"
    done < <(pacman -Qlq -- "$id" 2>/dev/null | grep -E '^/usr/share/applications/.*\.desktop$')
    step "Remove $id (pacman -Rns)"
    sudo pacman -Rns -- "$id" || status=$?
    # (a "no" at pacman's question also ends with 0: only clean up when the package is really gone)
    [ $status -eq 0 ] && pacman -Qq -- "$id" >/dev/null 2>&1 && status=1
    ;;
flatpak)
    step "Remove $id (flatpak uninstall)"
    flatpak uninstall -- "$id" || status=$?
    ;;
appimage)
    entry="$HOME/.local/share/applications/$(basename -- "$id")"
    file=$(sed -n 's/^Exec="\{0,1\}\(\/[^"]*\.AppImage\).*/\1/p' "$entry" 2>/dev/null | head -n 1)
    [ -f "$entry" ] && names_from_entry "$entry"
    step "Remove $(basename -- "$file")"
    if [ ! -f "$entry" ] || [ ! -f "$file" ]; then
        echo "error: no AppImage found for $id"
        status=1
    else
        echo "This deletes:"
        echo "    $file"
        echo "    $entry"
        read -r -p "Delete them? [y/N] " answer
        case "$answer" in
        y | Y | yes) rm -- "$file" "$entry" || status=$? ;;
        *) echo "Nothing was deleted."; status=1 ;;
        esac
    fi
    ;;
*)
    echo "error: unknown kind '$kind'"
    status=2
    ;;
esac
[ $status -eq 0 ] && offer_leftovers
[ $status -eq 0 ] && echo "Done." || echo "Stopped (exit code $status)."
echo "__ISLAND_UPDATE_DONE__ $status"
exit $status
