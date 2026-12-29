pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.services

// While an island panel is open: a transparent layer over the whole screen that closes the panel
// on any click outside it (desktop or windows). The island and dock are cut out of its click area,
// so they keep working. Exists only while a panel is open.
Scope {
    id: root
    required property ShellScreen modelData
    readonly property bool want: Panels.open !== "" && Panels.open !== "launcher" && Panels.open !== "power"

    LazyLoader {
        active: root.want

        PanelWindow {
            id: w
            screen: root.modelData
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            // above a full-screen window too (the island moves to Overlay then; see Island.qml)
            WlrLayershell.layer: Clients.fullscreenOn(Hyprland.monitorFor(screen)?.activeWorkspace?.id) ? WlrLayer.Overlay : WlrLayer.Top
            WlrLayershell.namespace: "island-catcher"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

            readonly property rect isl: Panels.rects["island:" + screen.name] ?? Qt.rect(0, 0, 0, 0)
            readonly property rect dk: Panels.rects["dock:" + screen.name] ?? Qt.rect(0, 0, 0, 0)

            mask: Region {
                item: area
                Region { intersection: Intersection.Subtract; x: w.isl.x; y: w.isl.y; width: w.isl.width; height: w.isl.height }
                Region { intersection: Intersection.Subtract; x: w.dk.x; y: w.dk.y; width: w.dk.width; height: w.dk.height }
            }
            MouseArea {
                id: area
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
                onPressed: Panels.close()
            }
        }
    }
}
