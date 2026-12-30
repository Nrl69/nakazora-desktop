import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services

// Notices a click anywhere on a screen, except on the `free` areas, for as long as it exists: for something that
// closes with a click beside it.
// The wallpaper program (services/Desktop.qml) lays a see-through surface over the screen for it. That one is a single
// dot stretched to the screen's size; a window of the shell takes about 50 MB of video memory on a 2560×1440 screen,
// so it is only the replacement when the program can't run.
Scope {
    id: root
    required property string name       // what it is for; one per name and screen
    required property ShellScreen screen
    property int layer: WlrLayer.Top
    property var free: []              // rectangles on the screen
    signal pressed()

    readonly property string key: name + ":" + screen.name
    property string watching: ""
    function sync(): void {
        if (watching && watching !== key)
            Desktop.unwatch(watching);
        watching = key;
        Desktop.watch(key, screen.name, layer, free);
    }
    Component.onCompleted: sync()
    Component.onDestruction: Desktop.unwatch(watching)
    onKeyChanged: later.start()
    onLayerChanged: later.start()
    onFreeChanged: later.start()
    // the areas change with every picture while something grows or shrinks
    Timer { id: later; interval: 40; onTriggered: root.sync() }

    Connections {
        target: Desktop
        function onCaught(id: string): void {
            if (id === root.key)
                root.pressed();
        }
    }

    LazyLoader {
        active: Desktop.stopped
        PanelWindow {
            screen: root.screen
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            WlrLayershell.layer: root.layer
            WlrLayershell.namespace: "island-catcher"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            mask: Region { item: area; regions: holes.instances }
            Variants {
                id: holes
                model: root.free
                Region {
                    required property rect modelData
                    intersection: Intersection.Subtract
                    x: modelData.x
                    y: modelData.y
                    width: modelData.width
                    height: modelData.height
                }
            }
            MouseArea { id: area; anchors.fill: parent; acceptedButtons: Qt.AllButtons; onPressed: root.pressed() }
        }
    }
}
