// Muted text inside a card. Used by the Keybinds page (../KeybindsPage.qml) and BindEditor.qml.
// Adapted from HyprMod (GPL-3.0).
import QtQuick
import QtQuick.Layouts
import qs
import qs.components

Txt {
    Layout.fillWidth: true
    Layout.leftMargin: 14
    Layout.rightMargin: 14
    Layout.topMargin: 2
    Layout.bottomMargin: 10
    wrapMode: Text.WordWrap
    elide: Text.ElideNone
    font.pixelSize: 12
    color: Theme.subtext
}
