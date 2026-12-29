import QtQuick
import qs
import qs.components
import qs.services

SettingRow {
    id: t
    property string key
    implicitHeight: sub ? 64 : 56
    opacity: enabled ? 1 : 0.45
    RowLabel { anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 100; label: t.label; sub: t.sub }
    Rectangle {
        anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
        width: 46; height: 26; radius: 13
        color: Config.s[t.key] ? Theme.primary : Theme.containerHigh
        Behavior on color { CAnim {} }
        Rectangle {
            width: 20; height: 20; radius: 10; y: 3
            x: Config.s[t.key] ? 23 : 3
            color: Config.s[t.key] ? Theme.primaryText : Theme.subtext
            Behavior on x { Anim {} }
            Behavior on color { CAnim {} }
        }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Config.s[t.key] = !Config.s[t.key] }
    }
}
