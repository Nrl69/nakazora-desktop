import QtQuick
import qs
import qs.components

// A round toolbar button of the snipping tool; its name shows under the toolbar while hovered.
Rectangle {
    id: root
    property string icon
    property string tip
    property bool active: false
    property var bar: null          // the toolbar (SnipSurface's Pill) that shows the name
    readonly property bool hovered: area.containsMouse
    signal clicked()

    implicitWidth: 34
    implicitHeight: 34
    radius: 17
    color: active ? Theme.primary : hovered ? Theme.containerHigh : "transparent"
    opacity: enabled ? 1 : 0.35
    Behavior on color { CAnim {} }

    onHoveredChanged: {
        if (!bar)
            return;
        if (hovered)
            bar.tip = tip;
        else if (bar.tip === tip)
            bar.tip = "";
    }

    Icon {
        anchors.centerIn: parent
        text: root.icon
        size: 18
        color: root.active ? Theme.primaryText : Theme.text
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
