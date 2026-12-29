import QtQuick
import qs
import qs.components
import qs.services

SettingRow {
    id: c
    property string key
    property var options
    // the choices are searchable too ("notch" finds Top bar)
    keywords: (c.options ?? []).map(o => o.label).join(" ")
    implicitHeight: Math.max(58, lab.implicitHeight + 24)
    RowLabel { id: lab; anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; width: parent.width - seg.width - 46; label: c.label; sub: c.sub }
    Segmented {
        id: seg
        anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
        options: c.options
        current: Config.s[c.key]
        onPicked: v => Config.s[c.key] = v
    }
}
