// One row under "Existing shortcuts" (from hyprctl and the config) on the Keybinds page (../KeybindsPage.qml).
// Adapted from HyprMod (GPL-3.0).
import QtQuick
import qs.components.settings

SRow {
    id: erow
    required property var modelData             // { uid, title, sub, on, editable, toggle }
    signal editRequested()
    signal toggleRequested()
    label: erow.modelData.title
    sub: erow.modelData.sub
    opacity: erow.modelData.on ? 1 : 0.55
    Row {
        spacing: 2
        RowAction {
            visible: erow.modelData.editable
            anchors.verticalCenter: parent.verticalCenter
            icon: "edit"
            onClicked: erow.editRequested()
        }
        Item { visible: erow.modelData.toggle; width: 6; height: 1 }
        SSwitch {
            visible: erow.modelData.toggle
            anchors.verticalCenter: parent.verticalCenter
            on: erow.modelData.on
            onToggled: erow.toggleRequested()
        }
    }
}
