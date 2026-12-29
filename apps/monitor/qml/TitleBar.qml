import QtQuick
import QtQuick.Controls

// The title strip: app icon and name on the left, the search box in the middle (Task Manager 22H2+ layout).
Item {
    id: bar
    implicitHeight: 48
    signal searchChanged(string text)
    function focusSearch() { field.forceActiveFocus(); field.selectAll() }

    Image {
        id: appIcon
        x: 16
        anchors.verticalCenter: parent.verticalCenter
        width: 16; height: 16
        sourceSize: Qt.size(32, 32)
        source: "qrc:/icon-32.png"
    }
    Text {
        anchors.left: appIcon.right
        anchors.leftMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        text: "Nakazora Monitor"
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: Theme.smallSize
    }

    Rectangle {
        id: box
        anchors.centerIn: parent
        width: Math.min(560, parent.width - 380)
        height: 32
        radius: 4
        color: field.activeFocus ? (Theme.dark ? "#1c1c1c" : "#ffffff") : Theme.inputBg
        border.color: Theme.inputBorder
        Rectangle { // focus underline like a WinUI text box
            anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
            anchors.leftMargin: 1; anchors.rightMargin: 1
            height: field.activeFocus ? 2 : 1
            radius: 1
            color: field.activeFocus ? Theme.accent : (Theme.dark ? Qt.rgba(1, 1, 1, 0.55) : Qt.rgba(0, 0, 0, 0.45))
        }
        Image {
            id: glass
            x: 12
            anchors.verticalCenter: parent.verticalCenter
            width: 16; height: 16
            sourceSize: Qt.size(16, 16)
            source: Theme.icon("search_regular", Theme.text2)
        }
        TextInput {
            id: field
            anchors.left: glass.right
            anchors.leftMargin: 10
            anchors.right: clear.left
            anchors.rightMargin: 4
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.text
            selectionColor: Theme.accentStrong
            font.family: Theme.font
            font.pixelSize: Theme.fontSize
            clip: true
            selectByMouse: true
            onTextChanged: searchTimer.restart()
            Keys.onEscapePressed: { text = ""; focus = false }
            Text {
                visible: !field.text.length
                anchors.verticalCenter: parent.verticalCenter
                text: "Type a name, user, or PID to search"
                color: Theme.text3
                font: field.font
            }
        }
        Item {
            id: clear
            anchors.right: parent.right
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            width: field.text.length ? 24 : 0; height: 24
            visible: field.text.length > 0
            Rectangle { anchors.fill: parent; radius: 4; color: clearArea.containsMouse ? Theme.hover : "transparent" }
            Image {
                anchors.centerIn: parent
                width: 12; height: 12
                sourceSize: Qt.size(12, 12)
                source: Theme.icon("dismiss_regular", Theme.text2)
            }
            MouseArea { id: clearArea; anchors.fill: parent; hoverEnabled: true; onClicked: field.text = "" }
        }
    }
    // typing pauses briefly before the list is filtered, so each key does not rebuild the table
    Timer { id: searchTimer; interval: 150; onTriggered: bar.searchChanged(field.text) }
}
