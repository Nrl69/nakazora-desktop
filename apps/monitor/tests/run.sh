#!/bin/bash
# Runs the test programs with a throw-away HOME and XDG folders and a private session bus, so nothing touches the real
# config, autostart entries or user services. Usage: tests/run.sh <build dir> [test...]
set -euo pipefail
build=${1:?build dir}
shift
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/home" "$tmp/config" "$tmp/data" "$tmp/state" "$tmp/cache" "$tmp/sysconfig"
export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/config" XDG_DATA_HOME="$tmp/data" XDG_STATE_HOME="$tmp/state"
export XDG_CACHE_HOME="$tmp/cache" XDG_CONFIG_DIRS="$tmp/sysconfig" TMPDIR="$tmp"
export MM_TEST_OK=1 QT_QPA_PLATFORM=offscreen XDG_CURRENT_DESKTOP=Hyprland
unset HYPRLAND_INSTANCE_SIGNATURE
fail=0
[ $# -gt 0 ] || set -- test_procreader test_actions test_startup test_apps test_gpu_amd
for t in "$@"; do
    if dbus-run-session -- nice -n 19 "$build/tests/$t"; then :; else fail=1; fi
done
exit $fail
