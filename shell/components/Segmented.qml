pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.components.settings

// Segmented picker (like "Off | Notch | Floating"): one rounded track, a highlight that slides to the choice.
// `small` is the one of the Settings window.
Rectangle {
    id: root
    property var options: []      // [{ label, value, icon? }]
    property var current
    property bool small: false
    signal picked(var value)

    readonly property int index: Math.max(0, options.findIndex(o => o.value === current))
    implicitWidth: row.implicitWidth + 8
    implicitHeight: small ? 32 : 38
    radius: small ? SLook.radius : height / 2
    color: small ? SLook.field : Theme.container

    Rectangle {
        id: hl
        // (rep.built: itemAt() sends no notification when an item appears; without it, a lookup made while the options
        // are still being built answers "none" for good and the chosen option has no highlight behind it)
        readonly property Item target: rep.built >= 0 && rep.count > 0 ? rep.itemAt(Math.min(root.index, rep.count - 1)) : null
        x: target ? target.x + 4 : 4
        y: 4
        width: target ? target.width : 0
        height: parent.height - 8
        radius: Math.min(height / 2, Math.max(4, root.radius - 2))
        color: Theme.primary
        Behavior on x { Anim {} }
        Behavior on width { Anim {} }
    }

    Row {
        id: row
        x: 4
        anchors.verticalCenter: parent.verticalCenter
        Repeater {
            id: rep
            model: root.options
            property int built: 0     // changes whenever an option is built or removed
            onItemAdded: built++
            onItemRemoved: built++
            Item {
                id: opt
                required property var modelData
                required property int index
                readonly property bool on: index === root.index
                width: Math.max(root.small ? 54 : 70, content.implicitWidth + 28)
                height: root.height - 8
                Row {
                    id: content
                    anchors.centerIn: parent
                    spacing: 6
                    Icon {
                        visible: !!opt.modelData.icon
                        text: opt.modelData.icon ?? ""
                        size: 16
                        fill: 1
                        color: opt.on ? Theme.primaryText : Theme.subtext
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Txt {
                        text: opt.modelData.label
                        font.pixelSize: root.small ? 12 : 13
                        font.weight: Font.DemiBold
                        color: opt.on ? Theme.primaryText : Theme.text
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.picked(opt.modelData.value)
                }
            }
        }
    }
}
