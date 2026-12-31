// One key combination as key caps. A click asks for other keys. Used by ShortcutRow.qml.
import QtQuick
import qs
import qs.components
import qs.components.settings

Rectangle {
    id: root
    required property var caps          // ["Super", "Shift", "Q"]
    property bool clickable: true
    signal clicked()

    implicitWidth: row.implicitWidth + 10
    implicitHeight: 34
    radius: SLook.radius
    color: area.containsMouse && clickable ? Qt.alpha(Theme.text, 0.16) : Qt.alpha(Theme.text, 0.05)
    Behavior on color { CAnim {} }
    Row {
        id: row
        anchors.centerIn: parent
        spacing: 4
        Repeater {
            model: root.caps
            Rectangle {
                id: cap
                required property string modelData
                implicitWidth: Math.max(26, label.implicitWidth + 16)
                implicitHeight: 24
                radius: 7
                color: Qt.alpha(Theme.text, 0.13)
                // the lower edge of a key
                Rectangle {
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 5; rightMargin: 5 }
                    height: 1
                    color: Qt.alpha(Theme.text, 0.25)
                }
                Txt {
                    id: label
                    anchors.centerIn: parent
                    text: cap.modelData
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }
            }
        }
    }
    MouseArea {
        id: area
        anchors.fill: parent
        enabled: root.clickable
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
