import QtQuick
import qs

Rectangle {
    id: root
    property string icon
    property int size: 36
    property int iconSize: 20
    property bool active: false
    property color bg: active ? Theme.primary : (area.containsMouse ? Theme.containerHigh : Theme.container)
    property color fg: active ? Theme.primaryText : Theme.text
    signal clicked()

    implicitWidth: size
    implicitHeight: size
    radius: size / 2
    color: bg
    Behavior on color { CAnim {} }

    Icon {
        anchors.centerIn: parent
        text: root.icon
        size: root.iconSize
        color: root.fg
        fill: 1
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
