import QtQuick
import QtQuick.Layouts
import qs
import qs.components

// An info line (red with `bad`) inside a card. Used by MonitorsPage and MonitorCard.
// Adapted from HyprMod (GPL-3.0).
RowLayout {
    id: note
    property string text
    property bool bad: false
    Layout.fillWidth: true
    Layout.leftMargin: 14
    Layout.rightMargin: 14
    Layout.topMargin: 2
    Layout.bottomMargin: 10
    spacing: 8
    Icon {
        Layout.alignment: Qt.AlignTop
        text: note.bad ? "error" : "info"
        size: 16
        color: note.bad ? Theme.error : Theme.subtext
    }
    Txt {
        Layout.fillWidth: true
        text: note.text
        font.pixelSize: 11
        color: note.bad ? Theme.error : Theme.subtext
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }
}
