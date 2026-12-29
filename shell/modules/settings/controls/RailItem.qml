import QtQuick
import qs
import qs.components
import qs.services

// an entry of the rail: an icon in a pill with its name under it
Item {
    id: rail
    property string icon
    property string label
    property bool on: false
    signal clicked()
    anchors.horizontalCenter: parent ? parent.horizontalCenter : undefined
    width: 80
    height: 56
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 2
        width: 54; height: 30; radius: 15
        color: rail.on ? Theme.primary : (railArea.containsMouse ? Theme.containerHigh : "transparent")
        Behavior on color { CAnim {} }
        Icon { anchors.centerIn: parent; text: rail.icon; size: 18; fill: 1; color: rail.on ? Theme.primaryText : Theme.text }
    }
    Txt {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 35
        text: rail.label
        font.pixelSize: 11
        font.weight: rail.on ? Font.DemiBold : Font.Normal
        color: rail.on ? Theme.text : Theme.subtext
    }
    MouseArea { id: railArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: rail.clicked() }
}
