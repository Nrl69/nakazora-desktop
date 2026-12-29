#!/bin/sh
# Runs the file operation tests against a throw-away HOME, on a private session bus (no touching the real trash or desktop).
# Every drive has a recycle bin of its own, and emptying the bin empties them all, so a test run could delete what is
# in the real bins. Therefore every drive but the system's own is hidden from the tests.
# usage: tests/run.sh [test binary [test names...]]
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
BIN=${1:-$HERE/../build/tests/test_fileops}
[ $# -eq 0 ] || shift
command -v bwrap >/dev/null || { echo "bubblewrap (bwrap) is needed: without it the tests could reach the real recycle bins" >&2; exit 1; }
SCRATCH=$(mktemp -d /tmp/starfiles-scratch-XXXXXX)
# a second drive for the tests (the scratch folder is in memory, this one is on the disk and mounted by itself)
DRIVE=$(mktemp -d "$HOME/.cache/starfiles-test-drive-XXXXXX")
trap 'chmod -R u+w "$SCRATCH" "$DRIVE"; rm -rf "$SCRATCH" "$DRIVE"' EXIT
cp "$BIN" "$SCRATCH/test_fileops" # it may lie on a drive that is about to be hidden
set -- -- nice -n 19 dbus-run-session -- "$SCRATCH/test_fileops" "$@"
MOUNTS=$(findmnt -rno TARGET --real)
[ -n "$MOUNTS" ] || { echo "the list of mounted drives couldn't be read" >&2; exit 1; }
for m in $MOUNTS; do
    case $m in
        /|/home|/root|/srv|/boot|/boot/*|/efi|/var|/var/*) ;;
        *) set -- --tmpfs "$(printf '%b' "$m")" "$@" ;;
    esac
done
export HOME="$SCRATCH" TMPDIR="$SCRATCH" XDG_DATA_HOME="$SCRATCH/data" XDG_CACHE_HOME="$SCRATCH/cache" XDG_CONFIG_HOME="$SCRATCH/config" XDG_STATE_HOME="$SCRATCH/state"
export STARFILES_TEST_OK=1 STARFILES_TEST_DRIVE="$DRIVE" STARFILES_BINS_ONLY="$DRIVE" # also for a drive plugged in meanwhile
unset WAYLAND_DISPLAY DISPLAY
cd /
# nothing but the scratch folder and that drive can be written to. In the scratch folder: a drive of 8 MB, one that is
# read-only, and one that is mounted inside a folder
mkdir -p "$SCRATCH/small" "$SCRATCH/readonly" "$SCRATCH/outer/inner" && echo file > "$SCRATCH/readonly/file"
export STARFILES_TEST_SMALL="$SCRATCH/small" STARFILES_TEST_READONLY="$SCRATCH/readonly" STARFILES_TEST_INNER="$SCRATCH/outer/inner"
bwrap --ro-bind / / --dev /dev --tmpfs /tmp --tmpfs "/run/user/$(id -u)" --bind "$SCRATCH" "$SCRATCH" --bind "$DRIVE" "$DRIVE" \
    --size 8388608 --tmpfs "$SCRATCH/small" --ro-bind "$SCRATCH/readonly" "$SCRATCH/readonly" --tmpfs "$SCRATCH/outer/inner" --die-with-parent "$@"
