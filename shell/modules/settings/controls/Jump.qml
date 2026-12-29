import QtQuick
import qs
import qs.components
import qs.services

// search result that opens a page (the result lists are filtered already, so it always counts as a hit)
SettingRow {
    id: j
    property int target
    signal opened(int page)
    property string icon
    hit: true
    implicitHeight: Math.max(48, jl.implicitHeight + 18)
    Rectangle {
        anchors.fill: parent
        radius: 18
        color: jm.containsMouse ? Theme.containerHigh : "transparent"
        Behavior on color { CAnim {} }
    }
    Rectangle {
        id: ji
        x: 10; anchors.verticalCenter: parent.verticalCenter
        width: 28; height: 28; radius: 14
        color: Theme.containerHigh
        Icon { anchors.centerIn: parent; text: j.icon; size: 16; fill: 1; color: Theme.text }
    }
    RowLabel {
        id: jl
        anchors.left: ji.right; anchors.leftMargin: 10
        anchors.right: chev.left; anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        label: j.label
        sub: j.sub
    }
    Icon { id: chev; anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter; text: "chevron_right"; size: 18; color: Theme.subtext }
    MouseArea { id: jm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: j.opened(j.target) }
}
