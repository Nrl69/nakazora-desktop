pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.services

// Lock · Suspend · Log Out · Reboot · Power Off. Arrow keys + Enter work.
Item {
    id: root
    property int sel: 0
    readonly property var items: [
        { id: "lock", icon: "lock", label: "Lock" },
        { id: "suspend", icon: "bedtime", label: "Suspend" },
        { id: "logout", icon: "logout", label: "Log Out" },
        { id: "reboot", icon: "restart_alt", label: "Reboot" },
        { id: "poweroff", icon: "power_settings_new", label: "Power Off" }
    ]
    focus: true
    Keys.onLeftPressed: sel = (sel + items.length - 1) % items.length
    Keys.onRightPressed: sel = (sel + 1) % items.length
    Keys.onReturnPressed: Panels.power(items[sel].id)
    Keys.onEscapePressed: Panels.close()

    RowLayout {
        anchors.fill: parent
        anchors.margins: 14
        spacing: 10
        Repeater {
            model: root.items
            Rectangle {
                id: btn
                required property var modelData
                required property int index
                readonly property bool on: root.sel === index
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 18
                color: on ? Theme.primary : Theme.container
                Behavior on color { CAnim {} }
                Column {
                    anchors.centerIn: parent
                    spacing: 6
                    Icon {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: btn.modelData.icon
                        size: 22
                        fill: 1
                        color: btn.on ? Theme.primaryText : Theme.text
                    }
                    Txt {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: btn.modelData.label
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        color: btn.on ? Theme.primaryText : Theme.text
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: root.sel = btn.index
                    onClicked: Panels.power(btn.modelData.id)
                }
            }
        }
    }
}
