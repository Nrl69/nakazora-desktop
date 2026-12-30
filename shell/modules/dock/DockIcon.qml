import QtQuick
import Quickshell.Widgets
import qs
import qs.components
import qs.services

// One app in the dock. Left click: start it or go to its window; middle click: a new window; right click: the menu;
// the ones that are kept in the dock can be dragged to another place.
Item {
    id: root
    required property string modelData       // the app's key
    required property int index
    required property var dock               // the dock's window

    readonly property var now: DockApps.byKey(modelData)
    property var app: ({ name: "", icon: "", pinned: false, windows: [] })   // what it was, while the icon fades away
    onNowChanged: if (now) app = now
    readonly property bool running: app.windows.length > 0
    readonly property bool focused: app.windows.some(w => w.activated)
    readonly property bool starting: DockApps.starting.includes(modelData)
    readonly property bool hovered: area.containsMouse
    property bool dragging: false

    width: dock.slot
    height: dock.fullH
    z: dragging ? 1 : 0

    Item {
        width: parent.width
        height: parent.height
        // under the pointer while it is dragged, whatever place it has by then
        x: root.dragging ? area.pointer - area.grab - root.x : 0
        Behavior on x { enabled: !root.dragging; Anim { ms: 220 } }

        IconImage {
            id: icon
            property bool broken: false
            anchors.horizontalCenter: parent.horizontalCenter
            // hover lifts it, an open app stays lifted a little; while it hops there is no room for more
            y: (parent.height - height) / 2 - (hopping.running ? 0 : root.hovered || root.dragging ? 7 : root.running ? 3 : 0) - hop
            implicitSize: Math.max(16, root.dock.slot - 14)
            scale: root.hovered || root.dragging ? 1.08 : 1
            source: Theme.icon(broken ? "" : root.app.icon, "application-x-executable")
            onStatusChanged: if (status === Image.Error) broken = true
            Behavior on y { enabled: !hopping.running; Anim { ms: 220 } }
            Behavior on scale { Anim { ms: 220 } }

            // hops until the app's window is there
            property real hop: 0
            SequentialAnimation {
                id: hopping
                running: root.starting && Config.animations
                loops: Animation.Infinite
                alwaysRunToEnd: true
                NumberAnimation { target: icon; property: "hop"; to: 8; duration: 260; easing.type: Easing.OutQuad }
                NumberAnimation { target: icon; property: "hop"; to: 0; duration: 260; easing.type: Easing.InQuad }
                PauseAnimation { duration: 160 }
            }
        }
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 4
            width: root.focused ? 14 : 5
            height: 4
            radius: 2
            opacity: root.running ? 1 : 0
            visible: opacity > 0
            color: root.focused ? Theme.primary : Theme.subtext
            Behavior on width { Anim { ms: 220 } }
            Behavior on opacity { Anim { spring: false; ms: 220 } }
            Behavior on color { CAnim { duration: Config.animations ? 220 : 0 } }
        }
    }

    MouseArea {
        id: area
        property real pointer       // in the row of icons
        property real grab          // where on the icon it was taken
        property bool moved: false
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        cursorShape: root.dragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor
        onPressed: m => {
            moved = false;
            grab = m.x;
        }
        onPositionChanged: m => {
            if (!(pressedButtons & Qt.LeftButton) || !root.app.pinned)
                return;
            pointer = root.x + m.x;
            if (Math.abs(m.x - grab) > 8)
                moved = root.dragging = true;
            if (root.dragging && !pause.running)
                follow();
        }
        // takes the place of the icon the pointer is on
        function follow(): void {
            const other = DockApps.apps[Math.max(0, Math.floor(pointer / root.dock.slot))];
            if (other?.pinned && other.key !== root.modelData) {
                pause.restart();
                DockApps.movePin(root.modelData, other.key);
            }
        }
        // (the icons need a moment to arrive before their places are looked at again)
        Timer { id: pause; interval: Config.animations ? 120 : 0; onTriggered: if (root.dragging) area.follow() }
        onReleased: {
            root.dragging = false;
            // another app's menu; closing it takes the pointer away for a moment, so a press would be lost
            root.dock.closeMenu();
        }
        onCanceled: root.dragging = false
        onClicked: m => {
            if (moved || !root.now)
                return;
            Panels.close();
            if (m.button === Qt.RightButton)
                root.dock.openMenu(root);
            else if (m.button === Qt.MiddleButton && root.app.entry)
                DockApps.newWindow(root.app);
            else
                DockApps.activate(root.app);
        }
    }
}
