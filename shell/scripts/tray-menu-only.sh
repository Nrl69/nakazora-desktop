#!/bin/bash
# Prints the Ids of tray items that have no Activate method (libappindicator/Ayatana apps such as Steam):
# for those a left click opens their menu instead, like KDE does. Read-only.
# Items that can't be inspected (Electron apps like Discord) are left out = left click activates them.
items=$(busctl --user get-property org.kde.StatusNotifierWatcher /StatusNotifierWatcher org.kde.StatusNotifierWatcher RegisteredStatusNotifierItems 2>/dev/null) || exit 0
for e in $(grep -o '"[^"]*"' <<< "$items" | tr -d '"'); do
    svc=${e%%/*}
    path=/${e#*/}
    [[ "$svc" == "$e" ]] && path=/StatusNotifierItem
    members=$(busctl --user introspect "$svc" "$path" org.kde.StatusNotifierItem 2>/dev/null | grep '^\.')
    if [[ -n "$members" ]] && ! grep -q '^\.Activate ' <<< "$members"; then
        busctl --user get-property "$svc" "$path" org.kde.StatusNotifierItem Id 2>/dev/null | sed -n 's/^s "\(.*\)"$/\1/p'
    fi
done
