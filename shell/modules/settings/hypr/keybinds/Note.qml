// Status or warning line. Used by the Keybinds page (../KeybindsPage.qml) and BindEditor.qml.
// Adapted from HyprMod (GPL-3.0).
import QtQuick
import QtQuick.Layouts
import qs
import qs.components

Txt {
    Layout.fillWidth: true
    Layout.leftMargin: 6
    Layout.rightMargin: 6
    wrapMode: Text.WordWrap
    elide: Text.ElideNone
    font.pixelSize: 12
    color: Theme.error
}
