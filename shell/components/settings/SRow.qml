import QtQuick
import QtQuick.Layouts
import qs
import qs.components

// One settings row: label (+ optional description) on the left, a control on the right, and `below` for what needs
// the whole width.
// Put the control inside: SRow { label: "x"; SSwitch { ... } }  (it is placed on the right).
Item {
    id: row
    property string label
    property string sub
    property bool changed: false          // shows a small dot (value differs from default / is set)
    signal resetRequested()
    default property alias control: right.data
    property alias below: under.data
    Layout.fillWidth: true
    readonly property real topHeight: Math.max(48, lab.implicitHeight + 20, right.height + 14)
    implicitHeight: topHeight + (under.height > 0 ? under.height + 14 : 0)
    opacity: enabled ? 1 : 0.45

    // the line to the row above; the first row of a card has none
    Rectangle {
        visible: row.y > 0
        x: SLook.margin
        width: parent.width - 2 * SLook.margin
        height: 1
        color: SLook.edge
    }
    Column {
        id: lab
        anchors.left: parent.left
        anchors.leftMargin: SLook.margin
        y: (row.topHeight - height) / 2
        width: parent.width - 2 * SLook.margin - (right.width > 0 ? right.width + 14 : 0)
        spacing: 2
        Row {
            visible: row.label !== ""
            spacing: 6
            Txt { text: row.label; width: Math.min(implicitWidth, lab.width - (row.changed ? 14 : 0)) }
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
        anchors.rightMargin: SLook.margin
        y: (row.topHeight - height) / 2
        width: childrenRect.width
        height: childrenRect.height
    }
    Item {
        id: under
        x: SLook.margin
        y: row.topHeight - 2
        width: parent.width - 2 * SLook.margin
        height: childrenRect.height
    }
}
