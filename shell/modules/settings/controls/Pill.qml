import QtQuick
import qs
import qs.components
import qs.services

Rectangle {
    id: pill
    property alias text: pt.text
    property bool primary: false
    signal clicked()
    implicitWidth: pt.implicitWidth + 24
    implicitHeight: 30
    radius: 15
    color: primary ? Theme.primary : (pm.containsMouse ? Theme.containerHigh : Theme.container)
    Behavior on color { CAnim {} }
    Txt { id: pt; anchors.centerIn: parent; font.pixelSize: 12; font.weight: Font.DemiBold; color: pill.primary ? Theme.primaryText : Theme.text }
    MouseArea { id: pm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: pill.clicked() }
}
