pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs
import qs.components
import qs.services

// The menu of an app in the dock (right click). Escape and a click anywhere else close it.
PopupWindow {
    id: root
    property var app: null
    property real middle: 0      // the icon's middle and the dock's top, in the dock's window
    property real top: 0

    readonly property int room: 10      // for the menu to come up in
    readonly property int titleH: 26
    readonly property int lineH: 34
    implicitWidth: 210
    // counted, not taken from the column: that is laid out a moment after the menu has opened, too small and on the icon
    implicitHeight: titleH + choices.length * (lineH + lines.spacing) + 12 + room
    anchor.rect.x: Math.round(middle - width / 2)
    anchor.rect.y: Math.round(top - height - 6 + room)
    color: "transparent"
    // The popup's own grab leaves the keyboard with the window that has it, so Escape wouldn't arrive here. The dock
    // is part of this one: a click on another icon counts at once. It takes in only what is on screen by then.
    HyprlandFocusGrab {
        active: root.backingWindowVisible
        windows: [root, root.anchor.window]
        onCleared: root.visible = false
    }

    function show(app: var, middle: real, top: real): void {
        root.app = app;
        root.middle = middle;
        root.top = top;
        visible = true;
    }
    // nothing left to say about an app that is gone
    readonly property var now: app ? DockApps.byKey(app.key) : null
    onNowChanged: if (!now) visible = false

    readonly property var choices: {
        const m = [];
        if (now?.entry) {
            m.push({ label: now.windows.length ? "New window" : "Open", glyph: "open_in_new", act: () => DockApps.newWindow(now) });
            m.push(now.pinned ? { label: "Remove from dock", glyph: "keep_off", act: () => DockApps.unpin(now.key) }
                              : { label: "Keep in dock", glyph: "keep", act: () => DockApps.pin(now.key) });
        }
        if (now?.windows.length)
            m.push({ label: now.windows.length > 1 ? "Close " + now.windows.length + " windows" : "Close", glyph: "close", act: () => DockApps.closeAll(now) });
        return m;
    }

    Rectangle {
        focus: true
        Keys.onEscapePressed: root.visible = false
        property real shown: root.visible ? 1 : 0
        Behavior on shown { enabled: root.visible; Anim {} }
        width: parent.width
        height: parent.height - root.room
        y: (1 - shown) * root.room
        opacity: Math.min(1, shown)
        radius: 14
        color: Theme.surface
        border.width: 1
        border.color: Theme.outline
        Column {
            id: lines
            x: 6
            y: 6
            width: parent.width - 12
            spacing: 2
            Txt { x: 10; width: parent.width - 20; height: root.titleH; textFormat: Text.PlainText; text: root.now?.name ?? ""; font.pixelSize: 12; font.weight: Font.DemiBold; color: Theme.subtext }
            Repeater {
                model: root.choices
                Rectangle {
                    id: line
                    required property var modelData
                    width: lines.width
                    height: root.lineH
                    radius: 10
                    color: area.containsMouse ? Theme.containerHigh : "transparent"
                    Icon { x: 10; anchors.verticalCenter: parent.verticalCenter; text: line.modelData.glyph; size: 16 }
                    Txt { x: 36; width: parent.width - 46; anchors.verticalCenter: parent.verticalCenter; text: line.modelData.label }
                    MouseArea {
                        id: area
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const act = line.modelData.act;
                            root.visible = false;
                            act();
                        }
                    }
                }
            }
        }
    }
}
