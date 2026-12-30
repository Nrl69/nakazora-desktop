pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.components
import qs.services

// While an island panel is open: a click anywhere outside it (desktop or windows) closes it.
// The island and the dock keep working.
Scope {
    id: root
    required property ShellScreen modelData
    readonly property bool want: Panels.open !== "" && Panels.open !== "launcher" && Panels.open !== "power"

    LazyLoader {
        active: root.want

        ClickAway {
            name: "panel"
            screen: root.modelData
            // above a full-screen window too (there is an island on Overlay then; see Island.qml)
            layer: Clients.fullscreenOn(Hyprland.monitorFor(screen)?.activeWorkspace?.id) ? WlrLayer.Overlay : WlrLayer.Top
            free: ["island:", "dock:"].map(k => Panels.rects[k + screen.name]).filter(r => r)
            onPressed: Panels.close()
        }
    }
}
