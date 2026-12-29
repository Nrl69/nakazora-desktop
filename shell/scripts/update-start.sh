#!/bin/bash
# Starts the update (scripts/update-run.sh, or the command given) in its own pseudo-terminal inside its own
# user unit, so it carries on if the shell restarts (pacman must never be cut off mid-way). The run folder
# has `log` (all the terminal shows, read by Settings → Updates) and `in` (a FIFO: what is typed there).
# usage: update-start.sh start [command]   -> "running <dir>"
#        update-start.sh status            -> "running <dir>" or "idle <dir>"
# the systemd user manager is on the user's own session bus, also when the shell runs in a nested desktop
# with another one
export XDG_RUNTIME_DIR="/run/user/$(id -u)"
unset DBUS_SESSION_BUS_ADDRESS
# test mode has a unit and folder of its own, so it never meets a real update
unit=nakazora-system-update
[ "$NAKAZORA_TEST" = 1 ] && unit=nakazora-system-update-test
dir="$XDG_RUNTIME_DIR/$unit"
here=$(dirname "$(readlink -f "$0")")
case "$1" in
status)
    systemctl --user is-active --quiet "$unit" && echo "running $dir" || echo "idle $dir"
    ;;
start)
    if systemctl --user is-active --quiet "$unit"; then
        echo "running $dir"
        exit 0
    fi
    rm -rf "$dir"
    mkdir -p -m 700 "$dir"
    mkfifo -m 600 "$dir/in"
    : > "$dir/log"
    cmd=${2:-$here/update-run.sh}
    # fd 3 holds the FIFO open for reading and writing, so `script` never sees its input end
    systemd-run --user --unit="$unit" --collect --quiet --setenv=TERM=xterm-256color --setenv=PARU_PAGER=cat \
        --setenv=LANG="${LANG:-C.UTF-8}" --setenv=PATH="$PATH" \
        bash -c 'exec 3<>"$1/in"; exec script -qfec "$2" "$1/log" <&3 >/dev/null 2>&1' _ "$dir" "$cmd" || exit 1
    echo "running $dir"
    ;;
*)
    echo "usage: $0 start [command] | status" >&2
    exit 2
    ;;
esac
