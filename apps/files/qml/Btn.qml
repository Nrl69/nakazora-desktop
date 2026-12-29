import QtQuick

// A flat toolbar button: icon and/or label, hover and press shading.
Rectangle {
    id: root
    property string icon
    property string label
    property bool dropdown: false
    property bool active: false
    signal clicked(var mouse)
    signal rightClicked(var mouse)

    implicitHeight: 30
    implicitWidth: row.implicitWidth + 16
    radius: 7
    opacity: enabled ? 1 : 0.38
    color: area.pressed ? (active ? Theme.selectionLine : Theme.press) : (active ? Theme.selection : (area.containsMouse ? Theme.hover : "transparent"))
    Behavior on color { ColorAnimation { duration: Theme.ms(90) } }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 6
        Icon { visible: root.icon !== ""; name: root.icon; px: 16; tint: "!e6e7ea"; anchors.verticalCenter: parent.verticalCenter }
        Text {
            visible: root.label !== ""
            text: root.label
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 13
            anchors.verticalCenter: parent.verticalCenter
        }
        Icon { visible: root.dropdown; name: "arrow-down"; px: 10; tint: "!e6e7ea"; opacity: 0.6; anchors.verticalCenter: parent.verticalCenter }
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: m => m.button === Qt.RightButton ? root.rightClicked(m) : root.clicked(m)
    }
}
