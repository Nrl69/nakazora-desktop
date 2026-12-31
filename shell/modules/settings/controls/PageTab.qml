import QtQuick
import qs
import qs.components

// a page of the open section: its name, underlined while it is open
Item {
    id: tab
    property string label
    property bool on: false
    signal clicked()
    width: name.implicitWidth
    height: 36
    Txt {
        id: name
        anchors.verticalCenter: parent.verticalCenter
        text: tab.label
        font.weight: tab.on ? Font.DemiBold : Font.Normal
        color: tab.on || area.containsMouse ? Theme.text : Theme.subtext
        elide: Text.ElideNone
    }
    Rectangle { visible: tab.on; anchors.bottom: parent.bottom; width: parent.width; height: 2; radius: 1; color: Theme.primary }
    MouseArea { id: area; anchors.fill: parent; anchors.leftMargin: -8; anchors.rightMargin: -8; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: tab.clicked() }
}
