import QtQuick

// A small check mark with a label (used under password fields: "Show password")
Item {
    id: sc
    property bool checked: false
    property string label: ""
    implicitWidth: row.implicitWidth
    implicitHeight: 20
    width: implicitWidth
    height: implicitHeight
    Row {
        id: row
        spacing: 8
        anchors.verticalCenter: parent.verticalCenter
        Rectangle {
            width: 16; height: 16; radius: 4
            anchors.verticalCenter: parent.verticalCenter
            color: sc.checked ? Theme.accent : Theme.field
            border.width: 1
            border.color: sc.checked ? Theme.accent : (area.containsMouse ? Theme.textDim : Theme.textFaint)
            Text {
                visible: sc.checked
                anchors.centerIn: parent
                text: "✓"
                color: Theme.accentText
                font.pixelSize: 12; font.weight: Font.Bold
            }
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: sc.label
            color: Theme.textDim
            font.family: Theme.font; font.pixelSize: 13
        }
    }
    MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; onClicked: sc.checked = !sc.checked }
}
