pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.components
import qs.services
import "island"

// Launcher and power menu: a card in the middle of the focused screen over a light scrim.
// The window only exists while open (LazyLoader), so it costs nothing the rest of the time.
Scope {
    id: root

    readonly property bool want: Panels.open === "launcher" || Panels.open === "power"
    property string kind: ""
    property bool alive: false

    onWantChanged: {
        if (want) {
            kind = Panels.open;
            alive = true;
        }
    }
    Connections {
        target: Panels
        function onOpenChanged() {
            if (root.want) root.kind = Panels.open;
        }
    }

    LazyLoader {
        active: root.alive

        PanelWindow {
            id: w
            screen: Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0]
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "island-center"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

            // 0 = hidden, 1 = shown. Runs linearly; the two phases below ease themselves.
            // Opening: a line appears in the middle and grows to the card's width, then opens up and down
            // to the full card; the content fades in at the end. Closing runs the same backwards.
            property real t: 0
            Component.onCompleted: t = Qt.binding(() => root.want ? 1 : 0)
            Behavior on t { NumberAnimation { duration: Config.animations ? Math.round(Config.s.animSpeed * 1.5) : 0 } }
            onTChanged: if (t <= 0 && !root.want) root.alive = false
            EasingCurve { id: ease; curve.type: Easing.OutCubic }
            function phase(from: real, to: real): real {
                return ease.valueAt(Math.max(0, Math.min(1, (t - from) / (to - from))));
            }
            readonly property real fullW: root.kind === "launcher" ? 620 : 600
            readonly property real fullH: root.kind === "launcher" ? 520 : 128
            readonly property real line: 4

            Rectangle {
                anchors.fill: parent
                color: "black"
                opacity: 0.3 * Math.min(1, w.t)
                MouseArea { anchors.fill: parent; onClicked: Panels.close() }
            }

            Rectangle {
                id: card
                anchors.centerIn: parent
                width: w.line * 2 + (w.fullW - w.line * 2) * w.phase(0, 0.4)
                height: w.line + (w.fullH - w.line) * w.phase(0.3, 1)
                radius: Math.min(Config.s.rounding * 1.4, height / 2)
                color: Theme.island
                opacity: Math.min(1, w.t * 4)
                // no clip on the card itself (Qt snaps a clipped item's edges to whole pixels, so a moving
                // edge jitters); the content is clipped by its own full-size item below
                MouseArea { anchors.fill: parent }   // swallow clicks so they don't hit the scrim

                Item {
                    anchors.fill: parent
                    clip: true
                    opacity: w.phase(0.6, 1)
                    Loader {
                        // laid out at the final size from the start, so nothing reflows while the card opens
                        anchors.centerIn: parent
                        width: w.fullW
                        height: w.fullH
                        focus: true
                        sourceComponent: root.kind === "launcher" ? launcherC : powerC
                        Keys.onEscapePressed: Panels.close()
                    }
                }
            }

            Component { id: launcherC; LauncherContent {} }
            Component { id: powerC; PowerContent {} }
        }
    }
}
