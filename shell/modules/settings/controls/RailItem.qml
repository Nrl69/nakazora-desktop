import QtQuick
import qs
import qs.components
import qs.components.settings

// a section on the rail: its icon with the name under it
Item {
    id: rail
    property string icon
    property string label
    property bool on: false
    signal clicked()
    width: parent ? parent.width : 0
    height: 56
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 2
        width: 46; height: 30; radius: SLook.radius
        color: rail.on ? Theme.primary : (area.containsMouse ? SLook.hover : "transparent")
        Behavior on color { CAnim {} }
        Icon { anchors.centerIn: parent; text: rail.icon; size: 18; color: rail.on ? Theme.primaryText : Theme.subtext }
    }
    Txt {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 35
        text: rail.label
        font.pixelSize: 11
        color: rail.on ? Theme.text : Theme.subtext
    }
    MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: rail.clicked() }
}
