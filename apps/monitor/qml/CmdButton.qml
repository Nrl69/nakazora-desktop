import QtQuick

// A command bar button: icon plus optional label, hover and pressed fills like WinUI.
Item {
    id: b
    property string iconName
    property string label
    property bool enabledState: true
    property bool showLabel: true
    signal clicked(var mouse)
    implicitWidth: content.implicitWidth + 22
    implicitHeight: 32
    opacity: enabledState ? 1 : 0.4
    Rectangle {
        anchors.fill: parent
        radius: 4
        color: !b.enabledState ? "transparent" : area.pressed ? Theme.pressed : area.containsMouse ? Theme.hover : "transparent"
    }
    Row {
        id: content
        anchors.centerIn: parent
        spacing: 8
        Image {
            visible: b.iconName.length > 0
            anchors.verticalCenter: parent.verticalCenter
            width: 16; height: 16
            sourceSize: Qt.size(16, 16)
            source: b.iconName.length ? Theme.icon(b.iconName, Theme.text) : ""
        }
        Text {
            visible: b.showLabel && b.label.length > 0
            anchors.verticalCenter: parent.verticalCenter
            text: b.label
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: Theme.fontSize
        }
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        enabled: b.enabledState
        onClicked: (mouse) => b.clicked(mouse)
    }
}
