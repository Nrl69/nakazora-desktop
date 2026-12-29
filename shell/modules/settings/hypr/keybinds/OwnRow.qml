// One row under "Your shortcuts" on the Keybinds page (../KeybindsPage.qml): edit, delete, on/off.
// Adapted from HyprMod (GPL-3.0).
import QtQuick
import qs.components.settings

SRow {
    id: orow
    required property var modelData             // { i, title, sub, on } from Binds.buildOwnRows
    signal editRequested()
    signal deleteRequested()
    signal toggleRequested()
    label: orow.modelData.title
    sub: orow.modelData.sub
    opacity: orow.modelData.on ? 1 : 0.45
    Row {
        spacing: 2
        RowAction {
            anchors.verticalCenter: parent.verticalCenter
            icon: "edit"
            onClicked: orow.editRequested()
        }
        RowAction {
            anchors.verticalCenter: parent.verticalCenter
            icon: "delete"
            danger: true
            onClicked: orow.deleteRequested()
        }
        Item { width: 6; height: 1 }
        SSwitch {
            anchors.verticalCenter: parent.verticalCenter
            on: orow.modelData.on
            onToggled: orow.toggleRequested()
        }
    }
}
