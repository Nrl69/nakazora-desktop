import QtQuick
import QtQuick.Layouts
import qs
import qs.components

// One settings row: label (+ optional description) on the left, a control on the right.
// Put the control inside: SRow { label: "x"; SSwitch { ... } }  (it is placed on the right).
Item {
    id: row
    property string label
    property string sub
    property bool changed: false          // shows a small dot (value differs from default / is set)
    signal resetRequested()
    default property alias control: right.data
    Layout.fillWidth: true
    implicitHeight: Math.max(52, lab.implicitHeight + 20, right.childrenRect.height + 16)
    opacity: enabled ? 1 : 0.45

    Column {
        id: lab
        anchors.left: parent.left
        anchors.leftMargin: 14
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width - right.childrenRect.width - 46
        spacing: 1
        Row {
            spacing: 6
            Txt { text: row.label; width: Math.min(implicitWidth, lab.width - 14) }
            Rectangle {
                visible: row.changed
                anchors.verticalCenter: parent.verticalCenter
                width: 6; height: 6; radius: 3
                color: Theme.primary
                MouseArea { anchors.fill: parent; anchors.margins: -6; cursorShape: Qt.PointingHandCursor; onClicked: row.resetRequested() }
            }
        }
        Txt { visible: row.sub !== ""; text: row.sub; width: parent.width; font.pixelSize: 11; color: Theme.subtext; wrapMode: Text.WordWrap; elide: Text.ElideNone }
    }
    Item {
        id: right
        anchors.right: parent.right
        anchors.rightMargin: 14
        anchors.verticalCenter: parent.verticalCenter
        width: childrenRect.width
        height: childrenRect.height
    }
}
